// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Vadym (VadosKebaba)
// Protocol logic adapted in part from Gadgetbridge (AGPL-3.0-or-later) and
// BudsLink (GPL-3.0); see NOTICE.md for what came from where.

import Foundation

public enum LogKind: Sendable {
    case tx, rx, info, error
}

public struct EngineSettings: Equatable, Sendable {
    /// Send `0x8500 00 <token>` after the handshake, as the OPOv1 BLE capture does.
    public var legacyRegister = true
    public var registerToken: [UInt8] = [0xB5, 0x50, 0xA0, 0x69]
    /// Answer 0x0204 events with `0x8204 00 <code>` (the vendor app appears to do this).
    public var ackEvents = true
    public var responseTimeout: Double = 1.5
    public init() {}
}

/// Everything the UI shows, as reported by the buds.
public struct BudsState: Equatable, Sendable {
    public var battery = BatteryState()
    public var anc: ANCReport?
    public var ancCycleMask: UInt32?
    public var ancDynamic: ANCReport?
    public var features: [UInt8: Bool] = [:]
    public var eqPreset: UInt8?
    public var customEQs: [CustomEQ] = []
    public var customEQListLoaded = false
    public var gestures: [GestureSlot] = []
    public var firmwareRaw: String?
    public var firmwareVersion: String?
    public var productID: String?
    public var wear: [UInt8: UInt8] = [:]
    public var fitResult: FitResult?
    public var handshakeOK = false
    public var framesReceived = 0
    public var unanswered = 0
    public init() {}
}

/// Protocol engine: one request in flight at a time, response matching, timeouts,
/// retries, event acks. Transport and timers are injected so this runs in unit tests.
public final class BudsEngine {
    public typealias Cancel = () -> Void

    public private(set) var state = BudsState() {
        didSet { if state != oldValue { onStateChange?(state) } }
    }
    public var settings: EngineSettings
    public var onStateChange: ((BudsState) -> Void)?
    public var onLog: ((LogKind, String) -> Void)?
    public var onNotice: ((String) -> Void)?

    public var isLinkUp: Bool { linkUp }
    public var pendingCount: Int { queue.count + (inFlight == nil ? 0 : 1) }

    private let transmit: ([UInt8]) -> Bool
    private let schedule: (Double, @escaping () -> Void) -> Cancel

    private struct Request {
        var command: UInt16
        var payload: [UInt8]
        var label: String
        var expectsResponse: Bool
        var retries: Int
        var delay: Double
        var seq: UInt8 = 0
    }

    private var queue: [Request] = []
    private var inFlight: Request?
    private var holding = false
    private var cancelTimer: Cancel?
    private var seq: UInt8 = 0
    private var linkUp = false
    /// The buds sent their own 0x0500 register request and we answered it.
    private var deviceRegistered = false
    private var parsers: [String: OPOFrameParser] = [:]
    private var lastFeed: [String: Date] = [:]
    private var recent: [(key: String, channel: String, at: Date)] = []

    public init(settings: EngineSettings = EngineSettings(),
                transmit: @escaping ([UInt8]) -> Bool,
                schedule: @escaping (Double, @escaping () -> Void) -> Cancel) {
        self.settings = settings
        self.transmit = transmit
        self.schedule = schedule
    }

    // MARK: Link lifecycle

    public func linkReady() {
        resetQueue()
        linkUp = true
        parsers.removeAll()
        lastFeed.removeAll()
        recent.removeAll()
        deviceRegistered = false
        state = BudsState()
        log(.info, "Link ready, starting handshake")
        enqueue(OPOCmd.handshake, [], "Handshake")
        if settings.legacyRegister {
            enqueue(OPOCmd.response(OPOCmd.deviceRegister), [0x00] + settings.registerToken,
                    "Register (legacy)", expectsResponse: false, retries: 0, delay: 1.0)
        }
        enqueue(OPOCmd.registerNotifications, OPOBuild.registerNotifications(OPOEventCode.defaults),
                "Subscribe to events", delay: settings.legacyRegister ? 0.5 : 0)
        refreshAll()
    }

