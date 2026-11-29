// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Vadym (VadosKebaba)
// Some test vectors are copied from Gadgetbridge's OppoHeadphonesSupportTest; see NOTICE.md.

import XCTest
@testable import OPOKit

final class FrameTests: XCTestCase {
    func hex(_ s: String) -> [UInt8] { Hex.parse(s)! }

    func testEncodeMatchesKnownBLEFrames() {
        // Battery query from the OPOv1 capture: AA 07 00 00 06 01 25 00 00
        XCTAssertEqual(OPOFrame(command: OPOCmd.battery, seq: 0x25).encoded(), hex("AA 07 00 00 06 01 25 00 00"))
        // ANC set (Nord Buds 3 Pro capture): AA 0A 00 00 04 04 42 03 00 01 01 02
        XCTAssertEqual(
            OPOFrame(command: OPOCmd.setANC, seq: 0x42, payload: OPOBuild.ancSet([0x02])).encoded(),
            hex("AA 0A 00 00 04 04 42 03 00 01 01 02"))
        // Register: AA 0C 00 00 00 85 41 05 00 00 B5 50 A0 69
        XCTAssertEqual(
            OPOFrame(command: 0x8500, seq: 0x41, payload: hex("00 B5 50 A0 69")).encoded(),
            hex("AA 0C 00 00 00 85 41 05 00 00 B5 50 A0 69"))
    }

    func testParsesTwoConcatenatedFrames() {
        // Gadgetbridge OppoHeadphonesSupportTest.testMultipleResponses
        var parser = OPOFrameParser()
        let frames = parser.feed(hex("AA4100000881013A00000E010100000101010101010205010103000101040C0101050001010600020100000201010102010206020103000201040B0201050002010600AA0F000006810208000003016402640346"))
        XCTAssertEqual(frames.count, 2)
        XCTAssertEqual(frames[0].command, OPOCmd.response(OPOCmd.keyFunction))
        XCTAssertEqual(frames[1].command, OPOCmd.response(OPOCmd.battery))
        XCTAssertEqual(frames[1].payload, hex("0003016402640346"))
        XCTAssertTrue(parser.buffer.isEmpty)

        let battery = OPOParse.batteryResponse(frames[1].payload)
        XCTAssertEqual(battery?.left, BatteryLevel(percent: 100, charging: false))
        XCTAssertEqual(battery?.right, BatteryLevel(percent: 100, charging: false))
        XCTAssertEqual(battery?.caseLevel, BatteryLevel(percent: 70, charging: false))

        let slots = OPOParse.gestures(frames[0].payload)
        XCTAssertEqual(slots?.count, 14)
        XCTAssertEqual(slots?.first, GestureSlot(device: 1, button: 1, gesture: 0, action: 0))
    }

    func testLEB128LengthAndBadInnerLength() {
        // Gadgetbridge testLeb128TotalLengthResponse: outer length 0x9B 0x01 = 155, inner length is wrong.
        let frameHex = "AA9B0100000402049900F47B22636D64223A226372617368222C2265617273696465223A2252222C22637263223A223030303030303030222C22766572223A22312E332E39222C2274797065223A322C2270635F726567223A223043303845433434222C226C725F726567223A223043303843373835222C2264617461223A2253484353523D30303037303030312C434653523D3030303030303832227D"
        var parser = OPOFrameParser()
        let frames = parser.feed(hex(frameHex))
        XCTAssertEqual(frames.count, 1)
        XCTAssertEqual(frames[0].command, OPOCmd.notificationEvent)
        XCTAssertEqual(frames[0].payload.count, 155 - 7)
        XCTAssertEqual(LEB128.encode(155), [0x9B, 0x01])
        XCTAssertEqual(LEB128.decode([0x9B, 0x01] as [UInt8]), .value(155, 2))
    }

    func testFragmentedAndNoisyInput() {
        let frame = OPOFrame(command: OPOCmd.response(OPOCmd.eq), seq: 3, payload: [0x00, 0x02]).encoded()
        var parser = OPOFrameParser()
        XCTAssertTrue(parser.feed([0x01, 0x02] + frame.prefix(4)).isEmpty)
        let out = parser.feed(frame.dropFirst(4))
        XCTAssertEqual(out.count, 1)
        XCTAssertEqual(OPOParse.eqResponse(out[0].payload), 2)
        XCTAssertEqual(parser.droppedBytes, 2)
    }

    func testHexParsing() {
        XCTAssertEqual(Hex.parse("0xAA, 0x07"), [0xAA, 0x07])
        XCTAssertEqual(Hex.parse("aa07 00"), [0xAA, 0x07, 0x00])
        XCTAssertNil(Hex.parse("AAG"))
        XCTAssertNil(Hex.parse("AA0"))
        XCTAssertEqual(Hex.littleEndian([0x00, 0x08]), 0x0800)
        XCTAssertEqual(Hex.littleEndianBytes(0x0800), [0x00, 0x08])
        XCTAssertEqual(Hex.littleEndianBytes(0), [0x00])
    }
}

