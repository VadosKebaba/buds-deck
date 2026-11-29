// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Vadym (VadosKebaba)
// Protocol logic adapted in part from Gadgetbridge (AGPL-3.0-or-later) and
// BudsLink (GPL-3.0); see NOTICE.md for what came from where.

import Foundation

// MARK: - Models

public struct BatteryLevel: Equatable, Sendable {
    public var percent: Int
    public var charging: Bool
    public init(percent: Int, charging: Bool) {
        self.percent = percent
        self.charging = charging
    }
}

public struct BatteryState: Equatable, Sendable {
    public var left: BatteryLevel?
    public var right: BatteryLevel?
    public var caseLevel: BatteryLevel?

    public init(left: BatteryLevel? = nil, right: BatteryLevel? = nil, caseLevel: BatteryLevel? = nil) {
        self.left = left
        self.right = right
        self.caseLevel = caseLevel
    }

    /// Events often carry only the components that changed.
    public func merged(with other: BatteryState) -> BatteryState {
        BatteryState(left: other.left ?? left, right: other.right ?? right, caseLevel: other.caseLevel ?? caseLevel)
    }

    public var isEmpty: Bool { left == nil && right == nil && caseLevel == nil }
}

/// One noise-control report. `kind` 1 = current mode, 2 = squeeze/touch cycle mask, 4 = adaptive level.
public struct ANCReport: Equatable, Sendable {
    public var kind: UInt8
    public var valueBytes: [UInt8]
    public init(kind: UInt8, valueBytes: [UInt8]) {
        self.kind = kind
        self.valueBytes = valueBytes
    }
    public var value: UInt32 { Hex.littleEndian(valueBytes) }
}

public struct EQBand: Equatable, Hashable, Sendable {
    public var frequency: Int
    public var gain: Int
    public init(frequency: Int, gain: Int) {
        self.frequency = frequency
        self.gain = gain
    }
}

public struct CustomEQ: Equatable, Identifiable, Sendable {
    public var id: UInt8
    public var name: String
    public var minGain: Int
    public var maxGain: Int
    public var selected: Bool
    public var bands: [EQBand]

    public init(id: UInt8, name: String, minGain: Int = -6, maxGain: Int = 6, selected: Bool = false, bands: [EQBand]) {
        self.id = id
        self.name = name
        self.minGain = minGain
        self.maxGain = maxGain
        self.selected = selected
        self.bands = bands
    }

    public static let defaultFrequencies = [62, 250, 1000, 4000, 8000, 16000]
}

public enum CustomEQAction: UInt8, Sendable {
    case add = 0x01
    case modify = 0x02
    case delete = 0x03
}

public struct GestureSlot: Equatable, Hashable, Identifiable, Sendable {
    public var device: UInt8   // 1 left, 2 right, 4 both
    public var button: UInt8   // 1 normal, 6 during calls
    public var gesture: UInt8  // 1 single, 2 double, 3 triple, 4 hold, 5 swipe, 6 long hold
    public var action: UInt8
    public init(device: UInt8, button: UInt8, gesture: UInt8, action: UInt8) {
        self.device = device
        self.button = button
        self.gesture = gesture
        self.action = action
    }
    public var id: String { "\(device)-\(button)-\(gesture)" }
}

public struct FitResult: Equatable, Sendable {
    public var leftGood: Bool
    public var rightGood: Bool
    public var raw: [UInt8]
}

public enum OPOEvent: Equatable, Sendable {
    case battery(BatteryState)
    case wearStatus([UInt8: UInt8])
    case anc(ANCReport)
    case fitTest(FitResult)
    case gameMode(Bool)
    case spatial(Bool)
    case highRes(Bool)
    case multiConnectChanged
    case button([UInt8])
    case other(UInt8, [UInt8])
}

// MARK: - Parsing