    public func linkLost() {
        guard linkUp else { return }
        linkUp = false
        resetQueue()
        log(.info, "Link lost")
    }

    public func refreshAll() {
        enqueueUnique(OPOCmd.productID, [], "Model ID")
        enqueueUnique(OPOCmd.version, [], "Firmware")
        enqueueUnique(OPOCmd.battery, [], "Battery")
        enqueueUnique(OPOCmd.anc, OPOBuild.ancModeQuery, "Noise mode")
        enqueueUnique(OPOCmd.anc, OPOBuild.ancCycleQuery, "Squeeze cycle", retries: 0)
        enqueueUnique(OPOCmd.featureSwitch, OPOBuild.featureQuery(FeatureID.all), "Features")
        enqueueUnique(OPOCmd.eq, [], "EQ preset")
        enqueueUnique(OPOCmd.allEQInfo, [], "Custom EQs", retries: 0)
        enqueueUnique(OPOCmd.keyFunction, OPOBuild.gestureQuery, "Gestures", retries: 0)
        enqueueUnique(OPOCmd.earbudsStatus, [], "Wear status", retries: 0)
    }

    public func refreshBattery() {
        enqueueUnique(OPOCmd.battery, [], "Battery")
    }

    // MARK: Actions

    public func setANC(_ mode: ANCMode) {
        let shown = mode.reportValues.first.map { Hex.littleEndianBytes($0) } ?? mode.setBytes
        state.anc = ANCReport(kind: 1, valueBytes: shown)
        enqueue(OPOCmd.setANC, OPOBuild.ancSet(mode.setBytes), "Set noise: \(mode.title)", retries: 0)
        enqueue(OPOCmd.anc, OPOBuild.ancModeQuery, "Noise mode", retries: 0, delay: 0.3)
    }

    public func setANCCycle(mask: UInt32) {
        state.ancCycleMask = mask
        enqueue(OPOCmd.setANC, OPOBuild.ancCycleSet(mask: mask), "Set squeeze cycle", retries: 0)
        enqueue(OPOCmd.anc, OPOBuild.ancCycleQuery, "Squeeze cycle", retries: 0, delay: 0.3)
    }

    public func setFeature(_ id: UInt8, on: Bool) {
        state.features[id] = on
        enqueue(OPOCmd.setFeatureSwitch, OPOBuild.featureSet(id, on: on), "Set \(FeatureID.name(id))", retries: 0)
        if id == FeatureID.spatialAudio {
            enqueue(OPOCmd.setSpatialAudio, [on ? 0x01 : 0x00], "Spatial audio type", retries: 0)
        }
        enqueue(OPOCmd.featureSwitch, OPOBuild.featureQuery([id]), "Check \(FeatureID.name(id))", retries: 0, delay: 0.3)
    }

    public func selectEQPreset(_ id: UInt8) {
        if let custom = state.customEQs.first(where: { $0.id == id }) {
            writeCustomEQ(custom, action: .modify)
            return
        }
        state.eqPreset = id
        enqueue(OPOCmd.setEQ, [id], "Set EQ preset \(id)", retries: 0)
        enqueue(OPOCmd.eq, [], "EQ preset", retries: 0, delay: 0.3)
    }

