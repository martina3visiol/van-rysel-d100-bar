import AppKit
import Combine
import SwiftUI

private enum Mode: String, CaseIterable {
    case erg = "ERG", resistance = "Resistance", slope = "Slope"
}

private final class Targets: ObservableObject {
    @Published var mode = Mode.erg
    @Published var watts = 150
    @Published var resistance = 0
    @Published var incline = 0
    var digitClicks = DigitClicks()
}

private struct TrainerPanel: View {

    @ObservedObject var trainer: Trainer
    let quit: () -> Void
    @ObservedObject var targets: Targets
    @ObservedObject var shortcuts: PowerShortcuts
    let showPowerToast: (Int) -> Void
    let size: NSSize
    private var mode: Mode { targets.mode }

    var body: some View {
        ScrollView { controls }
            .frame(width: size.width, height: size.height)
            .onChange(of: trainer.ready) { ready in
                if ready { alignTargets() }
            }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 10) {
                Image(nsImage: TrainerIcon.template)
                    .resizable().frame(width: 24, height: 24)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Van Rysel D100").font(.headline)
                    Text(trainer.deviceName ?? "Bluetooth trainer").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if trainer.connecting {
                    ProgressView().controlSize(.small).accessibilityLabel("Connecting")
                } else {
                    Circle().fill(trainer.ready ? Color.green : Color.secondary.opacity(0.35))
                        .frame(width: 8, height: 8)
                        .accessibilityLabel(trainer.ready ? "Connected" : "Disconnected")
                }
            }

