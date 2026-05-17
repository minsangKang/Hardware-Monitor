import AppKit

private let launchAgentLabel = "com.devminsang.hardwaremonitor"

class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    let monitor = HardwareMonitorService()
    private var hudView: HUDStatusView!
    private var dashboardWindow: DashboardWindow?
    private var updateTimer: Timer?

    // MARK: - Launch at Login

    private var launchAgentPlistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(launchAgentLabel).plist")
    }

    private var isLaunchAtLoginEnabled: Bool {
        FileManager.default.fileExists(atPath: launchAgentPlistURL.path)
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        let plistURL = launchAgentPlistURL
        if enabled {
            let execPath = Bundle.main.executablePath ?? ProcessInfo.processInfo.arguments[0]
            let plist: [String: Any] = [
                "Label": launchAgentLabel,
                "ProgramArguments": [execPath],
                "RunAtLoad": true,
                "KeepAlive": false
            ]
            do {
                try FileManager.default.createDirectory(
                    at: plistURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                try data.write(to: plistURL)
            } catch { return }

            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/bin/launchctl")
            task.arguments = ["load", plistURL.path]
            try? task.run()
        } else {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/bin/launchctl")
            task.arguments = ["unload", plistURL.path]
            try? task.run()
            task.waitUntilExit()
            try? FileManager.default.removeItem(at: plistURL)
        }
    }

    @objc private func toggleLaunchAtLogin() {
        setLaunchAtLogin(!isLaunchAtLoginEnabled)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: 22)
        guard let button = statusItem.button else { return }

        hudView = HUDStatusView(frame: NSRect(x: 2, y: 1, width: 18, height: 18))
        button.addSubview(hudView)
        button.target = self
        button.action = #selector(handleClick)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])

        updateTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.hudView.update(
                cpu: self.monitor.cpuUsage,
                gpu: self.monitor.gpuUsage,
                ram: self.monitor.ramUsage,
                temp: self.monitor.temperature
            )
        }
        updateTimer?.fire()
    }

    @objc private func handleClick() {
        guard let event = NSApp.currentEvent else { return }
        if event.type == .rightMouseUp {
            let menu = NSMenu()
            let loginItem = NSMenuItem(title: "로그인 시 열기", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
            loginItem.state = isLaunchAtLoginEnabled ? .on : .off
            menu.addItem(loginItem)
            menu.addItem(NSMenuItem.separator())
            menu.addItem(NSMenuItem(title: "Hardware Monitor 종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else {
            toggleDashboard()
        }
    }

    private func toggleDashboard() {
        if dashboardWindow == nil {
            dashboardWindow = DashboardWindow(monitor: monitor)
        }
        guard let window = dashboardWindow else { return }
        if window.isVisible {
            window.orderOut(nil)
        } else {
            positionWindowNearStatusItem(window)
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func positionWindowNearStatusItem(_ window: NSWindow) {
        guard let button = statusItem.button,
              let buttonWindow = button.window else { window.center(); return }
        let screenRect = buttonWindow.convertToScreen(button.frame)
        let x = screenRect.midX - window.frame.width / 2
        let y = screenRect.minY - window.frame.height - 6
        window.setFrameOrigin(NSPoint(x: x, y: y))
    }

    func applicationWillTerminate(_ notification: Notification) {
        updateTimer?.invalidate()
    }
}
