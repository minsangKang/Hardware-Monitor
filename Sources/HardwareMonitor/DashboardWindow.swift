import AppKit

// MARK: - Window

class DashboardWindow: NSWindow {
    private let contentVC: DashboardContentViewController

    // MARK: - Size Constraints
    private let minFrameWidth: CGFloat = 300
    private let minFrameHeight: CGFloat = 330

    init(monitor: HardwareMonitorService) {
        self.contentVC = DashboardContentViewController(monitor: monitor)
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 350, height: 350),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        self.minSize = NSSize(width: minFrameWidth, height: minFrameHeight)
        title = "Hardware Monitor"
        isReleasedWhenClosed = false
        contentViewController = contentVC
    }

    deinit { contentVC.invalidate() }
}

// MARK: - Content View Controller

private class DashboardContentViewController: NSViewController {
    private let monitor: HardwareMonitorService
    private var panels: [MetricKind: MetricPanel] = [:]
    private var histories: [MetricKind: [Double]]
    private var updateTimer: Timer?
    private let pad: CGFloat = 12

    init(monitor: HardwareMonitorService) {
        self.monitor = monitor
        self.histories = Dictionary(
            uniqueKeysWithValues: MetricKind.allCases.map { ($0, Array(repeating: 0, count: 60)) }
        )
        super.init(nibName: nil, bundle: nil)
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor(white: 0.10, alpha: 1).cgColor
        buildPanels()
        startTimer()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLayout() {
        super.viewDidLayout()
        layoutPanels()
    }

    private func buildPanels() {
        let pw = (view.bounds.width - pad * 3) / 2
        let ph = (view.bounds.height - pad * 3) / 2

        let specs: [(MetricKind, CGFloat, CGFloat)] = [
            (.cpu,  pad,            ph + pad * 2),
            (.gpu,  pw + pad * 2,   ph + pad * 2),
            (.ram,  pad,            pad),
            (.temp, pw + pad * 2,   pad)
        ]
        for (kind, x, y) in specs {
            let panel = MetricPanel(frame: NSRect(x: x, y: y, width: pw, height: ph), kind: kind)
            view.addSubview(panel)
            panels[kind] = panel
        }
    }

    private func layoutPanels() {
        let pw = (view.bounds.width - pad * 3) / 2
        let ph = (view.bounds.height - pad * 3) / 2

        let positions: [MetricKind: (CGFloat, CGFloat)] = [
            .cpu:  (pad,            ph + pad * 2),
            .gpu:  (pw + pad * 2,   ph + pad * 2),
            .ram:  (pad,            pad),
            .temp: (pw + pad * 2,   pad)
        ]
        for (kind, pos) in positions {
            panels[kind]?.frame = NSRect(x: pos.0, y: pos.1, width: pw, height: ph)
        }
    }

    private func startTimer() {
        updateTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
        updateTimer?.fire()
    }

    func invalidate() {
        updateTimer?.invalidate()
    }

    private func tick() {
        let readings: [MetricKind: Double] = [
            .cpu:  monitor.cpuUsage,
            .gpu:  monitor.gpuUsage,
            .ram:  monitor.ramUsage,
            .temp: min(monitor.temperature, 120)
        ]
        for (kind, val) in readings {
            histories[kind]?.removeFirst()
            histories[kind]?.append(val)
            if let panel = panels[kind], let hist = histories[kind] {
                panel.update(value: val, history: hist)
            }
        }
    }
}

// MARK: - Metric kind

enum MetricKind: CaseIterable {
    case cpu, gpu, ram, temp

    var label: String {
        switch self {
        case .cpu:  return "CPU"
        case .gpu:  return "GPU"
        case .ram:  return "RAM"
        case .temp: return "TEMP"
        }
    }
    var unit: String {
        switch self {
        case .cpu, .gpu, .ram: return "%"
        case .temp:            return "°C"
        }
    }
    var maxValue: Double {
        switch self {
        case .cpu, .gpu, .ram: return 100
        case .temp:            return 120
        }
    }
}

// MARK: - Metric panel

class MetricPanel: NSView {
    private let kind: MetricKind
    private let titleLabel = NSTextField(labelWithString: "")
    private let gaugeView   = CircularGaugeView()
    private let chartView   = HistoryChartView()

