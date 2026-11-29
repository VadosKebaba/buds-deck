// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Vadym (VadosKebaba)
// Protocol logic adapted in part from Gadgetbridge (AGPL-3.0-or-later) and
// BudsLink (GPL-3.0); see NOTICE.md for what came from where.

import Foundation

/// Command codes (little-endian on the wire). Requests have bit 15 clear; the matching
/// response is `code | 0x8000`. 0x01xx = get, 0x02xx = notification plumbing,
/// 0x04xx = set, 0x05xx = unsolicited device events.
public enum OPOCmd {
    public static let responseBit: UInt16 = 0x8000

    public static let handshake: UInt16 = 0x0100
    public static let productID: UInt16 = 0x0103
    public static let version: UInt16 = 0x0105
    public static let battery: UInt16 = 0x0106
    public static let keyFunction: UInt16 = 0x0108
    public static let earbudsStatus: UInt16 = 0x0109
    public static let anc: UInt16 = 0x010C
    public static let featureSwitch: UInt16 = 0x010D
    public static let eq: UInt16 = 0x010F
    public static let multiConnect: UInt16 = 0x0112
    public static let compactness: UInt16 = 0x0114
    public static let allEQInfo: UInt16 = 0x0122
    public static let bassEngine: UInt16 = 0x0124

    public static let registerNotificationSingle: UInt16 = 0x0201
    public static let notificationEvent: UInt16 = 0x0204
    public static let registerNotifications: UInt16 = 0x0205

    public static let findBuds: UInt16 = 0x0400
    public static let setKeyFunction: UInt16 = 0x0401
    public static let setFeatureSwitch: UInt16 = 0x0403
    public static let setANC: UInt16 = 0x0404
    public static let fitTest: UInt16 = 0x0405
    public static let setEQ: UInt16 = 0x0406
    public static let operateMultiConnect: UInt16 = 0x040B
    public static let setEQInfo: UInt16 = 0x0418
    public static let setBassEngine: UInt16 = 0x041B
    public static let setSpatialAudio: UInt16 = 0x041E

    /// Not documented anywhere. The OPOv1 write-up sends 0x8500 + token right after the
    /// handshake on BLE, which reads like the answer to a device-side 0x0500 request.
    public static let deviceRegister: UInt16 = 0x0500
    public static let gestureChanged: UInt16 = 0x0501
    public static let findPhone: UInt16 = 0x0502
    public static let featureEvent: UInt16 = 0x0503
    public static let eqNotify: UInt16 = 0x0504
    public static let customEQNotify: UInt16 = 0x0506
    public static let bassNotify: UInt16 = 0x0508
    public static let spatialNotify: UInt16 = 0x0510

    public static func response(_ code: UInt16) -> UInt16 { code | responseBit }

    private static let names: [UInt16: String] = [
        handshake: "Handshake",
        productID: "Product ID",
        version: "Firmware",
        battery: "Battery",
        keyFunction: "Gestures",
        earbudsStatus: "Wear status",
        anc: "Noise control",
        featureSwitch: "Features",
        eq: "EQ preset",
        multiConnect: "Dual connection",
        compactness: "Fit info",
        allEQInfo: "Custom EQ list",
        bassEngine: "Bass engine",
        registerNotificationSingle: "Subscribe (single)",
        notificationEvent: "Event",
        registerNotifications: "Subscribe",
        findBuds: "Find buds",
        setKeyFunction: "Set gesture",
        setFeatureSwitch: "Set feature",
        setANC: "Set noise control",
        fitTest: "Fit test",
        setEQ: "Set EQ preset",
        operateMultiConnect: "Dual-connection action",
        setEQInfo: "Custom EQ write",
        setBassEngine: "Set bass engine",
        setSpatialAudio: "Set spatial audio",
        deviceRegister: "Register",
        gestureChanged: "Gesture changed",
        findPhone: "Find phone",
        featureEvent: "Feature changed",
        eqNotify: "EQ changed",
        customEQNotify: "Custom EQ changed",
        bassNotify: "Bass changed",
        spatialNotify: "Spatial changed",
    ]

    public static func name(_ code: UInt16) -> String {
        let base = code & ~responseBit
        let label = names[base] ?? Hex.word(base)
        return code & responseBit != 0 ? "\(label) ↩︎" : label
    }
}

/// Event codes carried by `notificationEvent` (0x0204) frames and used when subscribing.
public enum OPOEventCode {
    public static let battery: UInt8 = 0x01
    public static let earbudsStatus: UInt8 = 0x02
    public static let anc: UInt8 = 0x03
    public static let fitTest: UInt8 = 0x04
    public static let gameMode: UInt8 = 0x05
    public static let multiConnect: UInt8 = 0x06
    public static let dualConnectionState: UInt8 = 0x0D
    public static let earScan: UInt8 = 0x0E
    public static let spatial: UInt8 = 0x0F
    public static let highRes: UInt8 = 0x10
    public static let userInteraction: UInt8 = 0xF1
    public static let button: UInt8 = 0xF2

    /// Same list BudsLink subscribes to.
    public static let defaults: [UInt8] = [0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x0D, 0x0E, 0x0F, 0x10, 0xF1, 0xF2]
}

/// Feature switch IDs for 0x010D / 0x0403.
public enum FeatureID {
    public static let inEarDetection: UInt8 = 0x04
    public static let gameMode: UInt8 = 0x06
    public static let autoAnswer: UInt8 = 0x08
    public static let volumeEnhancer: UInt8 = 0x09
    public static let dualConnection: UInt8 = 0x11
    public static let highRes: UInt8 = 0x18
    public static let windNoise: UInt8 = 0x1A
    public static let spatialAudio: UInt8 = 0x1B
    public static let dynamicBass: UInt8 = 0x1D
    public static let findPhone: UInt8 = 0x26

    /// Order shown in the UI.
    public static let all: [UInt8] = [
        gameMode, spatialAudio, dualConnection, inEarDetection, windNoise,
        volumeEnhancer, dynamicBass, autoAnswer, highRes, findPhone,
    ]

    public static func name(_ id: UInt8) -> String {
        switch id {
        case inEarDetection: return "In-ear detection"
        case gameMode: return "Game mode (low latency)"
        case autoAnswer: return "Auto-answer calls"
        case volumeEnhancer: return "Volume enhancer"
        case dualConnection: return "Dual connection"
        case highRes: return "High-res codec (LHDC)"
        case windNoise: return "Wind noise reduction"
        case spatialAudio: return "Spatial audio"
        case dynamicBass: return "Dynamic bass"
        case findPhone: return "Find my phone"
        default: return "Feature \(String(format: "0x%02X", id))"
        }
    }

    public static func note(_ id: UInt8) -> String? {
        switch id {
        case highRes: return "iPhone only plays AAC, so this does nothing on iOS."
        case findPhone: return "Needs the vendor app to ring the phone; not handled here."
        case dualConnection: return "Stay connected to two devices at once."
        default: return nil
        }
    }
}