    /// Add / modify (which also selects it) / delete a custom EQ.
    public func writeCustomEQ(_ eq: CustomEQ, action: CustomEQAction) {
        var list = state.customEQs
        switch action {
        case .add, .modify:
            for i in list.indices { list[i].selected = false }
            var entry = eq
            entry.selected = true
            if let i = list.firstIndex(where: { $0.id == eq.id }) { list[i] = entry } else { list.append(entry) }
            state.eqPreset = eq.id
        case .delete:
            list.removeAll { $0.id == eq.id }
        }
        state.customEQs = list
        let verb: String
        switch action {
        case .add: verb = "Add"
        case .modify: verb = "Apply"
        case .delete: verb = "Delete"
        }
        enqueue(OPOCmd.setEQInfo, OPOBuild.customEQ(action, eq), "\(verb) custom EQ \"\(eq.name)\"", retries: 0)
        enqueue(OPOCmd.allEQInfo, [], "Custom EQs", retries: 0, delay: 0.3)
        enqueue(OPOCmd.eq, [], "EQ preset", retries: 0)
    }

    public func setGesture(_ slot: GestureSlot, action: UInt8) {
        var updated = slot
        updated.action = action
        if let i = state.gestures.firstIndex(where: { $0.id == slot.id }) { state.gestures[i] = updated }
        enqueue(OPOCmd.setKeyFunction, OPOBuild.gestureSet(updated), "Set gesture", retries: 0)
        enqueue(OPOCmd.keyFunction, OPOBuild.gestureQuery, "Gestures", retries: 0, delay: 0.3)
    }

    public func findBuds(_ ring: Bool) {
        enqueue(OPOCmd.findBuds, [ring ? 0x01 : 0x00], ring ? "Ring buds" : "Stop ringing", retries: 0)
    }

    public func startFitTest() {
        state.fitResult = nil
        enqueue(OPOCmd.fitTest, [0x01], "Start fit test", retries: 0)
    }

    public func stopFitTest() {
        enqueue(OPOCmd.fitTest, [0x00], "Stop fit test", retries: 0)
    }

    /// Lab: framed command with the engine's sequence number.
    public func sendManual(command: UInt16, payload: [UInt8]) {
        enqueue(command, payload, "Manual \(Hex.word(command))", retries: 0)
    }

    /// Lab: exact bytes, no framing.
    public func sendRawBytes(_ bytes: [UInt8]) {
        log(.tx, "Raw — \(Hex.string(bytes))")
        if !transmit(bytes) { log(.error, "Write failed (not connected)") }
    }

    /// Lab: ask every 0x01xx "get" code with an empty payload and log what answers.
    public func probeQueries(_ range: ClosedRange<UInt16> = 0x0101...0x0130) {
        for code in range {
            enqueue(code, [], "Probe \(Hex.word(code))", retries: 0)
        }
    }

    // MARK: Receiving

    public func receive(_ bytes: [UInt8], channel: String, at now: Date = Date()) {
        var parser = parsers[channel] ?? OPOFrameParser()
        if let last = lastFeed[channel], now.timeIntervalSince(last) > 0.8, !parser.buffer.isEmpty {
            log(.info, "Dropped \(parser.buffer.count) stale bytes on \(channel)")
            parser.reset()
        }
        lastFeed[channel] = now
        let frames = parser.feed(bytes)
        parsers[channel] = parser
        if frames.isEmpty && parser.buffer.isEmpty {
            log(.rx, "[\(channel)] not a frame — \(Hex.string(bytes))")
        }
        for frame in frames {
            if isDuplicate(frame, channel: channel, now: now) { continue }
            handle(frame)
        }
    }

    private func isDuplicate(_ f: OPOFrame, channel: String, now: Date) -> Bool {
        recent.removeAll { now.timeIntervalSince($0.at) > 0.5 }
        let key = "\(f.command)-\(f.seq)-\(Hex.string(f.payload, separator: ""))"
        if recent.contains(where: { $0.key == key && $0.channel != channel }) { return true }
        recent.append((key: key, channel: channel, at: now))
        return false
    }

    private func handle(_ f: OPOFrame) {
        log(.rx, "\(OPOCmd.name(f.command)) #\(f.seq) — \(f.payload.isEmpty ? "(empty)" : Hex.string(f.payload))")
        state.framesReceived += 1
        apply(f)
        if f.isResponse, let req = inFlight, OPOCmd.response(req.command) == f.command {
            cancelTimer?()
            cancelTimer = nil
            inFlight = nil
            pump()
        }
    }

