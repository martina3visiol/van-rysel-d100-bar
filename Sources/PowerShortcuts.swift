import Carbon
import Combine
import CoreGraphics
import Foundation

final class PowerShortcuts: ObservableObject {
    @Published private(set) var enabled = UserDefaults.standard.object(forKey: "powerShortcutsEnabled") as? Bool ?? true
    @Published private(set) var error: String?
    private var connected = false
    private var handler: EventHandlerRef?
    private var keys: [EventHotKeyRef] = []
    private var hold = KeyHold()
    private var timer: Timer?
    private let optionHeld: () -> Bool
    private let adjust: (Int) -> Void
    private static let signature: OSType = 0x44313030

    init(optionHeld: @escaping () -> Bool = { CGEventSource.flagsState(.combinedSessionState).contains(.maskAlternate) },
         adjust: @escaping (Int) -> Void) {
        self.optionHeld = optionHeld
        self.adjust = adjust
    }

    func setEnabled(_ enabled: Bool) {
        self.enabled = enabled
        UserDefaults.standard.set(enabled, forKey: "powerShortcutsEnabled")
        configure()
    }

    func setConnected(_ connected: Bool) {
        self.connected = connected
        configure()
    }

    private func configure() {
        stop()
        error = nil
        guard enabled, connected else { return }
        let eventTypes = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, context -> OSStatus in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let result = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard result == noErr, id.signature == PowerShortcuts.signature,
                  let direction = KeyHold.Direction(rawValue: id.id) else { return OSStatus(eventNotHandledErr) }
            let owner = Unmanaged<PowerShortcuts>.fromOpaque(context).takeUnretainedValue()
            if GetEventKind(event) == kEventHotKeyPressed { owner.press(direction) }
            else { owner.release(direction) }
            return noErr
        }, eventTypes.count, eventTypes, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else {
            error = "Could not enable power shortcuts (\(status))."
            return
        }

        for (index, keyCode) in [kVK_ANSI_Z, kVK_ANSI_X].enumerated() {
            var key: EventHotKeyRef?
            let id = EventHotKeyID(signature: Self.signature, id: UInt32(index + 1))
            let result = RegisterEventHotKey(UInt32(keyCode), UInt32(optionKey), id,
                                             GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &key)
            guard result == noErr, let key else {
                stop()
                let label = index == 0 ? "⌥Z" : "⌥X"
                error = result == eventHotKeyExistsErr ? "\(label) is already in use." : "Could not register \(label) (\(result))."
                return
            }
            keys.append(key)
        }
    }

    private func press(_ direction: KeyHold.Direction) {
        guard hold.press(direction) else { return }
        timer?.invalidate()
        adjust(direction.watts)
        let timer = Timer(fire: Date(timeIntervalSinceNow: KeyHold.initialDelay),
                          interval: KeyHold.interval, repeats: true) { [weak self] _ in
            guard let self, let direction = self.hold.repeating else { return }
            // Also stop if Option is released before the letter key.
            guard self.optionHeld() else {
                self.cancelRepeat()
                return
            }
            self.adjust(direction.watts)
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func release(_ direction: KeyHold.Direction) {
        hold.release(direction)
        if hold.repeating == nil { cancelRepeat() }
    }

    func cancelRepeat() {
        hold.cancelRepeat()
        timer?.invalidate()
        timer = nil
    }

    func stop() {
        cancelRepeat()
        hold = KeyHold()
        keys.forEach { UnregisterEventHotKey($0) }
        keys.removeAll()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }

    deinit { stop() }
}