    init(frame: NSRect, kind: MetricKind) {
        self.kind = kind
        super.init(frame: frame)

        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 0.16, alpha: 1).cgColor
        layer?.cornerRadius = 10

        titleLabel.stringValue = kind.label
        titleLabel.font        = .systemFont(ofSize: 11, weight: .semibold)
        titleLabel.textColor   = NSColor(white: 0.55, alpha: 1)
        titleLabel.alignment   = .center

        addSubview(titleLabel)
        addSubview(gaugeView)
        addSubview(chartView)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        let chartH: CGFloat = 42
        let gaugeSize = min(w - 40, h - chartH - 26)

        titleLabel.frame = NSRect(x: 0, y: h - 22, width: w, height: 18)
        gaugeView.frame  = NSRect(x: (w - gaugeSize) / 2, y: chartH + 2,
                                  width: gaugeSize, height: gaugeSize)
        chartView.frame  = NSRect(x: 8, y: 6, width: w - 16, height: chartH - 6)
    }

    func update(value: Double, history: [Double]) {
        let color = kind == .temp ? tempColor(value) : usageColor(value)
        let text  = kind == .temp
            ? String(format: "%.0f°C", value)
            : String(format: "%.0f%%", value)

        gaugeView.progress    = value / kind.maxValue
        gaugeView.centerText  = text
        gaugeView.color       = color
        gaugeView.needsDisplay = true

        chartView.history    = history
        chartView.maxValue   = kind.maxValue
        chartView.color      = color
        chartView.needsDisplay = true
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

// MARK: - Circular gauge

class CircularGaugeView: NSView {
    var progress:   Double   = 0
    var color:      NSColor  = .systemGreen
    var centerText: String   = "0%"

    override func draw(_ dirtyRect: NSRect) {
        let c = NSPoint(x: bounds.midX, y: bounds.midY)
        let r = min(bounds.width, bounds.height) / 2 - 8
        let lw: CGFloat = 9

        // Background track
        let track = NSBezierPath()
        track.appendArc(withCenter: c, radius: r, startAngle: 0, endAngle: 360)
        track.lineWidth = lw
        NSColor(white: 0.28, alpha: 1).setStroke()
        track.stroke()

        // Progress arc (12-o'clock start, clockwise)
        if progress > 0.001 {
            let arc = NSBezierPath()
            arc.appendArc(withCenter: c, radius: r,
                          startAngle: 90,
                          endAngle: CGFloat(90 - progress * 360),
                          clockwise: true)
            arc.lineWidth = lw
            arc.lineCapStyle = .round
            color.setStroke()
            arc.stroke()
        }

        // Center value text
        let fontSize = min(bounds.width / 4.2, 20)
        let attrs: [NSAttributedString.Key: Any] = [
            .font:            NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .bold),
            .foregroundColor: NSColor.white
        ]
        let str = NSAttributedString(string: centerText, attributes: attrs)
        let sz  = str.size()
        str.draw(at: NSPoint(x: bounds.midX - sz.width / 2,
                             y: bounds.midY - sz.height / 2))
    }
}

// MARK: - History bar chart

class HistoryChartView: NSView {
    var history:   [Double] = []
    var maxValue: Double    = 100
    var color:    NSColor   = .systemGreen

    override func draw(_ dirtyRect: NSRect) {
        guard !history.isEmpty else { return }
        let barW = bounds.width / CGFloat(history.count)
        for (i, val) in history.enumerated() {
            let barH = CGFloat(val / maxValue) * bounds.height
            let rect = NSRect(
                x: CGFloat(i) * barW,
                y: 0,
                width: max(barW - 1, 1),
                height: max(barH, 1)
            )
            color.withAlphaComponent(0.75).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 1, yRadius: 1).fill()
        }
    }
}
