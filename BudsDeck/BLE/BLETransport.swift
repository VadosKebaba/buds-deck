// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Vadym (VadosKebaba)

import CoreBluetooth
import Foundation

enum OPOUUID {
    /// Vendor control service. 0x079A is OPPO's Bluetooth SIG company ID.
    static let service = CBUUID(string: "0000079A-D102-11E1-9B23-00025B00A5A5")
    static let write = CBUUID(string: "0100079A-D102-11E1-9B23-00025B00A5A5")
    static let notify = CBUUID(string: "0200079A-D102-11E1-9B23-00025B00A5A5")
    /// Second vendor service the OPOv1 write-up saw replies on.
    static let fe2c = CBUUID(string: "FE2C123A-8366-4814-8EB0-01DE32100BEA")
}

struct DiscoveredDevice: Identifiable, Equatable {
    let id: UUID
    var name: String
    var rssi: Int
    var advertisesOPO: Bool
    var manufacturerID: UInt16?
    var connectedToPhone: Bool

    var nameLooksLikeBuds: Bool {
        let n = name.lowercased()
        return ["oneplus", "buds", "oppo", "enco", "realme", "nord"].contains { n.contains($0) }
    }

    var likelyBuds: Bool {
        advertisesOPO || manufacturerID == 0x079A || nameLooksLikeBuds
    }
}

enum LinkState: Equatable {
    case starting
    case bluetoothOff
    case unauthorized
    case unsupported
    case idle
    case scanning
    case connecting(String)
    case discovering(String)
    case ready(String)
    case failed(String)
}

/// CoreBluetooth side: find the buds, connect, find the OPO characteristics, move bytes.
final class BLETransport: NSObject, ObservableObject {
    @Published private(set) var state: LinkState = .starting
    @Published private(set) var devices: [DiscoveredDevice] = []
    @Published private(set) var gattSummary: [String] = []
    @Published private(set) var connectedName: String?

    var onReady: (() -> Void)?
    var onDisconnect: (() -> Void)?
    var onBytes: (([UInt8], String) -> Void)?
    var onLog: ((String) -> Void)?

    var isReady: Bool {
        if case .ready = state { return true }
        return false
    }

    var isBusy: Bool {
        switch state {
        case .starting, .connecting, .discovering, .scanning: return true
        default: return false
        }
    }

    private var central: CBCentralManager!
    private var known: [UUID: CBPeripheral] = [:]
    private var target: CBPeripheral?
    private var writeChar: CBCharacteristic?
    private var writeType: CBCharacteristicWriteType = .withoutResponse
    private var servicesLeft = 0
    private var controlConfigured = false
    private var wantsScan = false
    private var userDisconnected = false
    private var readyWork: DispatchWorkItem?

