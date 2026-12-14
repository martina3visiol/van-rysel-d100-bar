import Combine
import CoreBluetooth
import Foundation

final class Trainer: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    @Published private(set) var status = "Disconnected"
    @Published private(set) var deviceName: String?
    @Published private(set) var firmware: String?
    @Published private(set) var connecting = false
    @Published private(set) var ready = false
    @Published private(set) var busy = false
    @Published private(set) var power: Int?
    @Published private(set) var speed: Double?
    @Published private(set) var cadence: Double?
    @Published private(set) var target: FTMS.Target?
    @Published private(set) var powerRange: FTMS.Range?
    @Published private(set) var resistanceRange: FTMS.Range?
    @Published private(set) var inclinationRange: FTMS.Range?

    private struct Operation {
        let bytes: [UInt8]
        var target: FTMS.Target? = nil
    }

    private let ftmsService = CBUUID(string: "1826")
    private let deviceInfo = CBUUID(string: "180A")
    private var central: CBCentralManager?
    private var device: CBPeripheral?
    private var discoveryEnd: Date?
    private var rejectedDevices: Set<UUID> = []
    private var pendingFTMS: CBService?
    private var controlPoint: CBCharacteristic?
    private var targetFeatures: UInt16?
    private var controlSubscribed = false
    private var completedRanges = Set<String>()
    private var ownsControl = false
    private var started = false
    private var inFlight: Operation?
    private var queue: [Operation] = []
    private var activeRequest: FTMS.Target?
    private var queuedPower: Int?
    private var closing = false
    private var deadline: Timer?
    private var telemetryExpiry: Timer?
    private var afterClose: (() -> Void)?

    func connect() {
        guard !connecting, device == nil, !closing else { return }
        connecting = true
        status = "Waiting for Bluetooth…"
        setDeadline(30) { [weak self] in self?.close("Bluetooth unavailable or permission pending") }
        if let central { centralManagerDidUpdateState(central) }
        else { central = CBCentralManager(delegate: self, queue: nil) }
    }

    var powerAdjustmentBase: Int? {
        if let queuedPower { return queuedPower }
        if case .power(let watts)? = activeRequest ?? target { return watts }
        return nil
    }

    var confirmedWatts: Int? {
        guard case .power(let watts)? = target else { return nil }
        return watts
    }

    var canAdjustPower: Bool {
        guard ready, !closing, powerRange != nil else { return false }
        if busy {
            if case .power? = activeRequest { return true }
            return false
        }
        return true
    }

    @discardableResult
    func adjustPower(to watts: Int) -> Bool {
        guard canAdjustPower, accepts(.power(watts)) else { return false }
        if busy {
            guard case .power(let activeWatts)? = activeRequest else { return false }
            queuedPower = watts == activeWatts ? nil : watts
            return true
        }
        if started, confirmedWatts == watts { return true }
        return apply(.power(watts))
    }

    @discardableResult
    func apply(_ selection: FTMS.Target) -> Bool {
        guard ready, !busy, !closing, accepts(selection) else { return false }
        activeRequest = selection
        if !ownsControl { queue.append(Operation(bytes: [0x00])) }
        queue.append(Operation(bytes: selection.command, target: selection))
        if !started { queue.append(Operation(bytes: [0x07])) }
        busy = true
        status = "Applying \(selection.label)…"
        sendNext()
        return true
    }

    func stop() {
        guard ready, !closing, ownsControl || inFlight != nil else { return }
        enqueueStop()
    }

    func disconnect(completion: (() -> Void)? = nil) {
        if let completion { afterClose = completion }
        guard !closing else { return }
        closing = true
        if ready && (ownsControl || inFlight != nil) { enqueueStop() }
        else { close("Disconnected") }
    }

    private func enqueueStop() {
        guard inFlight?.bytes.first != 0x08, queue.first?.bytes.first != 0x08 else { return }
        activeRequest = nil
        queuedPower = nil
        queue = [Operation(bytes: [0x08, 0x01])]
        status = "Stopping…"
        busy = true
        if inFlight == nil { sendNext() }
    }

    private func accepts(_ selection: FTMS.Target) -> Bool {
        switch selection {
        case .power(let watts): return powerRange?.contains(watts) == true
        case .resistance(let tenths): return (0...255).contains(tenths) && resistanceRange?.contains(tenths) == true
        case .grade(let hundredths):
            return hundredths.isMultiple(of: 10) && inclinationRange?.contains(hundredths / 10) == true
        }
    }

    private func sendNext() {
        guard inFlight == nil, let device, let controlPoint else { return }
        guard !queue.isEmpty else {
            if closing { close("Disconnected") }
            else {
                let nextPower = queuedPower
                queuedPower = nil
                activeRequest = nil
                busy = false
                if let nextPower { _ = adjustPower(to: nextPower) }
            }
            return
        }
        let operation = queue.removeFirst()
        if operation.bytes[0] == 0x08, !ownsControl {
            if closing { close("Disconnected") }
            else {
                busy = false
                status = "Ready"
            }
            return
        }
        inFlight = operation
        device.writeValue(Data(operation.bytes), for: controlPoint, type: .withResponse)
        setDeadline(3) { [weak self] in self?.close("No reply from the trainer. Control state is unknown.") }
    }

    private func handleReply(_ value: Data) {
        guard let operation = inFlight, let opcode = operation.bytes.first,
              let result = FTMS.reply(value, for: opcode) else { return }
        deadline?.invalidate()
        inFlight = nil

        if result == 1 {
            switch opcode {
            case 0x00: ownsControl = true
            case 0x07: started = true
            case 0x08:
                started = false
                target = nil
                status = "Stopped"
            default:
                target = operation.target
            }
            if queue.isEmpty, opcode != 0x08, let target {
                status = "\(target.label) confirmed"
            }
        } else {
            queuedPower = nil
            let pendingStop = queue.first?.bytes.first == 0x08
            if result == 5 {
                ownsControl = false
                started = false
                target = nil
            }
            if !pendingStop { queue.removeAll() }
            let reason: String
            switch result {
            case 2: reason = "Command not supported"
            case 3: reason = "Target rejected"
            case 4: reason = "Trainer could not complete the command"
            case 5: reason = "Trainer control is unavailable"
            default: reason = "Command failed (\(result))"
            }
            status = reason
            if closing && queue.isEmpty {
                close("Disconnected · \(reason)")
                return
            }
        }
        sendNext()
    }

    private func setDeadline(_ seconds: TimeInterval, action: @escaping () -> Void) {
        deadline?.invalidate()
        deadline = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { _ in action() }
    }

    private func close(_ message: String) {
        deadline?.invalidate()
        telemetryExpiry?.invalidate()
        central?.stopScan()
        if let device { central?.cancelPeripheralConnection(device) }
        device = nil
        discoveryEnd = nil
        rejectedDevices.removeAll()
        pendingFTMS = nil
        controlPoint = nil
        targetFeatures = nil
        controlSubscribed = false
        completedRanges.removeAll()
        inFlight = nil
        queue.removeAll()
        activeRequest = nil
        queuedPower = nil
        ownsControl = false
        started = false
        ready = false
        connecting = false
        busy = false
        closing = false
        target = nil
        power = nil
        speed = nil
        cadence = nil
        powerRange = nil
        resistanceRange = nil
        inclinationRange = nil
        deviceName = nil
        firmware = nil
        status = message
        let completion = afterClose
        afterClose = nil
        completion?()
    }

    private func markReady() {
        guard !ready, controlSubscribed, let targetFeatures, completedRanges.count == 3 else { return }
        if targetFeatures & (1 << 2) == 0 { resistanceRange = nil }
        if targetFeatures & (1 << 3) == 0 { powerRange = nil }
        if targetFeatures & (1 << 13) == 0 { inclinationRange = nil }
        deadline?.invalidate()
        connecting = false
        ready = true
        status = "Ready"
    }

    private func scanForTrainer() {
        let end = discoveryEnd ?? Date(timeIntervalSinceNow: 15)
        discoveryEnd = end
        let remaining = end.timeIntervalSinceNow
        let message = "D100 not found. Check power and close other trainer apps."
        guard remaining > 0 else { close(message); return }
        status = "Looking for Van Rysel D100…"
        // Some D100 units omit the FTMS service from their advertising packets.
        central?.scanForPeripherals(withServices: nil)
        setDeadline(remaining) { [weak self] in self?.close(message) }
    }

    private func verifyModel(_ model: String?, peripheral: CBPeripheral) {
        guard let service = pendingFTMS else { return }
        pendingFTMS = nil
        guard TrainerIdentity.isD100(name: deviceName ?? "", model: model) else {
            rejectedDevices.insert(peripheral.identifier)
            central?.cancelPeripheralConnection(peripheral)
            device = nil
            deviceName = nil
            firmware = nil
            scanForTrainer()
            return
        }
        let characteristics = ["2ACC", "2AD2", "2AD5", "2AD6", "2AD8", "2AD9", "2ADA"]
        peripheral.discoverCharacteristics(characteristics.map { CBUUID(string: $0) }, for: service)
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            guard connecting, device == nil else { return }
            scanForTrainer()
        case .poweredOff: close("Turn on Bluetooth to connect")
        case .unauthorized: close("Allow D100 Bar in System Settings → Privacy & Security → Bluetooth")
        case .unsupported: close("Bluetooth LE is unavailable")
        case .resetting:
            if device != nil { close("Bluetooth reset. Reconnect to the trainer.") }
        default: break
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard connecting, device == nil, !rejectedDevices.contains(peripheral.identifier) else { return }
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name ?? ""
        guard TrainerIdentity.isCandidate(name) else { return }
        central.stopScan()
        device = peripheral
        deviceName = name
        peripheral.delegate = self
        status = "Connecting to \(name)…"
        central.connect(peripheral)
        setDeadline(12) { [weak self] in self?.close("D100 connection timed out. Close other trainer apps.") }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral === device else { return }
        status = "Reading trainer capabilities…"
        peripheral.discoverServices([ftmsService, deviceInfo])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        if peripheral === device { close(error?.localizedDescription ?? "Could not connect to D100") }
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        if peripheral === device { close("Trainer connection lost") }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === device else { return }
        guard let services = peripheral.services,
              let service = services.first(where: { $0.uuid == ftmsService }), error == nil else {
            close("The trainer did not expose Bluetooth FTMS")
            return
        }
        pendingFTMS = service
        if let info = services.first(where: { $0.uuid == deviceInfo }) {
            peripheral.discoverCharacteristics([CBUUID(string: "2A24"), CBUUID(string: "2A26")], for: info)
        } else {
            verifyModel(nil, peripheral: peripheral)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral === device else { return }
        let characteristics = service.characteristics ?? []
        if service.uuid == deviceInfo {
            if let revision = characteristics.first(where: { $0.uuid == CBUUID(string: "2A26") }) {
                peripheral.readValue(for: revision)
            }
            if let model = characteristics.first(where: { $0.uuid == CBUUID(string: "2A24") }) {
                peripheral.readValue(for: model)
            } else {
                verifyModel(nil, peripheral: peripheral)
            }
            return
        }
        guard error == nil,
              let control = characteristics.first(where: { $0.uuid == CBUUID(string: "2AD9") }),
              characteristics.contains(where: { $0.uuid == CBUUID(string: "2ACC") }) else {
            close("FTMS control is unavailable")
            return
        }
        controlPoint = control
        let rangeIDs: Set<String> = ["2AD5", "2AD6", "2AD8"]
        let available = Set(characteristics.map { $0.uuid.uuidString })
        completedRanges.formUnion(rangeIDs.subtracting(available))
        for characteristic in characteristics {
            switch characteristic.uuid.uuidString {
            case "2ACC", "2AD5", "2AD6", "2AD8": peripheral.readValue(for: characteristic)
            case "2AD2", "2AD9", "2ADA": peripheral.setNotifyValue(true, for: characteristic)
            default: break
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === device, characteristic === controlPoint else { return }
        guard characteristic.isNotifying, error == nil else {
            close("Could not subscribe to FTMS control replies")
            return
        }
        controlSubscribed = true
        markReady()
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        if peripheral === device, characteristic === controlPoint, let error {
            close("Bluetooth write failed · \(error.localizedDescription)")
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === device else { return }
        let value = error == nil ? characteristic.value : nil
        let id = characteristic.uuid.uuidString
        switch id {
        case "2ACC":
            guard let value, value.count >= 8 else { close("Could not read FTMS features"); return }
            targetFeatures = FTMS.word(Array(value), 4)
        case "2AD5", "2AD6", "2AD8":
            completedRanges.insert(id)
            let range = value.flatMap(FTMS.Range.init)
            if id == "2AD5" { inclinationRange = range }
            if id == "2AD6" { resistanceRange = range }
            if id == "2AD8" { powerRange = range }
        case "2AD9":
            if let value { handleReply(value) }
        case "2AD2":
            guard let value, let telemetry = FTMS.Telemetry(value) else { return }
            power = telemetry.power
            speed = telemetry.speed
            cadence = telemetry.cadence
            telemetryExpiry?.invalidate()
            telemetryExpiry = Timer.scheduledTimer(withTimeInterval: 4, repeats: false) { [weak self] _ in
                self?.power = nil
                self?.speed = nil
                self?.cadence = nil
            }
        case "2ADA":
            // Some D100 operations emit a normal Reset status before their reply.
            // Only treat an explicit Control Permission Lost as loss of ownership.
            if value?.first == 0xFF, inFlight == nil {
                ownsControl = false
                started = false
                target = nil
                status = "Trainer control was released"
            }
        case "2A24":
            verifyModel(value.flatMap { String(data: $0, encoding: .utf8) }, peripheral: peripheral)
        case "2A26":
            firmware = value.flatMap { String(data: $0, encoding: .utf8) }
        default: break
        }
        markReady()
    }
}
