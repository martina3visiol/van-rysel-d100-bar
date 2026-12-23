import OSLog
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
    private let cyclingPowerService = CBUUID(string: "1818")
    private let deviceInfo = CBUUID(string: "180A")
    private let rangeCache = FTMS.RangeCache(preferences: .standard)
    private var central: CBCentralManager?
    private var device: CBPeripheral?
    private var trainerModel: String?
    private var joinedExistingLink = false
    private var discoveryEnd: Date?
    private var rejectedDevices: Set<UUID> = []
    private var pendingFTMS: CBService?
    private var pendingModelRead: CBCharacteristic?
    private var sharedProfile: FTMS.SharedD100Profile?
    private var controlPoint: CBCharacteristic?
    private var targetFeatures: UInt16?
    private var controlSubscribed = false
    private var telemetrySubscribed = false
    private var completedRanges = Set<String>()
    private var ownsControl = false
    private var started = false
    private var inFlight: Operation?
    private var queue: [Operation] = []
    private var activeRequest: FTMS.Target?
    private var queuedPower: Int?
    private let log = Logger(subsystem: "it.traininglife.D100Bar", category: "FTMS")
    private var powerTimer: Timer?
    private var sentAt = 0.0
    private var writeAcknowledged = false
    @Published private(set) var waitingForReply = false
    private var loadUnknown = false
    var canStop: Bool { ready && !closing && (busy || ownsControl || (loadUnknown && controlSubscribed)) }
    private var recovering: CBPeripheral?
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
        guard ready, !closing, !waitingForReply, powerRange != nil else { return false }
        if busy {
            if queuedPower != nil { return true }
            if case .power? = activeRequest { return true }
            return false
        }
        return true
    }

    @discardableResult
    func adjustPower(to watts: Int) -> Bool {
        guard canAdjustPower else { return false }
        cancelEdits()
        guard accepts(.power(watts)) else {
            if inFlight == nil { busy = false; status = "Choose a valid power target" }
            return false
        }
        queuedPower = watts
        busy = true
        status = "Editing \(watts) W…"
        powerTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
            self?.powerTimer = nil
            self?.flushPower()
        }
        return true
    }

    private func cancelEdits() {
        powerTimer?.invalidate()
        powerTimer = nil
        queuedPower = nil
    }

    private func flushPower() {
        guard powerTimer == nil, inFlight == nil, let watts = queuedPower else { return }
        queuedPower = nil
        busy = false
        if started, confirmedWatts == watts {
            status = "\(watts) W confirmed"
        } else {
            apply(.power(watts))
        }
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
        guard ready, !closing else { return }
        cancelEdits()
        if loadUnknown && controlSubscribed && !ownsControl && inFlight == nil {
            busy = true
            status = "Requesting control to stop…"
            queue = [Operation(bytes: [0x00]), Operation(bytes: [0x08, 0x01])]
            sendNext()
            return
        }
        guard ownsControl || inFlight != nil else {
            busy = false
            status = "Power edit cancelled"
            return
        }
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
        cancelEdits()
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
        guard inFlight == nil else { return }
        guard !queue.isEmpty else {
            if closing { close("Disconnected") }
            else {
                activeRequest = nil
                busy = queuedPower != nil
                flushPower()
            }
            return
        }
        let operation = queue.removeFirst()
        if operation.bytes[0] == 0x08, !ownsControl {
            if closing { close("Disconnected") }
            else {
                busy = false
                status = "Stop unconfirmed · Control unavailable"
            }
            return
        }
        inFlight = operation
        sentAt = ProcessInfo.processInfo.systemUptime
        writeAcknowledged = false
        log.notice("Send bytes=\(operation.bytes.description, privacy: .public) shared=\(self.joinedExistingLink)")
        setDeadline(3) { [weak self] in self?.replyTimeout() }
        #if TESTING
        if let testWrite { testWrite(operation.bytes); return }
        #endif
        guard let device, let controlPoint else { close("Control unavailable"); return }
        device.writeValue(Data(operation.bytes), for: controlPoint, type: .withResponse)
    }

    private var elapsedMS: Int {
        Int((ProcessInfo.processInfo.systemUptime - sentAt) * 1000)
    }

    private func replyTimeout() {
        guard let opcode = inFlight?.bytes.first else { return }
        log.error("Timeout op=\(opcode) ms=\(self.elapsedMS) writeAck=\(self.writeAcknowledged)")
        loadUnknown = true
        let stopping = opcode == 0x08 || queue.first?.bytes.first == 0x08
        if closing || stopping {
            close("Stop unconfirmed. Trainer load unknown.")
            return
        }
        if !waitingForReply {
            waitingForReply = true
            cancelEdits()
            activeRequest = nil
            queue.removeAll()
            target = nil
            status = "Waiting for trainer confirmation · Load unknown"
            setDeadline(3) { [weak self] in self?.replyTimeout() }
            return
        }
        let previous = device
        close("No confirmation · Load unknown")
        // Wait for CoreBluetooth to finish cancelling this session before rejoining it.
        guard let previous else { return }
        recovering = previous
        connecting = true
        status = "Reconnecting · Load unknown"
        setDeadline(5) { [weak self] in self?.close("Reconnect failed · Load unknown") }
    }

    #if TESTING
    var testWrite: (([UInt8]) -> Void)?
    func simulateReady(_ range: FTMS.Range) { ready = true; powerRange = range; controlSubscribed = true }
    func simulateReply(_ bytes: [UInt8]) { handleReply(Data(bytes)) }
    func expireDeadline() { deadline?.fire() }
    func finishEditing() { powerTimer?.fire() }
    #endif

    private func recordWrite(_ error: Error?) {
        log.notice("Write op=\(self.inFlight?.bytes.first ?? 255) ms=\(self.elapsedMS) error=\((error as NSError?)?.code ?? 0)")
        if let error { close("Bluetooth write failed · \(error.localizedDescription)") }
        else { writeAcknowledged = true }
    }

    private func handleReply(_ value: Data) {
        log.notice("Reply bytes=\(Array(value).description, privacy: .public) ms=\(self.elapsedMS) pending=\(self.inFlight != nil)")
        guard let operation = inFlight, let opcode = operation.bytes.first,
              let result = FTMS.reply(value, for: opcode) else { return }
        deadline?.invalidate()
        inFlight = nil
        let late = waitingForReply
        waitingForReply = false

        if result == 1 {
            switch opcode {
            case 0x00: ownsControl = true
            case 0x07: started = true; loadUnknown = false
            case 0x08:
                started = false
                loadUnknown = false
                target = nil
                status = "Stopped"
            default:
                target = late && !started ? nil : operation.target
                if started { loadUnknown = false }
            }
            if late && queue.isEmpty {
                status = target.map { "\($0.label) confirmed late" } ?? "Late reply · Select a new target"
            } else if queue.isEmpty, opcode != 0x08, let target {
                status = "\(target.label) confirmed"
            }
        } else {
            cancelEdits()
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
        recovering = nil
        waitingForReply = false
        central?.stopScan()
        ready = false
        clearCandidate()
        discoveryEnd = nil
        rejectedDevices.removeAll()
        inFlight = nil
        queue.removeAll()
        activeRequest = nil
        cancelEdits()
        ownsControl = false
        started = false
        connecting = false
        busy = false
        closing = false
        target = nil
        status = message
        let completion = afterClose
        afterClose = nil
        completion?()
    }

    private func markReady() {
        guard !ready else { return }
        if joinedExistingLink {
            guard telemetrySubscribed, sharedProfile == nil || controlSubscribed else { return }
        } else {
            guard controlSubscribed, let targetFeatures, completedRanges.count == 3 else { return }
            if targetFeatures & (1 << 2) == 0 { resistanceRange = nil }
            if targetFeatures & (1 << 3) == 0 { powerRange = nil }
            if targetFeatures & (1 << 13) == 0 { inclinationRange = nil }
            if let device {
                let measured = FTMS.SharedD100Profile(power: powerRange, resistance: resistanceRange,
                                                      inclination: inclinationRange)
                rangeCache.save(measured, for: device.identifier, model: trainerModel, firmware: firmware)
            }
        }
        deadline?.invalidate()
        let recovered = recovering != nil
        recovering = nil
        connecting = false
        ready = true
        if (recovered || loadUnknown) && powerRange != nil {
            status = "Reconnected · Load unknown · Select a new target"
        } else if joinedExistingLink {
            status = sharedProfile == nil ? "Shared Bluetooth · Read only" : "Ready · Shared Bluetooth"
        } else {
            status = "Ready"
        }
    }

    private func findTrainer(checkConnected: Bool = true) {
        guard let central else { return }
        let end = discoveryEnd ?? Date(timeIntervalSinceNow: 15)
        discoveryEnd = end
        let remaining = end.timeIntervalSinceNow
        let message = "D100 not found. Check power and disconnect it from other devices."
        guard remaining > 0 else { close(message); return }
        if checkConnected {
            let connected = central.retrieveConnectedPeripherals(withServices: [ftmsService, cyclingPowerService])
            if let trainer = connected.first(where: {
                !rejectedDevices.contains($0.identifier) && TrainerIdentity.isCandidate($0.name ?? "")
            }), let name = trainer.name {
                connect(to: trainer, name: name, sharingLink: true)
                return
            }
        }
        status = "Looking for Van Rysel D100…"
        // Some D100 units omit the FTMS service from their advertising packets.
        central.scanForPeripherals(withServices: nil)
        setDeadline(remaining) { [weak self] in self?.close(message) }
    }

    private func connect(to peripheral: CBPeripheral, name: String, sharingLink: Bool) {
        guard let central else { return }
        central.stopScan()
        device = peripheral
        deviceName = name
        joinedExistingLink = sharingLink
        peripheral.delegate = self
        status = sharingLink ? "Joining the Mac’s D100 Bluetooth connection…" : "Connecting to \(name)…"
        central.connect(peripheral)
        setDeadline(12) { [weak self] in
            self?.connectionFailed("D100 connection timed out. Check power and other devices.")
        }
    }

    private func clearCandidate() {
        if let device { central?.cancelPeripheralConnection(device) }
        device = nil
        trainerModel = nil
        joinedExistingLink = false
        pendingFTMS = nil
        pendingModelRead = nil
        sharedProfile = nil
        controlPoint = nil
        targetFeatures = nil
        controlSubscribed = false
        telemetrySubscribed = false
        completedRanges.removeAll()
        deviceName = nil
        firmware = nil
        telemetryExpiry?.invalidate()
        power = nil
        speed = nil
        cadence = nil
        powerRange = nil
        resistanceRange = nil
        inclinationRange = nil
    }

    private func connectionFailed(_ message: String) {
        if recovering == nil, joinedExistingLink, !ready, let discoveryEnd, discoveryEnd > Date() {
            clearCandidate()
            findTrainer(checkConnected: false)
        } else {
            close(message)
        }
    }

    private func verifyModel(_ model: String?, peripheral: CBPeripheral) {
        guard let service = pendingFTMS else { return }
        pendingFTMS = nil
        guard TrainerIdentity.isD100(name: deviceName ?? "", model: model) else {
            guard recovering == nil else { close("Could not verify D100"); return }
            rejectedDevices.insert(peripheral.identifier)
            clearCandidate()
            findTrainer()
            return
        }
        trainerModel = model
        if joinedExistingLink {
            sharedProfile = rangeCache.load(for: peripheral.identifier, model: model, firmware: firmware)
                ?? FTMS.SharedD100Profile(model: model, firmware: firmware)
        }
        let characteristics = ["2ACC", "2AD2", "2AD5", "2AD6", "2AD8", "2AD9", "2ADA"]
        peripheral.discoverCharacteristics(characteristics.map { CBUUID(string: $0) }, for: service)
    }

    private func readModel(from peripheral: CBPeripheral) {
        if let model = pendingModelRead {
            pendingModelRead = nil
            peripheral.readValue(for: model)
        } else {
            verifyModel(nil, peripheral: peripheral)
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            guard connecting, device == nil, recovering == nil else { return }
            findTrainer()
        case .poweredOff: close("Turn on Bluetooth to connect")
        case .unauthorized: close("Allow D100 Bar in System Settings → Privacy & Security → Bluetooth")
        case .unsupported: close("Bluetooth LE is unavailable")
        case .resetting:
            if device != nil || recovering != nil { close("Bluetooth reset. Reconnect to the trainer.") }
        default: break
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard connecting, device == nil, recovering == nil, !rejectedDevices.contains(peripheral.identifier) else { return }
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name ?? ""
        guard TrainerIdentity.isCandidate(name) else { return }
        connect(to: peripheral, name: name, sharingLink: false)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral === device else { return }
        status = "Reading trainer capabilities…"
        peripheral.discoverServices([ftmsService, deviceInfo])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        if peripheral === device { connectionFailed(error?.localizedDescription ?? "Could not connect to D100") }
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        if device == nil, peripheral === recovering, central.state == .poweredOn {
            let shared = central.retrieveConnectedPeripherals(withServices: [ftmsService, cyclingPowerService])
                .contains { $0.identifier == peripheral.identifier }
            log.notice("Recover same trainer shared=\(shared)")
            connect(to: peripheral, name: peripheral.name ?? "D100", sharingLink: shared)
        } else if peripheral === device {
            log.error("Disconnected error=\((error as NSError?)?.code ?? 0)")
            connectionFailed("Trainer connection lost")
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === device else { return }
        guard let services = peripheral.services,
              let service = services.first(where: { $0.uuid == ftmsService }), error == nil else {
            connectionFailed("The trainer did not expose Bluetooth FTMS")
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
            pendingModelRead = characteristics.first(where: { $0.uuid == CBUUID(string: "2A24") })
            if let revision = characteristics.first(where: { $0.uuid == CBUUID(string: "2A26") }) {
                peripheral.readValue(for: revision)
            } else {
                readModel(from: peripheral)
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
        if joinedExistingLink {
            // A range read stalled the shared link on D100 firmware 0.108, causing
            // macOS to disconnect both apps. Use the limits measured on a direct link.
            powerRange = sharedProfile?.power
            resistanceRange = sharedProfile?.resistance
            inclinationRange = sharedProfile?.inclination
            for characteristic in characteristics {
                switch characteristic.uuid.uuidString {
                case "2AD2": peripheral.setNotifyValue(true, for: characteristic)
                case "2AD9", "2ADA":
                    if sharedProfile != nil { peripheral.setNotifyValue(true, for: characteristic) }
                default: break
                }
            }
            return
        }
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
        guard peripheral === device else { return }
        if characteristic === controlPoint {
            guard characteristic.isNotifying, error == nil else {
                close("Could not subscribe to FTMS control replies")
                return
            }
            controlSubscribed = true
        } else if characteristic.uuid == CBUUID(string: "2AD2") {
            telemetrySubscribed = characteristic.isNotifying && error == nil
        } else {
            return
        }
        markReady()
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        if peripheral === device, characteristic === controlPoint { recordWrite(error) }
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
            guard characteristic === controlPoint else { return }
            if let value { handleReply(value) }
            else { log.error("Missing FTMS value error=\((error as NSError?)?.code ?? 0)") }
        case "2AD2":
            guard let value, let telemetry = FTMS.Telemetry(value) else { return }
            telemetrySubscribed = true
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
                cancelEdits()
                busy = false
                ownsControl = false
                started = false
                target = nil
                status = "Trainer control was released"
            }
        case "2A24":
            verifyModel(value.flatMap { String(data: $0, encoding: .utf8) }, peripheral: peripheral)
        case "2A26":
            firmware = value.flatMap { String(data: $0, encoding: .utf8) }
            readModel(from: peripheral)
        default: break
        }
        markReady()
    }
}
