import CoreBluetooth
import Foundation

/// Talks to a Meshtastic radio over Bluetooth, and keeps trying to get back to it when it goes away.
///
/// The radio queues messages. It signals on `fromNum`; we then read `fromRadio` until it comes back empty.
/// iOS holds a connection request open for as long as it takes, including while the phone is locked, and can
/// relaunch the app for it. It won't if the person swiped the app away: they have to open it again.
final class BluetoothRadio: NSObject, RadioLink {
    private enum ID {
        static let service = CBUUID(string: "6BA1B218-15A8-461F-9FA8-5DCAE273EAFD")
        static let toRadio = CBUUID(string: "F75C76D2-129E-4DAD-A1DD-7866124401E7")
        static let fromRadio = CBUUID(string: "2C55E69E-4993-11ED-B878-0242AC120002")
        static let fromNum = CBUUID(string: "ED9DA18C-A800-4F66-A670-AA7547E34453")
        static let restore = "com.jayfruechte.decentralia.radio"
        static let saved = "savedRadio"
    }

    var onState: ((LinkState) -> Void)?
    var onFound: (([FoundRadio]) -> Void)?
    var onData: ((Data) -> Void)?

    private var central: CBCentralManager?
    private var radio: CBPeripheral?
    private var toRadio: CBCharacteristic?
    private var fromRadio: CBCharacteristic?
    private var found: [UUID: CBPeripheral] = [:]
    private var search = RadioSearch()
    private var connectedCheck: Timer?
    private var wantsScan = false
    private var reading = false
    private var moreWaiting = false
    /// The first write after connecting asks for the radio's settings; a failure there means pairing failed.
    private var askingForConfig = false
    /// The message being written. Only one at a time, so each answer is matched to its own.
    private var sending: ((SendResult) -> Void)?

    private var savedID: UUID? {
        get { UserDefaults.standard.string(forKey: ID.saved).flatMap(UUID.init) }
        set { UserDefaults.standard.set(newValue?.uuidString, forKey: ID.saved) }
    }
    private var name: String { radio?.name ?? "radio" }

    static var hasSavedRadio: Bool { UserDefaults.standard.string(forKey: ID.saved) != nil }

    /// Creating the manager is what makes iOS ask for Bluetooth permission.
    func start() {
        guard central == nil else { return }
        central = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionRestoreIdentifierKey: ID.restore])
    }

    func scan() {
        wantsScan = true
        start()
        guard central?.state == .poweredOn else { return }
        found = [:]
        search = RadioSearch()
        onFound?([])
        central?.scanForPeripherals(withServices: [ID.service])
        findConnected()
        // Another app can take or let go of a radio during the search.
        connectedCheck?.invalidate()
        connectedCheck = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.findConnected() }
    }

    /// Radios this iPhone is already connected to, in any app. Scanning alone doesn't find them.
    private func findConnected() {
        guard let central, central.state == .poweredOn else { return }
        let connected = central.retrieveConnectedPeripherals(withServices: [ID.service])
        for peripheral in connected { found[peripheral.identifier] = peripheral }
        let before = search
        search.connected(Dictionary(connected.map { ($0.identifier, $0.name ?? "Unnamed radio") }, uniquingKeysWith: { first, _ in first }))
        if search != before { onFound?(search.list) }
    }

    func stopScan() {
        wantsScan = false
        connectedCheck?.invalidate()
        connectedCheck = nil
        if central?.state == .poweredOn { central?.stopScan() }
    }

    func connect(_ id: UUID) {
        guard let next = found[id] else { return }
        stopScan()
        if let radio, radio !== next { central?.cancelPeripheralConnection(radio) }
        savedID = id
        attach(next)
        onState?(.connecting(name))
        central?.connect(next)
    }

    func forget() {
        savedID = nil
        if let radio { central?.cancelPeripheralConnection(radio) }
        reset()
        radio = nil
        onState?(.idle)
    }

    func configured() { onState?(.connected(name)) }

    func send(_ message: Data, done: @escaping (SendResult) -> Void) {
        guard sending == nil, !askingForConfig, let radio, radio.state == .connected, let toRadio else { return done(.notSent) }
        sending = done
        radio.writeValue(message, for: toRadio, type: .withResponse)
    }

    private func attach(_ peripheral: CBPeripheral) {
        reset()
        radio = peripheral
        peripheral.delegate = self
    }

    private func reset() {
        toRadio = nil
        fromRadio = nil
        reading = false
        moreWaiting = false
        askingForConfig = false
        finishSending(.uncertain)
    }

    private func finishSending(_ result: SendResult) {
        let done = sending
        sending = nil
        done?(result)
    }

    private func readNext() {
        guard let radio, let fromRadio else { return }
        guard !reading else { moreWaiting = true; return }
        reading = true
        radio.readValue(for: fromRadio)
    }
}

