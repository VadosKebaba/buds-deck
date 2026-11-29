// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Vadym (VadosKebaba)

import XCTest
@testable import OPOKit

/// Frames captured from real OnePlus Buds Pro 3 (product 064014, fw 143.143.039) on iOS, 2026-11-29.
final class BudsPro3CaptureTests: XCTestCase {
    func hex(_ s: String) -> [UInt8] { Hex.parse(s)! }

    func testModelLookupPicksBudsPro3Table() {
        let pid = OPOParse.productID(hex("00 14 40 06"))
        XCTAssertEqual(pid, "064014")
        XCTAssertEqual(KnownModel.lookup(pid)?.name, "OnePlus Buds Pro 3")
        XCTAssertEqual(ANCProfile.byID(KnownModel.lookup(pid)!.profileID).id, "budspro3")
    }

    func testNoiseReportsDecode() {
        let p = ANCProfile.budsPro3
        func eventMode(_ s: String) -> String? {
            guard case .anc(let r)? = OPOParse.event(hex(s)) else { return nil }
            return p.mode(matching: r.value)?.id
        }
        XCTAssertEqual(eventMode("03 01 01 08 00"), "off")           // after set 01
        XCTAssertEqual(eventMode("03 01 01 00 01"), "transparency")  // after set 04
        XCTAssertEqual(eventMode("03 01 01 10 00"), "max")           // after set 10
        XCTAssertEqual(eventMode("03 01 01 20 00"), "moderate")      // after set 20
        XCTAssertEqual(p.modes.first { $0.id == "transparency" }?.setBytes, [0x04])

        let initial = OPOParse.ancResponse(hex("00 01 01 10 00"))!
        XCTAssertEqual(p.mode(matching: initial.value)?.title, "Max")

        let cycle = OPOParse.ancResponse(hex("00 02 01 06 00"))!
        XCTAssertEqual(cycle.kind, 2)
        let on = p.cycleOptions.filter { cycle.value & $0.bit != 0 }.map(\.title)
        XCTAssertEqual(on, ["Noise cancelling", "Transparency"])
    }

    func testFeaturesGesturesWearFirmware() {
        let features = OPOParse.featureResponse(hex("00 05 06 01 11 01 04 01 1D 01 18 00"))
        XCTAssertEqual(features.count, 5)
        XCTAssertEqual(features[FeatureID.gameMode], true)
        XCTAssertEqual(features[FeatureID.highRes], false)
        XCTAssertNil(features[FeatureID.spatialAudio])

        let slots = OPOParse.gestures(hex("00 0C 01 01 01 01 01 01 02 06 01 01 03 05 01 01 04 08 01 01 06 12 01 01 05 07 02 01 01 01 02 01 02 06 02 01 03 05 02 01 04 08 02 01 06 12 02 01 05 07"))!
        XCTAssertEqual(slots.count, 12)
        XCTAssertEqual(slots.filter { $0.device == 1 }.map(\.gesture), [1, 2, 3, 4, 6, 5])
        XCTAssertEqual(GestureNames.action(slots[3].action), "Noise control")
        XCTAssertEqual(GestureNames.gesture(slots[1].gesture, button: slots[1].button), "Double pinch")

        let wear = OPOParse.wearResponse(hex("00 03 01 07 02 07 03 04"))!
        XCTAssertEqual(wear[1], 7)
        XCTAssertEqual(WearNames.describe(7), "In ear")
        XCTAssertEqual(WearNames.describe(5), "Out of ear")
        XCTAssertEqual(WearNames.describe(0), "In case")

        let fw = OPOParse.firmware(hex("00 03 31 2C 32 2C 31 34 33 2C 32 2C 32 2C 31 34 33 2C 33 2C 32 2C 30 33 39"))
        XCTAssertEqual(fw?.raw, "1,2,143,2,2,143,3,2,039")
        XCTAssertEqual(fw?.version, "143.143.039")

        let battery = OPOParse.batteryResponse(hex("00 02 01 64 02 64"))
        XCTAssertEqual(battery?.left?.percent, 100)
        XCTAssertNil(battery?.caseLevel)
    }

    func testCustomEQListWithCyrillicNames() {
        let payload = hex("00 03 01 FA 06 04 1B D0 9D D0 B0 D1 81 D1 82 D1 80 D0 B0 D0 B8 D0 B2 D0 B0 D0 B5 D0 BC D1 8B D0 B9 31 06 3E 00 00 FA 00 00 E8 03 00 A0 0F 00 40 1F 00 80 3E 00 00 FA 06 05 1B D0 9D D0 B0 D1 81 D1 82 D1 80 D0 B0 D0 B8 D0 B2 D0 B0 D0 B5 D0 BC D1 8B D0 B9 32 06 3E 00 00 FA 00 00 E8 03 00 A0 0F 00 40 1F 00 80 3E 00 00 FA 06 06 05 4D 79 20 45 51 06 3E 00 05 FA 00 02 E8 03 02 A0 0F 00 40 1F 00 80 3E 00")
        let list = OPOParse.customEQResponse(payload)!
        XCTAssertEqual(list.map(\.id), [4, 5, 6])
        XCTAssertEqual(list.map(\.name), ["Настраиваемый1", "Настраиваемый2", "My EQ"])
        XCTAssertEqual(list.map(\.selected), [true, false, false])
        XCTAssertEqual(list[0].bands.map(\.frequency), [62, 250, 1000, 4000, 8000, 16000])
        XCTAssertEqual(list[2].bands.map(\.gain), [5, 2, 2, 0, 0, 0])
        XCTAssertEqual(list[0].minGain, -6)
        // Re-encoding an entry reproduces the bytes the buds accepted.
        XCTAssertEqual(OPOBuild.customEQ(.modify, list[2]),
                       hex("02 FA 06 06 05 4D 79 20 45 51 06 3E 00 05 FA 00 02 E8 03 02 A0 0F 00 40 1F 00 80 3E 00"))
    }

    func testDeviceRegisterRequestReplacesLegacyRegister() {
        var sent: [OPOFrame] = []
        var timers: [(Double, () -> Void)] = []
        let engine = BudsEngine(transmit: { bytes in
            var p = OPOFrameParser()
            sent += p.feed(bytes)
            return true
        }, schedule: { delay, work in
            timers.append((delay, work))
            return {}
        })
        engine.linkReady()
        // Handshake reply and the buds' own register request arrive together.
        let rsp = OPOFrame(command: 0x8100, seq: sent[0].seq, payload: hex("00 FF 77 7A EE 66 8F 0E 04")).encoded()
        let reg = OPOFrame(command: 0x0500, seq: 7).encoded()
        engine.receive(rsp + reg, channel: "079A")
        XCTAssertEqual(sent.last?.command, 0x8500)
        XCTAssertEqual(sent.last?.seq, 7, "reply echoes the request's sequence number")
        // Fire the pending 1 s hold: the legacy register must be skipped, subscribe goes next.
        let registers = sent.filter { $0.command == 0x8500 }.count
        while let t = timers.first {
            timers.removeFirst()
            t.1()
            if sent.last?.command == OPOCmd.registerNotifications { break }
        }
        XCTAssertEqual(sent.filter { $0.command == 0x8500 }.count, registers)
        XCTAssertEqual(sent.last?.command, OPOCmd.registerNotifications)
    }
}