    private static let lastDeviceKey = "lastPeripheralID"

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: nil)
    }

    // MARK: Public

    func startScan() {
        wantsScan = true
        guard central.state == .poweredOn else { return }
        addPhoneConnectedPeripherals()
        if !central.isScanning {
            central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        }
        if target == nil { state = .scanning }
    }

    func stopScan() {
        wantsScan = false
        if central.state == .poweredOn && central.isScanning { central.stopScan() }
        if state == .scanning { state = .idle }
    }

    func connect(_ id: UUID) {
        guard central.state == .poweredOn else { return }
        guard let peripheral = known[id] ?? central.retrievePeripherals(withIdentifiers: [id]).first else { return }
        stopScan()
        if let current = target, current.identifier != id {
            central.cancelPeripheralConnection(current)
        }
        userDisconnected = false
        target = peripheral
        known[id] = peripheral
        peripheral.delegate = self
        let name = peripheral.name ?? "earbuds"
        connectedName = peripheral.name
        state = .connecting(name)
        UserDefaults.standard.set(id.uuidString, forKey: Self.lastDeviceKey)
        log("Connecting to \(name) (\(id.uuidString.prefix(8)))")
        central.connect(peripheral, options: nil)
    }

    func disconnect(forget: Bool) {
        userDisconnected = true
        if let t = target { central.cancelPeripheralConnection(t) }
        if forget { UserDefaults.standard.removeObject(forKey: Self.lastDeviceKey) }
        target = nil
        writeChar = nil
        connectedName = nil
        gattSummary = []
        state = central.state == .poweredOn ? .idle : .bluetoothOff
        onDisconnect?()
    }

    /// Returns false when there is no usable link.
    func send(_ bytes: [UInt8]) -> Bool {
        guard let p = target, let c = writeChar, p.state == .connected else { return false }
        let chunk = max(20, p.maximumWriteValueLength(for: writeType))
        var offset = 0
        while offset < bytes.count {
            let end = min(offset + chunk, bytes.count)
            p.writeValue(Data(bytes[offset..<end]), for: c, type: writeType)
            offset = end
        }
        return true
    }

    // MARK: Helpers

    private func addPhoneConnectedPeripherals() {
        let services = [OPOUUID.service, CBUUID(string: "180F"), CBUUID(string: "180A")]
        for p in central.retrieveConnectedPeripherals(withServices: services) {
            known[p.identifier] = p
            upsert(p, rssi: 0, advertisement: [:], connectedToPhone: true)
        }
    }

    private func autoReconnect() {
        guard target == nil, !userDisconnected,
              let saved = UserDefaults.standard.string(forKey: Self.lastDeviceKey),
              let id = UUID(uuidString: saved),
              let p = central.retrievePeripherals(withIdentifiers: [id]).first else { return }
        known[id] = p
        connect(id)
    }

    private func upsert(_ p: CBPeripheral, rssi: Int, advertisement: [String: Any], connectedToPhone: Bool) {
        let advName = advertisement[CBAdvertisementDataLocalNameKey] as? String
        let name = p.name ?? advName ?? "Unnamed device"
        var uuids = advertisement[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        uuids += advertisement[CBAdvertisementDataOverflowServiceUUIDsKey] as? [CBUUID] ?? []
        var manufacturer: UInt16?
        if let data = advertisement[CBAdvertisementDataManufacturerDataKey] as? Data, data.count >= 2 {
            let b = [UInt8](data)
            manufacturer = UInt16(b[0]) | (UInt16(b[1]) << 8)
        }
        let opo = uuids.contains(OPOUUID.service)
        if let i = devices.firstIndex(where: { $0.id == p.identifier }) {
            devices[i].name = name
            if rssi != 0 { devices[i].rssi = rssi }
            devices[i].advertisesOPO = devices[i].advertisesOPO || opo
            devices[i].manufacturerID = manufacturer ?? devices[i].manufacturerID
            devices[i].connectedToPhone = devices[i].connectedToPhone || connectedToPhone
        } else {
            devices.append(DiscoveredDevice(id: p.identifier, name: name, rssi: rssi, advertisesOPO: opo,
                                            manufacturerID: manufacturer, connectedToPhone: connectedToPhone))
        }
        devices.sort { a, b in
            if a.likelyBuds != b.likelyBuds { return a.likelyBuds }
            if a.connectedToPhone != b.connectedToPhone { return a.connectedToPhone }
            return a.rssi > b.rssi
        }
    }

    /// Sets up the control service as soon as its characteristics are known; other services are
    /// only read afterwards for the GATT table (one of them needs bonding and refuses notify).
    private func configureControl(_ p: CBPeripheral, service: CBService) {
        let chars = service.characteristics ?? []
        let writer = chars.first { $0.uuid == OPOUUID.write }
            ?? chars.first { $0.properties.contains(.writeWithoutResponse) || $0.properties.contains(.write) }
        guard let w = writer else {
            state = .failed("The control service has no writable characteristic.")
            return
        }
        writeChar = w
        writeType = w.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        var subscribed = 0
        for c in chars where c.properties.contains(.notify) || c.properties.contains(.indicate) {
            p.setNotifyValue(true, for: c)
            subscribed += 1
        }
        log("Control service ready to configure: writing to \(w.uuid.uuidString.prefix(8)) \(writeType == .withoutResponse ? "without" : "with") response, \(subscribed) notify")
        // Ready normally fires when the buds confirm the notify subscription; this is the fallback.
        let work = DispatchWorkItem { [weak self] in self?.markReady(reason: "no notify confirmation") }
        readyWork?.cancel()
        readyWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 6.0, execute: work)
    }

    private func updateSummary(_ p: CBPeripheral) {
        var summary: [String] = []
        for service in p.services ?? [] {
            summary.append("Service \(service.uuid.uuidString)")
            for c in service.characteristics ?? [] {
                summary.append("   \(c.uuid.uuidString)  [\(Self.describe(c.properties))]")
            }
        }
        gattSummary = summary
    }

    private func markReady(reason: String) {
        guard writeChar != nil, case .discovering(let name) = state else { return }
        readyWork?.cancel()
        readyWork = nil
        state = .ready(name)
        log("Link ready (\(reason))")
        onReady?()
    }

    private func channelName(_ uuid: CBUUID) -> String {
        switch uuid {
        case OPOUUID.notify: return "079A"
        case OPOUUID.fe2c: return "FE2C"
        default: return String(uuid.uuidString.prefix(8))
        }
    }

    private func log(_ text: String) {
        onLog?(text)
    }

    private static func describe(_ p: CBCharacteristicProperties) -> String {
        var parts: [String] = []
        if p.contains(.read) { parts.append("read") }
        if p.contains(.write) { parts.append("write") }
        if p.contains(.writeWithoutResponse) { parts.append("write-no-rsp") }
        if p.contains(.notify) { parts.append("notify") }
        if p.contains(.indicate) { parts.append("indicate") }
        return parts.joined(separator: " ")
    }
}