extension BluetoothRadio: CBCentralManagerDelegate {
    func centralManager(_ central: CBCentralManager, willRestoreState state: [String: Any]) {
        if let peripheral = (state[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral])?
            .first(where: { $0.identifier == savedID }) {
            attach(peripheral)
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            if radio == nil, let savedID, let known = central.retrievePeripherals(withIdentifiers: [savedID]).first {
                attach(known)
            }
            if let radio {
                if radio.state == .connected {
                    self.centralManager(central, didConnect: radio)
                } else {
                    onState?(.reconnecting(name))
                    central.connect(radio)
                }
            } else {
                onState?(.idle)
            }
            if wantsScan { scan() }
        case .unauthorized: onState?(.off("Bluetooth access is off for this app. Turn it on in Settings."))
        case .poweredOff:
            reset()
            onState?(.off("Bluetooth is off. Turn it on to reach your radio."))
        case .unsupported: onState?(.off("This device can't use Bluetooth radios."))
        default: break
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi: NSNumber) {
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name ?? "Unnamed radio"
        found[peripheral.identifier] = peripheral
        search.heard(peripheral.identifier, name: name, strength: rssi.intValue)
        onFound?(search.list)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral === radio else { return }
        reset()
        onState?(.loading(name))
        peripheral.discoverServices([ID.service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        retry(peripheral)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        retry(peripheral)
    }

    private func retry(_ peripheral: CBPeripheral) {
        guard peripheral === radio, savedID == peripheral.identifier else { return }
        reset()
        onState?(.reconnecting(name))
        central?.connect(peripheral)
    }
}

extension BluetoothRadio: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let service = peripheral.services?.first(where: { $0.uuid == ID.service }) else { return }
        peripheral.discoverCharacteristics([ID.toRadio, ID.fromRadio, ID.fromNum], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidated: [CBService]) {
        reset()
        peripheral.discoverServices([ID.service])
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        for characteristic in service.characteristics ?? [] {
            switch characteristic.uuid {
            case ID.toRadio: toRadio = characteristic
            case ID.fromRadio: fromRadio = characteristic
            case ID.fromNum: peripheral.setNotifyValue(true, for: characteristic)
            default: break
            }
        }
        // The first protected write or read makes iOS ask for the radio's pairing code.
        if let toRadio {
            askingForConfig = true
            peripheral.writeValue(ToRadio.wantConfig(.random(in: 100_000...UInt32.max)), for: toRadio, type: .withResponse)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        if askingForConfig {
            askingForConfig = false
            if error == nil { readNext() } else { pairingFailed() }
        } else {
            // A message the radio wouldn't take must not unpair it.
            finishSending(error == nil ? .sent : peripheral.state == .connected ? .failed : .uncertain)
            readNext()
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        if characteristic.uuid == ID.fromNum { return readNext() }
        guard characteristic.uuid == ID.fromRadio else { return }
        reading = false
        guard error == nil else { return pairingFailed() }
        if let data = characteristic.value, !data.isEmpty {
            onData?(data)
            readNext()
        } else if moreWaiting {
            moreWaiting = false
            readNext()
        }
    }

    private func pairingFailed() {
        // A dropped connection also ends here; the disconnect callback handles that one.
        guard radio?.state == .connected else { return }
        let failed = name
        forget()
        onState?(.off("Couldn't pair with \(failed). Search again and enter the code shown on the radio."))
    }
}
