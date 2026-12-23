import AppKit

/// A non-interactive HUD that never activates D100 Bar or steals key focus.
final class PowerToast {
    private let panel: NSPanel
    private let title = NSTextField(labelWithString: "D100 · ERG")
    private let value = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private var dismissal: DispatchWorkItem?
    private var target: Int?

    init() {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let background = NSVisualEffectView()
        background.material = .hudWindow
        background.blendingMode = .behindWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 20
        background.layer?.masksToBounds = true
        title.font = .systemFont(ofSize: 11, weight: .semibold)
        title.textColor = .secondaryLabelColor
        value.font = .monospacedDigitSystemFont(ofSize: 38, weight: .medium)
        detail.font = .systemFont(ofSize: 11)
        detail.textColor = .secondaryLabelColor
        let stack = NSStackView(views: [title, value, detail])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 7
        stack.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: background.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: background.centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualTo: background.widthAnchor, constant: -20)
        ])
        panel.contentView = background
    }

    func show(watts: Int, confirmed: Bool) {
        title.stringValue = "D100 · ERG"
        target = watts
        value.stringValue = "\(watts) W"
        detail.stringValue = confirmed ? "Confirmed by trainer" : "Applying…"
        present()
    }

    func showTimeout() {
        target = nil
        title.stringValue = "D100 · Load unknown"
        value.stringValue = "…"
        detail.stringValue = "Waiting for trainer confirmation"
        present()
    }

    private func present() {
        let screen = NSScreen.main ?? NSScreen.screens.first
        guard let screen else { return }
        let area = screen.visibleFrame
        let width = min(220, max(1, area.width - 16))
        let height = min(140, max(1, area.height - 16))
        let bottom = min(72, max(8, area.height - height - 8))
        panel.setFrame(NSRect(x: area.midX - width / 2, y: area.minY + bottom,
                              width: width, height: height), display: true)
        panel.orderFrontRegardless()
        dismissal?.cancel()
        let task = DispatchWorkItem { [weak self] in self?.panel.orderOut(nil) }
        dismissal = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: task)
    }

    func update(confirmedWatts: Int?, busy: Bool, status: String) {
        guard panel.isVisible, !busy else { return }
        guard let target else {
            panel.orderOut(nil)
            return
        }
        detail.stringValue = target == confirmedWatts ? "Confirmed by trainer" : status
    }
}