    private func apply(_ f: OPOFrame) {
        let p = f.payload
        switch f.command {
        case OPOCmd.response(OPOCmd.handshake):
            state.handshakeOK = true
        case OPOCmd.response(OPOCmd.productID):
            if let id = OPOParse.productID(p) { state.productID = id }
        case OPOCmd.response(OPOCmd.version):
            if let fw = OPOParse.firmware(p) {
                state.firmwareRaw = fw.raw
                state.firmwareVersion = fw.version
            }
        case OPOCmd.response(OPOCmd.battery):
            if let b = OPOParse.batteryResponse(p) { state.battery = state.battery.merged(with: b) }
        case OPOCmd.response(OPOCmd.anc):
            if let r = OPOParse.ancResponse(p) { applyANC(r) }
        case OPOCmd.response(OPOCmd.featureSwitch):
            state.features.merge(OPOParse.featureResponse(p)) { $1 }
        case OPOCmd.featureEvent:
            state.features.merge(OPOParse.featureEvent(p)) { $1 }
        case OPOCmd.response(OPOCmd.eq):
            if let id = OPOParse.eqResponse(p) { state.eqPreset = id }
        case OPOCmd.eqNotify:
            if let id = OPOParse.eqNotify(p) { state.eqPreset = id }
        case OPOCmd.response(OPOCmd.allEQInfo):
            if let list = OPOParse.customEQResponse(p) {
                state.customEQs = list
                state.customEQListLoaded = true
                if let selected = list.first(where: { $0.selected }) { state.eqPreset = selected.id }
            }
        case OPOCmd.customEQNotify:
            state.customEQs = OPOParse.customEQEntries(p)
        case OPOCmd.response(OPOCmd.keyFunction):
            if let g = OPOParse.gestures(p) { state.gestures = g }
        case OPOCmd.gestureChanged:
            enqueueUnique(OPOCmd.keyFunction, OPOBuild.gestureQuery, "Gestures", retries: 0)
        case OPOCmd.response(OPOCmd.earbudsStatus):
            if let w = OPOParse.wearResponse(p) { state.wear = w }
        case OPOCmd.notificationEvent:
            handleEvent(f)
        case OPOCmd.deviceRegister:
            deviceRegistered = true
            send(OPOFrame(command: OPOCmd.response(OPOCmd.deviceRegister), seq: f.seq,
                          payload: [0x00] + settings.registerToken), label: "Register reply")
        case OPOCmd.response(OPOCmd.setANC),
             OPOCmd.response(OPOCmd.setFeatureSwitch),
             OPOCmd.response(OPOCmd.setEQ),
             OPOCmd.response(OPOCmd.setKeyFunction),
             OPOCmd.response(OPOCmd.setEQInfo),
             OPOCmd.response(OPOCmd.setSpatialAudio),
             OPOCmd.response(OPOCmd.findBuds),
             OPOCmd.response(OPOCmd.fitTest),
             OPOCmd.response(OPOCmd.registerNotifications):
            if let status = p.first, status != 0 {
                notice("The buds rejected “\(OPOCmd.name(f.command & ~OPOCmd.responseBit))” (status \(String(format: "0x%02X", status)))")
            }
        default:
            break
        }
    }

    private func applyANC(_ r: ANCReport) {
        switch r.kind {
        case 0x01: state.anc = r
        case 0x02: state.ancCycleMask = r.value
        case 0x04: state.ancDynamic = r
        default: log(.info, "Unknown noise report kind \(r.kind)")
        }
    }