public enum OPOParse {
    /// `[count, (component, value)*]`; component 1 = left, 2 = right, 3 = case. Bit 7 = charging.
    public static func batteryEntries<C: Collection>(_ input: C) -> BatteryState where C.Element == UInt8 {
        let bytes = Array(input)
        var state = BatteryState()
        guard let count = bytes.first else { return state }
        var i = 1
        var seen = 0
        while i + 1 < bytes.count && seen < Int(count) {
            let component = bytes[i]
            let raw = bytes[i + 1]
            i += 2
            seen += 1
            if raw == 0xFF { continue }
            let level = BatteryLevel(percent: Int(raw & 0x7F), charging: raw & 0x80 != 0)
            switch component {
            case 1: state.left = level
            case 2: state.right = level
            case 3: if level.percent > 0 || level.charging { state.caseLevel = level }
            default: break
            }
        }
        return state
    }

    /// 0x8106: `[status, count, pairs...]`
    public static func batteryResponse(_ p: [UInt8]) -> BatteryState? {
        guard p.count >= 2, p[0] == 0 else { return nil }
        return batteryEntries(p[1...])
    }

    /// 0x810C: `[status, kind, 0x01, value...]` or the short form `[status, kind, value]`.
    public static func ancResponse(_ p: [UInt8]) -> ANCReport? {
        guard p.count >= 3, p[0] == 0 else { return nil }
        let value = p.count >= 4 ? Array(p[3...]) : [p[2]]
        return ANCReport(kind: p[1], valueBytes: value)
    }

    /// Event data after the event code: `[kind, 0x01, value...]` or `[kind, value]`.
    public static func ancEvent(_ d: [UInt8]) -> ANCReport? {
        guard d.count >= 2 else { return nil }
        let value = d.count >= 3 ? Array(d[2...]) : [d[1]]
        return ANCReport(kind: d[0], valueBytes: value)
    }

    /// 0x810D: `[status, count, (id, on)*]`
    public static func featureResponse(_ p: [UInt8]) -> [UInt8: Bool] {
        guard p.count >= 2, p[0] == 0 else { return [:] }
        return featurePairs(p, count: Int(p[1]), start: 2)
    }

    /// 0x0503: `[count, (id, on)*]`
    public static func featureEvent(_ p: [UInt8]) -> [UInt8: Bool] {
        guard let count = p.first else { return [:] }
        return featurePairs(p, count: Int(count), start: 1)
    }

    private static func featurePairs(_ p: [UInt8], count: Int, start: Int) -> [UInt8: Bool] {
        var out: [UInt8: Bool] = [:]
        var pos = start
        var n = 0
        while n < count && pos + 1 < p.count {
            out[p[pos]] = p[pos + 1] == 0x01
            pos += 2
            n += 1
        }
        return out
    }

    /// 0x810F: `[status, presetID]`
    public static func eqResponse(_ p: [UInt8]) -> UInt8? {
        guard p.count >= 2, p[0] == 0 else { return nil }
        return p[1]
    }

    /// 0x0504: `[0x00, presetID]` or `[presetID]`
    public static func eqNotify(_ p: [UInt8]) -> UInt8? {
        if p.count >= 2 && p[0] == 0 { return p[1] }
        return p.first
    }

    /// 0x8122: `[status, count, entries...]`
    public static func customEQResponse(_ p: [UInt8]) -> [CustomEQ]? {
        guard let status = p.first, status == 0 else { return nil }
        return customEQEntries(p.dropFirst())
    }

