// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Vadym (VadosKebaba)
// Protocol logic adapted in part from Gadgetbridge (AGPL-3.0-or-later) and
// BudsLink (GPL-3.0); see NOTICE.md for what came from where.

import Foundation

public enum ANCGroup: String, CaseIterable, Sendable {
    case off
    case transparency
    case noiseCancelling

    public var title: String {
        switch self {
        case .off: return "Off"
        case .transparency: return "Transparency"
        case .noiseCancelling: return "Noise cancelling"
        }
    }
}

public struct ANCMode: Identifiable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var group: ANCGroup
    /// Bytes appended to `01 01` in a 0x0404 set command.
    public var setBytes: [UInt8]
    /// Values the buds report for this mode (little-endian integer of the value bytes).
    public var reportValues: [UInt32]

    public init(id: String, title: String, group: ANCGroup, setBytes: [UInt8], reportValues: [UInt32]) {
        self.id = id
        self.title = title
        self.group = group
        self.setBytes = setBytes
        self.reportValues = reportValues
    }
}

public struct ANCCycleOption: Identifiable, Hashable, Sendable {
    public var id: String { title }
    public var title: String
    public var bit: UInt32
}

/// Mode codes differ between models, so they live in swappable profiles.
public struct ANCProfile: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var summary: String
    public var modes: [ANCMode]
    public var cycleOptions: [ANCCycleOption]

    public func mode(matching value: UInt32) -> ANCMode? {
        modes.first { $0.reportValues.contains(value) }
    }

    public func modes(in group: ANCGroup) -> [ANCMode] {
        modes.filter { $0.group == group }
    }

    /// Codes used by Gadgetbridge and by BudsLink for realme Buds Air 7 Pro:
    /// off 01, transparency 02, high 08, normal 10, low 04, adaptive 20.
    public static let classic = ANCProfile(
        id: "classic",
        name: "Standard OPPO codes",
        summary: "Off 01 · Transparency 02 · Max 08 · Moderate 10 · Mild 04 · Smart 20. Used by most OPPO, OnePlus and realme buds.",
        modes: [
            ANCMode(id: "off", title: "Off", group: .off, setBytes: [0x01], reportValues: [0x01]),
            ANCMode(id: "transparency", title: "Transparency", group: .transparency, setBytes: [0x02], reportValues: [0x02]),
            ANCMode(id: "smart", title: "Smart", group: .noiseCancelling, setBytes: [0x20], reportValues: [0x20]),
            ANCMode(id: "max", title: "Max", group: .noiseCancelling, setBytes: [0x08], reportValues: [0x08]),
            ANCMode(id: "moderate", title: "Moderate", group: .noiseCancelling, setBytes: [0x10], reportValues: [0x10]),
            ANCMode(id: "mild", title: "Mild", group: .noiseCancelling, setBytes: [0x04], reportValues: [0x04]),
        ],
        cycleOptions: [
            ANCCycleOption(title: "Off", bit: 0x01),
            ANCCycleOption(title: "Transparency", bit: 0x02),
            ANCCycleOption(title: "Noise cancelling", bit: 0x08),
        ]
    )

    /// Codes BudsLink uses for the OnePlus Buds 4 (two-byte values, different off/transparency).
    public static let buds4 = ANCProfile(
        id: "buds4",
        name: "OnePlus Buds 4 codes",
        summary: "Off 01 · Transparency 04 · Auto 80 · Low 40 · Mid 20 · High 10 · Adaptive 00 08.",
        modes: [
            ANCMode(id: "off", title: "Off", group: .off, setBytes: [0x01], reportValues: [0x0008, 0x01]),
            ANCMode(id: "transparency", title: "Transparency", group: .transparency, setBytes: [0x04], reportValues: [0x0100, 0x04]),
            ANCMode(id: "adaptive", title: "Adaptive", group: .noiseCancelling, setBytes: [0x00, 0x08], reportValues: [0x0800]),
            ANCMode(id: "auto", title: "Auto", group: .noiseCancelling, setBytes: [0x80], reportValues: [0x80]),
            ANCMode(id: "high", title: "High", group: .noiseCancelling, setBytes: [0x10], reportValues: [0x10]),
            ANCMode(id: "mid", title: "Mid", group: .noiseCancelling, setBytes: [0x20], reportValues: [0x20]),
            ANCMode(id: "low", title: "Low", group: .noiseCancelling, setBytes: [0x40], reportValues: [0x40]),
        ],
        cycleOptions: [
            ANCCycleOption(title: "Off", bit: 0x01),
            ANCCycleOption(title: "Noise cancelling", bit: 0x02),
            ANCCycleOption(title: "Transparency", bit: 0x04),
            ANCCycleOption(title: "Adaptive", bit: 0x0800),
        ]
    )

    /// Measured on real OnePlus Buds Pro 3 (product 064014, firmware 143.143.039): setting 01 reports
    /// 0x0008 (off), 04 reports 0x0100 (transparency), 10 and 20 report themselves. 40 and 80 follow
    /// the OnePlus Buds 4 pattern and still need confirming.
    public static let budsPro3 = ANCProfile(
        id: "budspro3",
        name: "OnePlus Buds Pro 3",
        summary: "Off 01 · Transparency 04 · Adaptive 80 · Max 10 · Moderate 20 · Mild 40. Off, Transparency, Max and Moderate are confirmed on real buds.",
        modes: [
            ANCMode(id: "off", title: "Off", group: .off, setBytes: [0x01], reportValues: [0x0008]),
            ANCMode(id: "transparency", title: "Transparency", group: .transparency, setBytes: [0x04], reportValues: [0x0100]),
            ANCMode(id: "adaptive", title: "Adaptive", group: .noiseCancelling, setBytes: [0x80], reportValues: [0x80]),
            ANCMode(id: "max", title: "Max", group: .noiseCancelling, setBytes: [0x10], reportValues: [0x10]),
            ANCMode(id: "moderate", title: "Moderate", group: .noiseCancelling, setBytes: [0x20], reportValues: [0x20]),
            ANCMode(id: "mild", title: "Mild", group: .noiseCancelling, setBytes: [0x40], reportValues: [0x40]),
        ],
        cycleOptions: [
            ANCCycleOption(title: "Off", bit: 0x01),
            ANCCycleOption(title: "Noise cancelling", bit: 0x02),
            ANCCycleOption(title: "Transparency", bit: 0x04),
        ]
    )

    public static let all: [ANCProfile] = [budsPro3, classic, buds4]

    public static func byID(_ id: String) -> ANCProfile {
        all.first { $0.id == id } ?? classic
    }
}