    private func handleEvent(_ f: OPOFrame) {
        guard let code = f.payload.first else { return }
        if settings.ackEvents {
            send(OPOFrame(command: OPOCmd.response(OPOCmd.notificationEvent), seq: f.seq, payload: [0x00, code]),
                 label: "Ack event")
        }
        guard let event = OPOParse.event(f.payload) else { return }
        switch event {
        case .battery(let b): state.battery = state.battery.merged(with: b)
        case .wearStatus(let w):
            let before = state.wear
            state.wear.merge(w) { $1 }
            // The case level is only known while a bud sits in the open case, and the buds don't
            // always push it, so ask once the dock/undock has settled.
            if state.wear != before {
                enqueueUnique(OPOCmd.battery, [], "Battery (bud moved)", retries: 0, delay: 1.0)
            }
        case .anc(let r): applyANC(r)
        case .fitTest(let r): state.fitResult = r
        case .gameMode(let on): state.features[FeatureID.gameMode] = on
        case .spatial(let on): state.features[FeatureID.spatialAudio] = on
        case .highRes(let on): state.features[FeatureID.highRes] = on
        case .multiConnectChanged, .button, .other: break
        }
    }

    // MARK: Queue

    private func enqueue(_ command: UInt16, _ payload: [UInt8], _ label: String,
                         expectsResponse: Bool = true, retries: Int = 1, delay: Double = 0) {
        guard linkUp else {
            log(.error, "Not connected — skipped \(label)")
            return
        }
        queue.append(Request(command: command, payload: payload, label: label,
                             expectsResponse: expectsResponse, retries: retries, delay: delay))
        pump()
    }

    private func enqueueUnique(_ command: UInt16, _ payload: [UInt8], _ label: String,
                               retries: Int = 1, delay: Double = 0) {
        if queue.contains(where: { $0.command == command && $0.payload == payload }) { return }
        enqueue(command, payload, label, retries: retries, delay: delay)
    }

    private func pump() {
        guard linkUp, inFlight == nil, !holding, !queue.isEmpty else { return }
        var req = queue.removeFirst()
        if req.command == OPOCmd.response(OPOCmd.deviceRegister) && !req.expectsResponse && deviceRegistered {
            log(.info, "Skipping legacy register: the buds already asked and got a reply")
            pump()
            return
        }
        if req.delay > 0 {
            let wait = req.delay
            req.delay = 0
            let pending = req
            holding = true
            cancelTimer = schedule(wait) { [weak self] in
                guard let self else { return }
                self.holding = false
                self.cancelTimer = nil
                self.queue.insert(pending, at: 0)
                self.pump()
            }
            return
        }
        seq = seq >= 0xFE ? 1 : seq + 1
        req.seq = seq
        send(OPOFrame(command: req.command, seq: req.seq, payload: req.payload), label: req.label)
        if req.expectsResponse {
            inFlight = req
            let sent = req.seq
            cancelTimer = schedule(settings.responseTimeout) { [weak self] in
                self?.timedOut(seq: sent)
            }
        } else {
            pump()
        }
    }

    private func timedOut(seq sent: UInt8) {
        guard var req = inFlight, req.seq == sent else { return }
        inFlight = nil
        cancelTimer = nil
        if req.retries > 0 {
            req.retries -= 1
            log(.info, "No reply to \(req.label), retrying")
            queue.insert(req, at: 0)
        } else {
            log(.error, "No reply to \(req.label)")
            state.unanswered += 1
        }
        pump()
    }

    private func resetQueue() {
        cancelTimer?()
        cancelTimer = nil
        holding = false
        inFlight = nil
        queue.removeAll()
    }

    private func send(_ frame: OPOFrame, label: String) {
        let bytes = frame.encoded()
        log(.tx, "\(label) — \(Hex.string(bytes))")
        if !transmit(bytes) { log(.error, "Write failed (not connected)") }
    }

    private func log(_ kind: LogKind, _ text: String) {
        onLog?(kind, text)
    }

    private func notice(_ text: String) {
        log(.error, text)
        onNotice?(text)
    }
}