    /// `[count, (selected, min, max, id, nameLen, name..., bandCount, (freqLE16, gain)*)*]`
    public static func customEQEntries<C: Collection>(_ input: C) -> [CustomEQ] where C.Element == UInt8 {
        let p = Array(input)
        guard let count = p.first else { return [] }
        var entries: [CustomEQ] = []
        var pos = 1
        for _ in 0..<Int(count) {
            guard pos + 5 <= p.count else { break }
            let selected = p[pos] == 0x01
            let minGain = Int(Int8(bitPattern: p[pos + 1]))
            let maxGain = Int(Int8(bitPattern: p[pos + 2]))
            let id = p[pos + 3]
            let nameLength = Int(p[pos + 4])
            pos += 5
            guard pos + nameLength <= p.count else { break }
            let nameBytes = p[pos..<(pos + nameLength)].filter { $0 != 0 }
            let name = String(decoding: nameBytes, as: UTF8.self)
            pos += nameLength
            var bands: [EQBand] = []
            if pos < p.count {
                let bandCount = Int(p[pos])
                pos += 1
                for _ in 0..<bandCount {
                    guard pos + 3 <= p.count else { break }
                    let freq = Int(p[pos]) | (Int(p[pos + 1]) << 8)
                    let gain = Int(Int8(bitPattern: p[pos + 2]))
                    bands.append(EQBand(frequency: freq, gain: gain))
                    pos += 3
                }
            }
            entries.append(CustomEQ(id: id, name: name, minGain: minGain, maxGain: maxGain, selected: selected, bands: bands))
        }
        return entries
    }

    /// 0x8108: `[status, count, (device, button, gesture, action)*]`
    public static func gestures(_ p: [UInt8]) -> [GestureSlot]? {
        guard p.count >= 2, p[0] == 0 else { return nil }
        let count = Int(p[1])
        var slots: [GestureSlot] = []
        var pos = 2
        for _ in 0..<count {
            guard pos + 4 <= p.count else { break }
            slots.append(GestureSlot(device: p[pos], button: p[pos + 1], gesture: p[pos + 2], action: p[pos + 3]))
            pos += 4
        }
        return slots
    }

    /// 0x8109: `[status, count, (side, state)*]`; state 0 in case, 1 out of ear, 3 in ear.
    public static func wearResponse(_ p: [UInt8]) -> [UInt8: UInt8]? {
        guard p.count >= 2, p[0] == 0 else { return nil }
        return wearPairs(Array(p[1...]))
    }

    /// `[count, (side, state)*]`
    public static func wearPairs(_ p: [UInt8]) -> [UInt8: UInt8] {
        guard let count = p.first else { return [:] }
        var out: [UInt8: UInt8] = [:]
        var pos = 1
        var n = 0
        while n < Int(count) && pos + 1 < p.count {
            out[p[pos]] = p[pos + 1]
            pos += 2
            n += 1
        }
        return out
    }

    /// 0x8103: `[status, id0, id1, id2]` -> "065414"-style hex string.
    public static func productID(_ p: [UInt8]) -> String? {
        guard p.count >= 4, p[0] == 0 else { return nil }
        let id = UInt32(p[1]) | (UInt32(p[2]) << 8) | (UInt32(p[3]) << 16)
        return String(format: "%06X", id)
    }