            HStack(spacing: 0) {
                metric("Power", trainer.power.map(String.init) ?? "—", "W")
                Divider().frame(height: 37)
                metric("Speed", trainer.speed.map { String(format: "%.1f", $0) } ?? "—", "km/h")
                if let cadence = trainer.cadence {
                    Divider().frame(height: 37)
                    metric("Cadence", String(format: "%.0f", cadence), "rpm")
                }
            }
            .padding(.vertical, 11)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 9))

            Picker("Mode", selection: $targets.mode) {
                ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if mode == .erg, let range = selectedRange {
                powerDigits(range)
            } else if let range = selectedRange {
                Stepper(value: selection, in: range.minimum...range.maximum, step: range.increment) {
                    HStack {
                        Text(mode == .slope ? "Gradient" : "Level")
                        Spacer()
                        Text(formatted(selection.wrappedValue)).font(.title3.monospacedDigit().weight(.semibold))
                    }
                }
                .disabled(trainer.busy)
                if range.minimum < range.maximum {
                    Slider(
                        value: Binding(
                            get: { Double(selection.wrappedValue) },
                            set: { selection.wrappedValue = compatible(Int($0.rounded()), range) }
                        ),
                        in: Double(range.minimum)...Double(range.maximum)
                    )
                    .accessibilityLabel("Target \(mode.rawValue)")
                    .disabled(trainer.busy)
                }
                HStack {
                    Text(formatted(range.minimum))
                    Spacer()
                    Text(formatted(range.maximum))
                }
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            } else {
                Text(trainer.ready ? "This mode is unavailable." : "Connect the trainer to set a target.")
                    .foregroundStyle(.secondary)
                    .frame(minHeight: 65, alignment: .leading)
            }

            HStack {
                if mode != .erg {
                    Button(mode == .slope ? "Set slope" : "Set resistance") {
                        let value = selection.wrappedValue
                        trainer.apply(mode == .slope ? .grade(value * 10) : .resistance(value))
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!trainer.ready || trainer.busy || selectedRange?.contains(selection.wrappedValue) != true)
                }

                Button("Stop") {
                    shortcuts.cancelRepeat()
                    targets.digitClicks = DigitClicks()
                    trainer.stop()
                }
                    .disabled(!trainer.canStop)
                Spacer()
                if let target = trainer.target {
                    Text(target.label).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }

            Text(trainer.status)
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("Trainer status")
                .accessibilityValue(trainer.status)

            Divider()
            HStack {
                Toggle("Power shortcuts", isOn: Binding(get: { shortcuts.enabled }, set: shortcuts.setEnabled))
                    .toggleStyle(.switch).controlSize(.small)
                Spacer()
                Text("⌥Z −10 W   ⌥X +10 W").font(.caption).foregroundStyle(.secondary)
            }
            if let error = shortcuts.error {
                Text(error).font(.caption).foregroundStyle(.red)
            }
            HStack {
                if trainer.ready || trainer.connecting {
                    Button(trainer.ready ? "Disconnect" : "Cancel") {
                        shortcuts.cancelRepeat()
                        trainer.disconnect()
                    }
                } else {
                    Button("Connect") { trainer.connect() }.keyboardShortcut(.defaultAction)
                }
                if let firmware = trainer.firmware {
                    Text("Firmware \(firmware)").font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Quit", action: quit).keyboardShortcut("q")
            }
        }
        .padding(17)
    }

    private func powerDigits(_ range: FTMS.Range) -> some View {
        VStack(spacing: 7) {
            HStack(spacing: 12) {
                powerDigit(place: 100, name: "Hundreds")
                powerDigit(place: 10, name: "Tens")
                powerDigit(place: 1, name: "Units")
                Text("W").font(.headline).foregroundStyle(.secondary)
            }
            .disabled(!trainer.canAdjustPower)
            Text("\(range.minimum)–\(range.maximum) W")
                .font(.caption.monospacedDigit())
                .foregroundStyle(range.contains(targets.watts) ? Color.secondary : Color.orange)
                .accessibilityLabel("Valid target range: \(range.minimum) to \(range.maximum) watts")
        }
        .frame(maxWidth: .infinity)
    }

    private let digitTile = CGSize(width: 46, height: 42)

    private func powerDigit(place: Int, name: String) -> some View {
        let digit = targets.watts / place % 10
        return VStack(spacing: 4) {
            digitButton(place: place, name: name, change: 1)

            Text("\(digit)")
                .font(.system(size: 30, weight: .semibold, design: .monospaced))
                .frame(width: digitTile.width, height: digitTile.height)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                .accessibilityLabel(name)
                .accessibilityValue("\(digit)")

            digitButton(place: place, name: name, change: -1)
        }
    }

    private func digitButton(place: Int, name: String, change: Int) -> some View {
        Button {
            let previous = targets.watts
            let watts = targets.digitClicks.press(watts: previous, place: place, change: change,
                                                 at: ProcessInfo.processInfo.systemUptime,
                                                 interval: NSEvent.doubleClickInterval)
            guard watts != previous else { return }
            targets.watts = watts
            if trainer.adjustPower(to: watts) { showPowerToast(watts) }
        } label: {
            Image(systemName: change < 0 ? "minus" : "plus")
                .font(.system(size: 17, weight: .medium))
                .frame(width: digitTile.width, height: digitTile.height)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(change < 0 ? "Decrease" : "Increase") \(name.lowercased())")
    }

    private func alignTargets() {
        targets.digitClicks = DigitClicks()
        targets.watts = compatible(targets.watts, trainer.powerRange)
        targets.resistance = compatible(targets.resistance, trainer.resistanceRange)
        targets.incline = compatible(targets.incline, trainer.inclinationRange)
    }

    private var selectedRange: FTMS.Range? {
        switch mode {
        case .erg: return trainer.powerRange
        case .resistance: return trainer.resistanceRange
        case .slope: return trainer.inclinationRange
        }
    }

    private var selection: Binding<Int> {
        switch mode {
        case .erg: return $targets.watts
        case .resistance: return $targets.resistance
        case .slope: return $targets.incline
        }
    }

    private func compatible(_ value: Int, _ range: FTMS.Range?) -> Int {
        guard let range else { return value }
        let clamped = min(max(value, range.minimum), range.maximum)
        return range.minimum + (clamped - range.minimum) / range.increment * range.increment
    }

    private func formatted(_ value: Int) -> String {
        switch mode {
        case .erg: return "\(value) W"
        case .resistance: return String(format: "%.1f", Double(value) / 10)
        case .slope: return String(format: "%.1f%%", Double(value) / 10)
        }
    }

    private func metric(_ title: String, _ reading: String, _ unit: String) -> some View {
        VStack(spacing: 3) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(reading).font(.title2.monospacedDigit().weight(.semibold))
                Text(unit).font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

private final class AppDelegate: NSObject, NSApplicationDelegate {
    private let trainer = Trainer()
    private let targets = Targets()
    private let popover = NSPopover()
    private var item: NSStatusItem?
    private let toast = PowerToast()
    private lazy var shortcuts = PowerShortcuts { [weak self] change in self?.adjustPower(change) }
    private var subscriptions = Set<AnyCancellable>()
    private var terminating = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.item = item
        item.button?.image = TrainerIcon.template
        item.button?.toolTip = "D100 Bar"
        item.button?.target = self
        item.button?.action = #selector(togglePanel)

        popover.behavior = .transient
        popover.animates = false
        trainer.$power.removeDuplicates().sink { [weak self] value in
            self?.item?.button?.title = value.map { " \($0) W" } ?? ""
        }.store(in: &subscriptions)
        trainer.$ready.removeDuplicates().sink { [weak self] ready in
            self?.shortcuts.setConnected(ready)
        }.store(in: &subscriptions)
        trainer.$waitingForReply.removeDuplicates().sink { [weak self] waiting in
            if waiting {
                self?.shortcuts.cancelRepeat()
                self?.toast.showTimeout()
            }
        }.store(in: &subscriptions)
        trainer.objectWillChange.sink { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                self.toast.update(confirmedWatts: self.trainer.confirmedWatts,
                                  busy: self.trainer.busy, status: self.trainer.status)
            }
        }.store(in: &subscriptions)

        if !UserDefaults.standard.bool(forKey: "hasShownControls") {
            UserDefaults.standard.set(true, forKey: "hasShownControls")
            DispatchQueue.main.async { self.showPanel() }
        }
    }

    @objc private func togglePanel() {
        if popover.isShown { popover.performClose(nil) }
        else { showPanel() }
    }

    private func showPanel() {
        guard !popover.isShown, let button = item?.button else { return }
        let visibleSize = (button.window?.screen ?? NSScreen.main)?.visibleFrame.size
            ?? NSSize(width: 1440, height: 850)
        let size = NSSize(
            width: min(350, max(1, visibleSize.width - 16)),
            height: min(520, max(1, visibleSize.height - 24))
        )
        // Fix the viewport before AppKit anchors the popover to the menu bar.
        let panel = TrainerPanel(trainer: trainer, quit: { NSApp.terminate(nil) }, targets: targets,
                                 shortcuts: shortcuts, showPowerToast: { [weak self] watts in
            guard let self else { return }
            self.toast.show(watts: watts, confirmed: !self.trainer.busy && self.trainer.confirmedWatts == watts)
        }, size: size)
        popover.contentViewController = NSHostingController(rootView: panel)
        popover.contentSize = size
        button.window?.contentView?.layoutSubtreeIfNeeded()
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    private func adjustPower(_ change: Int) {
        guard !terminating, let range = trainer.powerRange else { return }
        let watts = PowerEdit.shortcut(from: trainer.powerAdjustmentBase ?? targets.watts, change: change, range: range)
        guard trainer.adjustPower(to: watts) else { return }
        targets.digitClicks = DigitClicks()
        targets.watts = watts
        targets.mode = .erg
        toast.show(watts: watts, confirmed: !trainer.busy && trainer.confirmedWatts == watts)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPanel()
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if terminating { return .terminateLater }
        terminating = true
        shortcuts.stop()
        trainer.disconnect {
            DispatchQueue.main.async { sender.reply(toApplicationShouldTerminate: true) }
        }
        return .terminateLater
    }
}

@main
struct D100Bar {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