final class MessageTests: XCTestCase {
    func testANCResponseAndEvent() {
        let r = OPOParse.ancResponse([0x00, 0x01, 0x01, 0x08])
        XCTAssertEqual(r?.kind, 1)
        XCTAssertEqual(r?.value, 0x08)
        XCTAssertEqual(ANCProfile.classic.mode(matching: r!.value)?.id, "max")

        let short = OPOParse.ancResponse([0x00, 0x01, 0x02])
        XCTAssertEqual(short?.value, 0x02)

        // Buds 4 style two-byte value
        if case .anc(let ev)? = OPOParse.event([0x03, 0x01, 0x01, 0x00, 0x08]) {
            XCTAssertEqual(ev.value, 0x0800)
            XCTAssertEqual(ANCProfile.buds4.mode(matching: ev.value)?.id, "adaptive")
        } else {
            XCTFail("expected anc event")
        }
        XCTAssertEqual(OPOBuild.ancCycleSet(mask: 0x0802), [0x02, 0x01, 0x02, 0x08])
    }

    func testBatteryEventWithCharging() {
        guard case .battery(let b)? = OPOParse.event([0x01, 0x02, 0x01, 0xD5, 0x02, 0x50]) else {
            return XCTFail("expected battery")
        }
        XCTAssertEqual(b.left, BatteryLevel(percent: 0x55, charging: true))
        XCTAssertEqual(b.right, BatteryLevel(percent: 0x50, charging: false))
        XCTAssertNil(b.caseLevel)
        let merged = BatteryState(caseLevel: BatteryLevel(percent: 40, charging: false)).merged(with: b)
        XCTAssertEqual(merged.caseLevel?.percent, 40)
        XCTAssertEqual(merged.left?.percent, 0x55)
    }

    func testFeatures() {
        let resp = OPOParse.featureResponse([0x00, 0x02, 0x06, 0x01, 0x11, 0x00])
        XCTAssertEqual(resp[FeatureID.gameMode], true)
        XCTAssertEqual(resp[FeatureID.dualConnection], false)
        XCTAssertEqual(OPOParse.featureEvent([0x01, 0x1B, 0x01])[FeatureID.spatialAudio], true)
        XCTAssertEqual(OPOBuild.featureQuery([0x06, 0x11]), [0x02, 0x06, 0x11])
    }

    func testCustomEQRoundTrip() {
        let eq = CustomEQ(id: 4, name: "Mine", minGain: -6, maxGain: 6, selected: true, bands: [
            EQBand(frequency: 62, gain: 3), EQBand(frequency: 16000, gain: -9),
        ])
        let payload = OPOBuild.customEQ(.modify, eq)
        XCTAssertEqual(payload[0], CustomEQAction.modify.rawValue)
        // -9 is clamped to the -6 floor
        XCTAssertEqual(payload.last, UInt8(bitPattern: -6))

        // Build a list response the way the buds send it: [status, count, entry]
        var entry: [UInt8] = [0x01, UInt8(bitPattern: -6), 0x06, 0x04, 0x04]
        entry += Array("Mine".utf8)
        entry += [0x02, 62, 0x00, 0x03, 0x80, 0x3E, UInt8(bitPattern: -2)]
        let list = OPOParse.customEQResponse([0x00, 0x01] + entry)
        XCTAssertEqual(list?.count, 1)
        XCTAssertEqual(list?.first?.name, "Mine")
        XCTAssertEqual(list?.first?.bands, [EQBand(frequency: 62, gain: 3), EQBand(frequency: 16000, gain: -2)])
        XCTAssertEqual(list?.first?.selected, true)
        XCTAssertEqual(OPOBuild.nextCustomEQID(existing: list!, builtInPresetCount: 4), 5)
    }

    func testProductIDAndFirmware() {
        XCTAssertEqual(OPOParse.productID([0x00, 0x14, 0x54, 0x06]), "065414")
        let fw = OPOParse.firmware([0x00, 0x09] + Array("1,2,1.2.3,2,2,1.2.3".utf8) + [0x00])
        XCTAssertEqual(fw?.version, "1.2.3")
    }

    func testCommandNames() {
        XCTAssertEqual(OPOCmd.name(0x8106), "Battery ↩︎")
        XCTAssertEqual(OPOCmd.name(0x0777), "0x0777")
    }

    func testGestureOptionsIncludeCurrent() {
        let slot = GestureSlot(device: 1, button: 1, gesture: 2, action: 0x42)
        XCTAssertTrue(GestureNames.options(for: slot).contains(0x42))
        XCTAssertEqual(GestureNames.options(for: GestureSlot(device: 2, button: 6, gesture: 2, action: 0x1D)), [0x00, 0x1D, 0x1C])
    }
}
