import Foundation
import Observation
import SystemConfiguration
import Darwin
import IOKit

@Observable
class HardwareMonitorService {
    var cpuUsage: Double = 0.0
    var gpuUsage: Double = 0.0
    var ramUsage: Double = 0.0
    var temperature: Double = 0.0
    var cpuTemperature: Double = 0.0
    var gpuTemperature: Double = 0.0

    private var timer: Timer?
    private var previousCPUInfo: host_cpu_load_info_data_t?
    private var smcConnection: io_connect_t = 0
    private var discoveredCPUTempKeys: [String]? = nil
    private var discoveredGPUTempKeys: [String]? = nil
    private var hidServices: CFArray? = nil
    private var hidGetTemp: ((_ svc: OpaquePointer) -> Double)? = nil
    private var hidDieServiceIndices: [Int] = []

    init() {
        openSMC()
        startMonitoring()
    }

    deinit {
        timer?.invalidate()
        closeSMC()
    }

    func startMonitoring() {
        let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.updateMetrics()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func updateMetrics() {
        self.cpuUsage = fetchCPUUsage()
        self.gpuUsage = fetchGPUUsage()
        self.ramUsage = fetchRAMUsage()
        let (cpu, gpu) = fetchTemperatures()
        self.cpuTemperature = cpu
        self.gpuTemperature = gpu
        self.temperature = [cpu, gpu].filter { $0 > 0 }.max() ?? 0.0
    }

    private func fetchCPUUsage() -> Double {
        var cpuLoad = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        let hostPort = mach_host_self()

        let result = withUnsafeMutablePointer(to: &cpuLoad) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(hostPort, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }

        guard result == KERN_SUCCESS else { return 0.0 }

        if let previous = previousCPUInfo {
            let userDiff   = Double(cpuLoad.cpu_ticks.0 - previous.cpu_ticks.0)
            let systemDiff = Double(cpuLoad.cpu_ticks.1 - previous.cpu_ticks.1)
            let idleDiff   = Double(cpuLoad.cpu_ticks.2 - previous.cpu_ticks.2)
            let niceDiff   = Double(cpuLoad.cpu_ticks.3 - previous.cpu_ticks.3)
            let totalTicks = userDiff + systemDiff + idleDiff + niceDiff
            if totalTicks > 0 {
                previousCPUInfo = cpuLoad
                return (userDiff + systemDiff + niceDiff) / totalTicks * 100.0
            }
        }

        previousCPUInfo = cpuLoad
        return 0.0
    }

    private func fetchGPUUsage() -> Double {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault,
            IOServiceMatching("IOAccelerator"),
            &iterator) == kIOReturnSuccess else { return 0.0 }
        defer { IOObjectRelease(iterator) }

        var maxUsage: Double = 0.0
        while case let service = IOIteratorNext(iterator), service != IO_OBJECT_NULL {
            defer { IOObjectRelease(service) }

            var cfProps: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(service, &cfProps, kCFAllocatorDefault, 0) == kIOReturnSuccess,
                  let props = cfProps?.takeRetainedValue() as? [String: Any],
                  let stats = props["PerformanceStatistics"] as? [String: Any] else { continue }

            // "GPU Core Utilization" is 0–1,000,000 (microseconds/s → divide by 10,000 for %)
            if let raw = stats["GPU Core Utilization"] as? NSNumber {
                maxUsage = max(maxUsage, Double(raw.intValue) / 10_000.0)
            }
            // Discrete GPU (AMD/Intel) fallback
            if let pct = stats["Device Utilization %"] as? NSNumber {
                maxUsage = max(maxUsage, pct.doubleValue)
            }
        }
        return min(maxUsage, 100.0)
    }

