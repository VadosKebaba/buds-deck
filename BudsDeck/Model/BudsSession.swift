import Foundation
import OPOKit

struct LogLine: Identifiable {
    let id: Int
    let time: Date
    let kind: LogKind
    let text: String
}

/// Kept separate so a busy log doesn't redraw every screen.
final class LogStore: ObservableObject {
    @Published private(set) var lines: [LogLine] = []
    private var counter = 0
    private static let limit = 2000
    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    func append(_ kind: LogKind, _ text: String) {
        counter += 1
        lines.append(LogLine(id: counter, time: Date(), kind: kind, text: text))
        if lines.count > Self.limit { lines.removeFirst(lines.count - Self.limit) }
    }

    func clear() { lines.removeAll() }

    static func tag(_ kind: LogKind) -> String {
        switch kind {
        case .tx: return "→"
        case .rx: return "←"
        case .info: return "·"
        case .error: return "!"
        }
    }

    func timestamp(_ line: LogLine) -> String { Self.clock.string(from: line.time) }

    var text: String {
        lines.map { "\(Self.clock.string(from: $0.time)) \(Self.tag($0.kind)) \($0.text)" }
            .joined(separator: "\n")
    }
}

/// UI-facing wrapper around the protocol engine.
final class BudsSession: ObservableObject {
    @Published private(set) var state = BudsState()
    @Published var notice: String?
    @Published var profileID: String = ANCProfile.classic.id {
        didSet { if !restoringProfile { saveProfileChoice() } }
    }
    @Published var settings = EngineSettings() {
        didSet {
            engine.settings = settings
            saveSettings()
        }
    }

    let transport: BLETransport
    let logs: LogStore
    private var engine: BudsEngine!
    private var restoringProfile = false
    private var batteryTimer: Timer?

    init(transport: BLETransport, logs: LogStore) {
        self.transport = transport
        self.logs = logs

        let d = UserDefaults.standard
        var s = EngineSettings()
        if d.object(forKey: "legacyRegister") != nil { s.legacyRegister = d.bool(forKey: "legacyRegister") }
        if d.object(forKey: "ackEvents") != nil { s.ackEvents = d.bool(forKey: "ackEvents") }
        if let t = d.string(forKey: "registerToken"), let bytes = Hex.parse(t), bytes.count == 4 { s.registerToken = bytes }
        let savedProfile = d.string(forKey: "ancProfile.default") ?? ANCProfile.classic.id

        engine = BudsEngine(settings: s, transmit: { [weak transport] bytes in
            transport?.send(bytes) ?? false
        }, schedule: { delay, work in
            let item = DispatchWorkItem(block: work)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
            return { item.cancel() }
        })

        restoringProfile = true
        profileID = savedProfile
        settings = s
        restoringProfile = false

        engine.onStateChange = { [weak self] s in self?.engineStateChanged(s) }
        engine.onLog = { [weak logs] kind, text in logs?.append(kind, text) }
        engine.onNotice = { [weak self] text in self?.notice = text }

        transport.onReady = { [weak self] in
            self?.engine.linkReady()
            self?.startBatteryPolling()
        }
        transport.onDisconnect = { [weak self] in
            self?.engine.linkLost()
            self?.batteryTimer?.invalidate()
        }
        transport.onBytes = { [weak self] bytes, channel in self?.engine.receive(bytes, channel: channel) }
        transport.onLog = { [weak logs] text in logs?.append(.info, text) }
    }

    // MARK: Derived

    var profile: ANCProfile { ANCProfile.byID(profileID) }
    var knownModel: KnownModel? { KnownModel.lookup(state.productID) }
    var modelName: String { knownModel?.name ?? transport.connectedName ?? "Earbuds" }
    var presets: [EQPresetInfo] { knownModel?.presets ?? KnownModel.genericPresets }

    var currentANCMode: ANCMode? {
        guard let anc = state.anc else { return nil }
        return profile.mode(matching: anc.value)
    }

    var ancRawText: String? {
        guard let anc = state.anc else { return nil }
        return "0x" + Hex.string(anc.valueBytes, separator: "")
    }

    // MARK: Actions

    func refresh() { engine.refreshAll() }

    func selectGroup(_ group: ANCGroup) {
        let modes = profile.modes(in: group)
        guard let first = modes.first else { return }
        if group == .noiseCancelling,
           let saved = UserDefaults.standard.string(forKey: "lastNC.\(profileID)"),
           let mode = modes.first(where: { $0.id == saved }) {
            setANC(mode)
        } else {
            setANC(first)
        }
    }

    func setANC(_ mode: ANCMode) {
        if mode.group == .noiseCancelling {
            UserDefaults.standard.set(mode.id, forKey: "lastNC.\(profileID)")
        }
        engine.setANC(mode)
    }

    func setCycle(mask: UInt32) { engine.setANCCycle(mask: mask) }
    func setFeature(_ id: UInt8, on: Bool) { engine.setFeature(id, on: on) }
    func selectEQPreset(_ id: UInt8) { engine.selectEQPreset(id) }
    func writeCustomEQ(_ eq: CustomEQ, action: CustomEQAction) { engine.writeCustomEQ(eq, action: action) }
    func setGesture(_ slot: GestureSlot, action: UInt8) { engine.setGesture(slot, action: action) }
    func findBuds(_ ring: Bool) { engine.findBuds(ring) }
    func startFitTest() { engine.startFitTest() }
    func stopFitTest() { engine.stopFitTest() }
    func sendManual(command: UInt16, payload: [UInt8]) { engine.sendManual(command: command, payload: payload) }
    func sendRaw(_ bytes: [UInt8]) { engine.sendRawBytes(bytes) }
    func probe() { engine.probeQueries() }
    func rerunHandshake() {
        guard transport.isReady else { return }
        engine.linkReady()
    }

    func newCustomEQTemplate() -> CustomEQ {
        let freqs = state.customEQs.first?.bands.map(\.frequency) ?? CustomEQ.defaultFrequencies
        let limits = state.customEQs.first.map { ($0.minGain, $0.maxGain) } ?? (-6, 6)
        let id = OPOBuild.nextCustomEQID(existing: state.customEQs, builtInPresetCount: presets.count)
        return CustomEQ(id: id, name: "My EQ", minGain: limits.0, maxGain: limits.1,
                        bands: freqs.map { EQBand(frequency: $0, gain: 0) })
    }

    // MARK: Private

    private func engineStateChanged(_ new: BudsState) {
        let productChanged = new.productID != nil && new.productID != state.productID
        state = new
        if productChanged, let pid = new.productID { loadProfileChoice(for: pid) }
    }

    private func loadProfileChoice(for pid: String) {
        let d = UserDefaults.standard
        if let saved = d.string(forKey: "ancProfile.\(pid)") {
            restoringProfile = true
            profileID = saved
            restoringProfile = false
        } else if let model = KnownModel.lookup(pid) {
            profileID = model.profileID
        }
    }

    private func saveProfileChoice() {
        let key = state.productID.map { "ancProfile.\($0)" } ?? "ancProfile.default"
        UserDefaults.standard.set(profileID, forKey: key)
    }

    private func saveSettings() {
        let d = UserDefaults.standard
        d.set(settings.legacyRegister, forKey: "legacyRegister")
        d.set(settings.ackEvents, forKey: "ackEvents")
        d.set(Hex.string(settings.registerToken), forKey: "registerToken")
    }

    private func startBatteryPolling() {
        batteryTimer?.invalidate()
        batteryTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            self?.engine.refreshBattery()
        }
    }
}