public struct EQPresetInfo: Identifiable, Hashable, Sendable {
    public var id: UInt8
    public var name: String
    public init(id: UInt8, name: String) {
        self.id = id
        self.name = name
    }
}

public struct KnownModel: Sendable {
    public var productID: String
    public var name: String
    public var profileID: String
    public var presets: [EQPresetInfo]

    public static let table: [KnownModel] = [
        KnownModel(productID: "064014", name: "OnePlus Buds Pro 3", profileID: "budspro3", presets: genericPresets),
        KnownModel(productID: "065414", name: "OnePlus Buds 4", profileID: "buds4", presets: [
            EQPresetInfo(id: 0, name: "Original"),
            EQPresetInfo(id: 1, name: "Serenade"),
            EQPresetInfo(id: 2, name: "Bass"),
        ]),
        KnownModel(productID: "064C12", name: "realme Buds Air 7 Pro", profileID: "classic", presets: [
            EQPresetInfo(id: 0, name: "Original"),
            EQPresetInfo(id: 1, name: "Deep bass"),
            EQPresetInfo(id: 2, name: "Serenade"),
            EQPresetInfo(id: 3, name: "Clear bass"),
        ]),
    ]

    public static func lookup(_ productID: String?) -> KnownModel? {
        guard let productID else { return nil }
        return table.first { $0.productID.uppercased() == productID.uppercased() }
    }

    /// The buds don't report preset names, so models without a known list get numbered presets.
    public static let genericPresets: [EQPresetInfo] = [
        EQPresetInfo(id: 0, name: "Preset 1"),
        EQPresetInfo(id: 1, name: "Preset 2"),
        EQPresetInfo(id: 2, name: "Preset 3"),
        EQPresetInfo(id: 3, name: "Preset 4"),
    ]
}

public enum WearNames {
    /// Wear state byte. Seen values: 0/1/3 on realme (in case / out / in ear) and 5/7 on the
    /// Buds Pro 3 (out / in ear), so bit 1 means "in ear" and bit 0 "out of the case".
    public static func describe(_ value: UInt8) -> String {
        if value & 0x02 != 0 { return "In ear" }
        if value & 0x01 != 0 { return "Out of ear" }
        return "In case"
    }
}

public enum GestureNames {
    public static func device(_ d: UInt8) -> String {
        switch d {
        case 1: return "Left"
        case 2: return "Right"
        case 4: return "Both"
        default: return "Bud \(d)"
        }
    }

    public static func gesture(_ g: UInt8, button: UInt8) -> String {
        let base: String
        switch g {
        case 1: base = "Single pinch"
        case 2: base = "Double pinch"
        case 3: base = "Triple pinch"
        case 4: base = "Pinch and hold"
        case 5: base = "Swipe"
        case 6: base = "Long pinch and hold"
        default: base = "Gesture \(g)"
        }
        return button == 6 ? "\(base) (in a call)" : base
    }

    public static func action(_ a: UInt8) -> String {
        switch a {
        case 0x00: return "None"
        case 0x01: return "Play / pause"
        case 0x03: return "Voice assistant (OPPO code)"
        case 0x04: return "Voice assistant"
        case 0x05: return "Previous track"
        case 0x06: return "Next track"
        case 0x07: return "Volume"
        case 0x08: return "Noise control"
        case 0x0A: return "Switch track / device"
        case 0x0B: return "Volume up"
        case 0x0C: return "Volume down"
        case 0x11: return "Game mode"
        case 0x1C: return "Decline call"
        case 0x1D: return "Answer / end call"
        default: return String(format: "Action 0x%02X", a)
        }
    }

    /// Choices offered for a slot. The current value is always included.
    public static func options(for slot: GestureSlot) -> [UInt8] {
        var list: [UInt8]
        if slot.button == 6 {
            list = [0x00, 0x1D, 0x1C]
        } else if slot.gesture == 5 {
            list = [0x00, 0x07, 0x0A]
        } else {
            list = [0x00, 0x01, 0x05, 0x06, 0x04, 0x0B, 0x0C, 0x08, 0x11]
        }
        if !list.contains(slot.action) { list.append(slot.action) }
        return list
    }
}