    private func fetchRAMUsage() -> Double {
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<UInt32>.size)

        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }

        guard result == KERN_SUCCESS else { return 0.0 }

        let pageSize    = UInt64(vm_page_size)
        let totalMemory = ProcessInfo.processInfo.physicalMemory
        let totalPages  = totalMemory / pageSize

        // Activity Monitor 공식: 사용된 메모리 = 전체 - 여유 - 캐시된 파일
        // free_count 는 speculative 페이지 포함 (즉시 사용 가능한 모든 여유 메모리)
        // external_page_count 는 파일 캐시 (재사용 가능한 캐시, Activity Monitor 의 "캐시된 파일")
        let freePages     = UInt64(stats.free_count)
        let cachedPages   = UInt64(stats.external_page_count)
        let deductPages   = freePages + cachedPages
        let usedPages     = deductPages < totalPages ? totalPages - deductPages : 0

        return Double(usedPages * pageSize) / Double(totalMemory) * 100.0
    }

    // MARK: - Temperature

    private func fetchTemperatures() -> (Double, Double) {
        if smcConnection != 0 {
            if discoveredCPUTempKeys == nil {
                // Tp* = CPU M1/M2/M4, Te* = efficiency M3+, Tf* = performance M3
                discoveredCPUTempKeys = discoverSMCKeys(prefixes: ["Tp", "Te", "Tf"])
            }
            if discoveredGPUTempKeys == nil {
                discoveredGPUTempKeys = discoverSMCKeys(prefixes: ["Tg"])
            }

            let cpuTemps = (discoveredCPUTempKeys ?? []).compactMap { smcRead($0) }.filter { $0 > 0 && $0 < 150 }
            let gpuTemps = (discoveredGPUTempKeys ?? []).compactMap { smcRead($0) }.filter { $0 > 0 && $0 < 150 }

            let cpuMax = cpuTemps.max() ?? 0.0
            let gpuMax = gpuTemps.max() ?? 0.0

            if cpuMax > 0 || gpuMax > 0 { return (cpuMax, gpuMax) }
        }

        // Fallback: IOHIDEventSystem (Apple Silicon macOS 26+)
        let hid = fetchTemperatureViaHID()
        return (hid.cpu, hid.gpu)
    }

    private func discoverSMCKeys(prefixes: [String]) -> [String] {
        var limit = smcKeyCount()
        if limit == 0 { limit = 512 }

        var keys: [String] = []
        var consecutiveNils = 0
        for i in 0..<limit {
            guard let key = smcKeyAtIndex(i) else {
                consecutiveNils += 1
                if consecutiveNils > 20 { break }
                continue
            }
            consecutiveNils = 0
            if prefixes.contains(where: { key.hasPrefix($0) }) {
                keys.append(key)
            }
        }
        return keys
    }

    // MARK: - IOHIDEventSystem (Apple Silicon fallback)

    private func setupHIDIfNeeded() {
        guard hidServices == nil else { return }

        typealias CreateFn       = @convention(c) (CFAllocator?) -> OpaquePointer?
        typealias SetMatchFn     = @convention(c) (OpaquePointer, CFDictionary) -> Void
        typealias CopyServicesFn = @convention(c) (OpaquePointer) -> CFArray?
        typealias CopyEventFn    = @convention(c) (OpaquePointer, Int64, Int32, Double) -> OpaquePointer?
        typealias GetFloatFn     = @convention(c) (OpaquePointer, Int32) -> Double
        typealias CopyPropFn     = @convention(c) (OpaquePointer, CFString) -> Unmanaged<CFTypeRef>?

        let lib = dlopen(nil, RTLD_LAZY)
            ?? dlopen("/System/Library/PrivateFrameworks/IOHIDEventSystem.framework/IOHIDEventSystem", RTLD_LAZY)
        guard let lib else { return }

        guard
            let s0 = dlsym(lib, "IOHIDEventSystemClientCreate"),
            let s1 = dlsym(lib, "IOHIDEventSystemClientSetMatching"),
            let s2 = dlsym(lib, "IOHIDEventSystemClientCopyServices"),
            let s3 = dlsym(lib, "IOHIDServiceClientCopyEvent"),
            let s4 = dlsym(lib, "IOHIDEventGetFloatValue"),
            let s5 = dlsym(lib, "IOHIDServiceClientCopyProperty")
        else { return }

        let create    = unsafeBitCast(s0, to: CreateFn.self)
        let setMatch  = unsafeBitCast(s1, to: SetMatchFn.self)
        let copySvcs  = unsafeBitCast(s2, to: CopyServicesFn.self)
        let copyEvent = unsafeBitCast(s3, to: CopyEventFn.self)
        let getFloat  = unsafeBitCast(s4, to: GetFloatFn.self)
        let copyProp  = unsafeBitCast(s5, to: CopyPropFn.self)

        guard let client = create(kCFAllocatorDefault) else { return }

        // kHIDPage_AppleVendor=0xFF00, kHIDUsage_AppleVendor_TemperatureSensor=0x0005
        let matching = ["PrimaryUsagePage": 0xFF00, "PrimaryUsage": 0x0005] as CFDictionary
        setMatch(client, matching)

        guard let services = copySvcs(client), CFArrayGetCount(services) > 0 else { return }

        hidServices = services

        let kTypeTemp: Int64 = 15
        let field = Int32(kTypeTemp << 16)
        hidGetTemp = { svc in
            guard let event = copyEvent(svc, kTypeTemp, 0, 0.0) else { return 0.0 }
            return getFloat(event, field)
        }

        // "PMU tdie*" = chip die temperatures (CPU + GPU cores).
        // "PMU tcal" = calibration reference (fixed value, not a live reading).
        // "PMU tdev*" / battery / NAND = board/peripheral sensors, excluded.
        for i in 0..<CFArrayGetCount(services) {
            guard let raw = CFArrayGetValueAtIndex(services, i) else { continue }
            let svc = OpaquePointer(raw)
            guard let nameRef = copyProp(svc, "Product" as CFString),
                  let name = nameRef.takeRetainedValue() as? String else { continue }
            if name.hasPrefix("PMU tdie") {
                hidDieServiceIndices.append(i)
            }
        }
        print("[HID] die sensor indices (\(hidDieServiceIndices.count)): \(hidDieServiceIndices)")
    }

    private func fetchTemperatureViaHID() -> (cpu: Double, gpu: Double) {
        setupHIDIfNeeded()
        guard let services = hidServices, let getTemp = hidGetTemp else { return (0.0, 0.0) }

        let maxDie = hidDieServiceIndices.compactMap { i -> Double? in
            guard let raw = CFArrayGetValueAtIndex(services, i) else { return nil }
            let t = getTemp(OpaquePointer(raw))
            return (t > 0 && t < 150) ? t : nil
        }.max() ?? 0.0

        // tdie* sensors cover both CPU and GPU dies; report as cpuTemperature
        // since we cannot distinguish them at this API level.
        return (maxDie, 0.0)
    }

    // MARK: - SMC

    private struct SMCKeyData {
        struct Version {
            var major: UInt8 = 0, minor: UInt8 = 0, build: UInt8 = 0, reserved: UInt8 = 0
            var release: UInt16 = 0
        }
        struct PLimitData {
            var version: UInt16 = 0, length: UInt16 = 0
            var cpuPLimit: UInt32 = 0, gpuPLimit: UInt32 = 0, memPLimit: UInt32 = 0
        }
        struct KeyInfo {
            var dataSize: UInt32 = 0, dataType: UInt32 = 0, dataAttributes: UInt8 = 0
        }
        var key: UInt32 = 0
        var vers = Version()
        var pLimitData = PLimitData()
        var keyInfo = KeyInfo()
        var padding: UInt8 = 0
        var result: UInt8 = 0
        var status: UInt8 = 0
        var data8: UInt8 = 0
        var data32: UInt32 = 0
        var bytes: (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8) = (
                        0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,
                        0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
                    )
    }

    private func openSMC() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != IO_OBJECT_NULL else { return }
        defer { IOObjectRelease(service) }
        IOServiceOpen(service, mach_task_self_, 0, &smcConnection)
    }

    private func closeSMC() {
        guard smcConnection != 0 else { return }
        IOServiceClose(smcConnection)
        smcConnection = 0
    }

    private func smcFourCC(_ key: String) -> UInt32 {
        Array(key.utf8).prefix(4).reduce(0) { ($0 << 8) | UInt32($1) }
    }

    private func smcFourCCToString(_ code: UInt32) -> String {
        let bytes: [UInt8] = [
            UInt8((code >> 24) & 0xFF),
            UInt8((code >> 16) & 0xFF),
            UInt8((code >> 8) & 0xFF),
            UInt8(code & 0xFF)
        ]
        return String(bytes: bytes, encoding: .ascii) ?? ""
    }

    private func smcKeyCount() -> UInt32 {
        var input = SMCKeyData()
        var output = SMCKeyData()
        let structSize = MemoryLayout<SMCKeyData>.stride

        input.key = smcFourCC("#KEY")
        input.data8 = 9
        var size = structSize
        var kr: kern_return_t = kIOReturnError
        withUnsafeBytes(of: &input) { inPtr in
            withUnsafeMutableBytes(of: &output) { outPtr in
                kr = IOConnectCallStructMethod(smcConnection, 2, inPtr.baseAddress, structSize, outPtr.baseAddress, &size)
            }
        }
        let dataSize = (kr == kIOReturnSuccess && output.keyInfo.dataSize > 0)
            ? output.keyInfo.dataSize : UInt32(4)

        input = SMCKeyData(); output = SMCKeyData(); size = structSize
        input.key = smcFourCC("#KEY")
        input.keyInfo.dataSize = dataSize
        input.data8 = 5
        withUnsafeBytes(of: &input) { inPtr in
            withUnsafeMutableBytes(of: &output) { outPtr in
                kr = IOConnectCallStructMethod(smcConnection, 2, inPtr.baseAddress, structSize, outPtr.baseAddress, &size)
            }
        }
        guard kr == kIOReturnSuccess else { return 0 }

        return (UInt32(output.bytes.0) << 24) | (UInt32(output.bytes.1) << 16)
             | (UInt32(output.bytes.2) << 8)  |  UInt32(output.bytes.3)
    }

    private func smcKeyAtIndex(_ index: UInt32) -> String? {
        var input = SMCKeyData()
        var output = SMCKeyData()
        let structSize = MemoryLayout<SMCKeyData>.stride
        input.data8 = 8  // kSMCGetKeyFromIndex
        input.data32 = index

        var size = structSize
        var kr: kern_return_t = kIOReturnError
        withUnsafeBytes(of: &input) { inPtr in
            withUnsafeMutableBytes(of: &output) { outPtr in
                kr = IOConnectCallStructMethod(smcConnection, 2, inPtr.baseAddress, structSize, outPtr.baseAddress, &size)
            }
        }
        guard kr == kIOReturnSuccess, output.key != 0 else { return nil }
        return smcFourCCToString(output.key)
    }

    private func smcRead(_ key: String) -> Double? {
        var input = SMCKeyData()
        var output = SMCKeyData()
        let structSize = MemoryLayout<SMCKeyData>.stride

        input.key = smcFourCC(key)
        input.data8 = 9  // kSMCGetKeyInfo

        var size = structSize
        var kr: kern_return_t = kIOReturnError
        withUnsafeBytes(of: &input) { inPtr in
            withUnsafeMutableBytes(of: &output) { outPtr in
                kr = IOConnectCallStructMethod(smcConnection, 2, inPtr.baseAddress, structSize, outPtr.baseAddress, &size)
            }
        }
        guard kr == kIOReturnSuccess, output.keyInfo.dataSize > 0 else { return nil }

        let dataSize = output.keyInfo.dataSize
        let dataType = output.keyInfo.dataType

        input = SMCKeyData(); output = SMCKeyData(); size = structSize
        input.key = smcFourCC(key)
        input.keyInfo.dataSize = dataSize
        input.data8 = 5  // kSMCReadKey

        withUnsafeBytes(of: &input) { inPtr in
            withUnsafeMutableBytes(of: &output) { outPtr in
                kr = IOConnectCallStructMethod(smcConnection, 2, inPtr.baseAddress, structSize, outPtr.baseAddress, &size)
            }
        }
        guard kr == kIOReturnSuccess else { return nil }

        // SMC data is big-endian; all types are assembled byte-by-byte accordingly.
        switch dataType {
        case smcFourCC("SP78"):
            // Signed 7.8 fixed-point
            let raw = (UInt16(output.bytes.0) << 8) | UInt16(output.bytes.1)
            return Double(Int16(bitPattern: raw)) / 256.0
        case smcFourCC("sp5a"):
            // Signed 5.10 fixed-point
            let raw = (UInt16(output.bytes.0) << 8) | UInt16(output.bytes.1)
            return Double(Int16(bitPattern: raw)) / 1024.0
        case smcFourCC("sp4b"):
            // Signed 4.11 fixed-point
            let raw = (UInt16(output.bytes.0) << 8) | UInt16(output.bytes.1)
            return Double(Int16(bitPattern: raw)) / 2048.0
        case smcFourCC("flt "):
            // IEEE 754 float; assemble bits explicitly to avoid host endianness issues
            let bits = (UInt32(output.bytes.0) << 24) | (UInt32(output.bytes.1) << 16)
                     | (UInt32(output.bytes.2) << 8)  |  UInt32(output.bytes.3)
            return Double(Float32(bitPattern: bits))
        case smcFourCC("ui8 "):
            return Double(output.bytes.0)
        case smcFourCC("ui16"):
            let raw = (UInt16(output.bytes.0) << 8) | UInt16(output.bytes.1)
            return Double(raw)
        default:
            return nil
        }
    }
}