extension BLETransport: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            if target == nil { state = .idle }
            autoReconnect()
            if wantsScan { startScan() }
        case .poweredOff:
            state = .bluetoothOff
            writeChar = nil
            onDisconnect?()
        case .unauthorized:
            state = .unauthorized
        case .unsupported:
            state = .unsupported
        default:
            break
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        known[peripheral.identifier] = peripheral
        let rssi = RSSI.intValue == 127 ? 0 : RSSI.intValue
        upsert(peripheral, rssi: rssi, advertisement: advertisementData, connectedToPhone: false)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral.identifier == target?.identifier else { return }
        let name = peripheral.name ?? "earbuds"
        connectedName = peripheral.name
        state = .discovering(name)
        log("Connected, discovering services")
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard peripheral.identifier == target?.identifier else { return }
        state = .failed(error?.localizedDescription ?? "Could not connect")
        log("Connect failed: \(error?.localizedDescription ?? "unknown")")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard peripheral.identifier == target?.identifier else { return }
        writeChar = nil
        readyWork?.cancel()
        onDisconnect?()
        let reason = error?.localizedDescription ?? "no error"
        log("Disconnected (\(reason))")
        if userDisconnected {
            state = .idle
            return
        }
        // Pending connects never time out on iOS, so this reconnects whenever the buds come back.
        let name = peripheral.name ?? "earbuds"
        state = .connecting(name)
        central.connect(peripheral, options: nil)
    }
}

extension BLETransport: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let error {
            state = .failed("Service discovery failed: \(error.localizedDescription)")
            return
        }
        let services = peripheral.services ?? []
        if services.isEmpty {
            state = .failed("The device has no Bluetooth LE services.")
            return
        }
        controlConfigured = false
        if let control = services.first(where: { $0.uuid == OPOUUID.service }) {
            log("Found control service, reading it first")
            peripheral.discoverCharacteristics(nil, for: control)
        } else {
            servicesLeft = services.count
            for s in services { peripheral.discoverCharacteristics(nil, for: s) }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        if let error { log("Characteristics for \(service.uuid.uuidString) failed: \(error.localizedDescription)") }
        if service.uuid == OPOUUID.service && !controlConfigured {
            controlConfigured = true
            configureControl(peripheral, service: service)
            let others = (peripheral.services ?? []).filter { $0.uuid != OPOUUID.service }
            servicesLeft = others.count
            for s in others { peripheral.discoverCharacteristics(nil, for: s) }
            updateSummary(peripheral)
            return
        }
        for c in service.characteristics ?? [] where c.uuid == OPOUUID.fe2c && c.properties.contains(.notify) {
            peripheral.setNotifyValue(true, for: c)
        }
        servicesLeft -= 1
        updateSummary(peripheral)
        if servicesLeft <= 0 {
            log("GATT: \(peripheral.services?.count ?? 0) services")
            if !controlConfigured {
                state = .failed("These earbuds don't expose the OnePlus/OPPO control service over Bluetooth LE.")
                log("No 0000079A control service found")
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        if let error {
            log("Notify on \(channelName(characteristic.uuid)) failed: \(error.localizedDescription)")
            return
        }
        log("Notifications on for \(channelName(characteristic.uuid))")
        if characteristic.service?.uuid == OPOUUID.service {
            markReady(reason: "notify enabled")
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil, let data = characteristic.value, !data.isEmpty else { return }
        onBytes?([UInt8](data), channelName(characteristic.uuid))
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        if let error { log("Write failed: \(error.localizedDescription)") }
    }
}
