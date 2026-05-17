import AppKit

class HUDStatusView: NSView {
    private var cpuUsage: Double = 0
    private var gpuUsage: Double = 0
    private var ramUsage: Double = 0
    private var temperature: Double = 0

    func update(cpu: Double, gpu: Double, ram: Double, temp: Double) {
        cpuUsage = cpu; gpuUsage = gpu; ramUsage = ram; temperature = temp
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let d: CGFloat = 7
        let gap: CGFloat = 2
        let ox = (bounds.width  - d * 2 - gap) / 2
        let oy = (bounds.height - d * 2 - gap) / 2

        dot(NSRect(x: ox,           y: oy + d + gap, width: d, height: d), usageColor(cpuUsage))
        dot(NSRect(x: ox + d + gap, y: oy + d + gap, width: d, height: d), usageColor(gpuUsage))
        dot(NSRect(x: ox,           y: oy,           width: d, height: d), usageColor(ramUsage))
        dot(NSRect(x: ox + d + gap, y: oy,           width: d, height: d), tempColor(temperature))
    }

    private func dot(_ rect: NSRect, _ color: NSColor) {
        color.setFill()
        NSBezierPath(ovalIn: rect).fill()
    }

    private func usageColor(_ v: Double) -> NSColor {
        if v < 50 { return .systemGreen }
        if v < 75 { return .systemYellow }
        if v < 90 { return .systemOrange }
        return .systemRed
    }

    private func tempColor(_ t: Double) -> NSColor {
        if t < 50 { return .systemGreen }
        if t < 60 { return .systemYellow }
        if t < 65 { return .systemOrange }
        return .systemRed
    }
}