    /// 0x8105: `[status, ?, ascii...]`. Returns (raw string, best-guess version).
    public static func firmware(_ p: [UInt8]) -> (raw: String, version: String)? {
        guard p.count >= 2, p[0] == 0 else { return nil }
        let text = String(decoding: p[2...].filter { $0 != 0 }, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = text.split(separator: ",").map { String($0) }
        // Gadgetbridge: triples of (part, type, version); type "2" is firmware.
        var fw: [String] = []
        if parts.count >= 3 && parts.count % 3 == 0 {
            var i = 0
            while i + 2 < parts.count {
                if parts[i + 1] == "2" { fw.append(parts[i + 2]) }
                i += 3
            }
        }
        if let dotted = fw.first(where: { $0.contains(".") }) {
            return (text, dotted)
        }
        if !fw.isEmpty {
            return (text, fw.joined(separator: "."))
        }
        let dottedPart = parts.first { part in
            part.contains(".") && part.allSatisfy { $0.isNumber || $0 == "." }
        }
        return (text, dottedPart ?? text)
    }

    /// 0x0204 payload: `[eventCode, data...]`
    public static func event(_ p: [UInt8]) -> OPOEvent? {
        guard let code = p.first else { return nil }
        let data = Array(p.dropFirst())
        switch code {
        case OPOEventCode.battery:
            return .battery(batteryEntries(data))
        case OPOEventCode.earbudsStatus:
            return .wearStatus(wearPairs(data))
        case OPOEventCode.anc:
            if let report = ancEvent(data) { return .anc(report) }
            return .other(code, data)
        case OPOEventCode.fitTest:
            return .fitTest(fitResult(data))
        case OPOEventCode.gameMode:
            return .gameMode(data.first == 0x01)
        case OPOEventCode.spatial:
            return .spatial(data.first == 0x01)
        case OPOEventCode.highRes:
            return .highRes(data.first == 0x01)
        case OPOEventCode.multiConnect, OPOEventCode.dualConnectionState, 0x12, 0x13, 0x16:
            return .multiConnectChanged
        case OPOEventCode.userInteraction, OPOEventCode.button:
            return .button(data)
        default:
            return .other(code, data)
        }
    }

    /// Fit-test results arrive in a couple of shapes (BudsLink).
    public static func fitResult(_ d: [UInt8]) -> FitResult {
        if d.count >= 4 && d[0] == 0x01 && d[2] == 0x02 {
            return FitResult(leftGood: d[1] == 0x01, rightGood: d[3] == 0x01, raw: d)
        }
        if d.count >= 2 {
            return FitResult(leftGood: d[0] == 0x01, rightGood: d[1] == 0x01, raw: d)
        }
        let single = d.last ?? 0
        return FitResult(leftGood: single == 1 || single == 3, rightGood: single == 1 || single == 2, raw: d)
    }
}

// MARK: - Building payloads

public enum OPOBuild {
    public static func ancSet(_ modeBytes: [UInt8]) -> [UInt8] { [0x01, 0x01] + modeBytes }
    public static let ancModeQuery: [UInt8] = [0x01, 0x01]
    public static let ancCycleQuery: [UInt8] = [0x02, 0x01]
    public static let ancDynamicQuery: [UInt8] = [0x04, 0x01]
    public static func ancCycleSet(mask: UInt32) -> [UInt8] { [0x02, 0x01] + Hex.littleEndianBytes(mask) }

    public static func registerNotifications(_ events: [UInt8]) -> [UInt8] { [UInt8(events.count)] + events }
    public static func featureQuery(_ ids: [UInt8]) -> [UInt8] { [UInt8(ids.count)] + ids }
    public static func featureSet(_ id: UInt8, on: Bool) -> [UInt8] { [id, on ? 0x01 : 0x00] }
    /// BudsLink asks for both buds: `[count 2, left 1, right 2]`.
    public static let gestureQuery: [UInt8] = [0x02, 0x01, 0x02]
    public static func gestureSet(_ slot: GestureSlot) -> [UInt8] {
        [0x01, slot.device, slot.button, slot.gesture, slot.action]
    }

    public static func customEQ(_ action: CustomEQAction, _ eq: CustomEQ) -> [UInt8] {
        var p: [UInt8] = [
            action.rawValue,
            UInt8(bitPattern: Int8(clamping: eq.minGain)),
            UInt8(bitPattern: Int8(clamping: eq.maxGain)),
            eq.id,
        ]
        let name = Array(String(eq.name.prefix(20)).utf8.prefix(40))
        p.append(UInt8(name.count))
        p += name
        if !eq.bands.isEmpty {
            p.append(UInt8(eq.bands.count))
            for band in eq.bands {
                let gain = min(max(band.gain, eq.minGain), eq.maxGain)
                p.append(UInt8(band.frequency & 0xFF))
                p.append(UInt8((band.frequency >> 8) & 0xFF))
                p.append(UInt8(bitPattern: Int8(clamping: gain)))
            }
        }
        return p
    }

    /// Next free custom EQ id: after the built-in presets, above every existing custom id.
    public static func nextCustomEQID(existing: [CustomEQ], builtInPresetCount: Int) -> UInt8 {
        var next = max(builtInPresetCount, 4)
        for eq in existing where Int(eq.id) >= next {
            next = Int(eq.id) + 1
        }
        return UInt8(min(next, 0xFE))
    }
}
