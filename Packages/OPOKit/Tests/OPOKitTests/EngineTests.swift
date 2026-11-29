// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Vadym (VadosKebaba)

import XCTest
@testable import OPOKit

/// Manual clock so timeouts and delays run deterministically.
final class FakeClock {
    private var tasks: [(id: Int, at: Double, work: () -> Void)] = []
    private var nextID = 0
    private(set) var now = 0.0

    func schedule(_ delay: Double, _ work: @escaping () -> Void) -> () -> Void {
        nextID += 1
        let id = nextID
        tasks.append((id: id, at: now + delay, work: work))
        return { [weak self] in self?.tasks.removeAll { $0.id == id } }
    }

    func advance(_ dt: Double) {
        let target = now + dt
        while let next = tasks.filter({ $0.at <= target + 1e-9 }).min(by: { $0.at < $1.at }) {
            tasks.removeAll { $0.id == next.id }
            now = next.at
            next.work()
        }
        now = target
    }
}

final class EngineTests: XCTestCase {
    var clock: FakeClock!
    var sent: [OPOFrame]!
    var engine: BudsEngine!

    override func setUp() {
        clock = FakeClock()
        sent = []
        engine = BudsEngine(transmit: { [unowned self] bytes in
            var p = OPOFrameParser()
            self.sent += p.feed(bytes)
            return true
        }, schedule: { [unowned self] delay, work in self.clock.schedule(delay, work) })
    }

    /// Reply to the last request the way the buds would.
    func reply(_ payload: [UInt8], channel: String = "N") {
        let last = sent.last!
        let frame = OPOFrame(command: OPOCmd.response(last.command), seq: last.seq, payload: payload)
        engine.receive(frame.encoded(), channel: channel, at: Date(timeIntervalSince1970: clock.now))
    }

    func testHandshakeThenLegacyRegisterThenSubscribe() {
        engine.linkReady()
        XCTAssertEqual(sent.map(\.command), [OPOCmd.handshake], "only the handshake goes out first")
        reply([0x00])
        XCTAssertTrue(engine.state.handshakeOK)
        XCTAssertEqual(sent.count, 1, "register waits ~1 s after the handshake")
        clock.advance(1.0)
        XCTAssertEqual(sent.last?.command, 0x8500)
        XCTAssertEqual(sent.last?.payload, [0x00, 0xB5, 0x50, 0xA0, 0x69])
        clock.advance(0.5)
        XCTAssertEqual(sent.last?.command, OPOCmd.registerNotifications)
        XCTAssertEqual(sent.last?.payload.first, UInt8(OPOEventCode.defaults.count))
        reply([0x00])
        XCTAssertEqual(sent.last?.command, OPOCmd.productID, "then the refresh queries start")
    }

    func testTimeoutRetriesOnceThenMovesOn() {
        var settings = EngineSettings()
        settings.legacyRegister = false
        engine.settings = settings
        engine.linkReady()
        XCTAssertEqual(sent.count, 1)
        clock.advance(1.5)
        XCTAssertEqual(sent.count, 2)
        XCTAssertEqual(sent[1].command, OPOCmd.handshake, "retried")
        clock.advance(1.5)
        XCTAssertEqual(sent.count, 3)
        XCTAssertEqual(sent[2].command, OPOCmd.registerNotifications, "gave up and moved on")
        XCTAssertEqual(engine.state.unanswered, 1)
    }

    func testBatteryAndANCFlow() {
        var settings = EngineSettings()
        settings.legacyRegister = false
        engine.settings = settings
        engine.linkReady()
        reply([0x00])                         // handshake
        reply([0x00])                         // subscribe
        reply([0x00, 0x14, 0x54, 0x06])       // product id
        XCTAssertEqual(engine.state.productID, "065414")
        reply([0x00, 0x00] + Array("1,2,2.0.1".utf8))   // firmware
        XCTAssertEqual(engine.state.firmwareVersion, "2.0.1")
        reply([0x00, 0x03, 0x01, 0x50, 0x02, 0xD2, 0x03, 0x1E]) // battery
        XCTAssertEqual(engine.state.battery.right, BatteryLevel(percent: 0x52, charging: true))
        XCTAssertEqual(engine.state.battery.caseLevel?.percent, 0x1E)
        reply([0x00, 0x01, 0x01, 0x10])       // anc mode
        XCTAssertEqual(engine.state.anc?.value, 0x10)
        reply([0x00, 0x02, 0x01, 0x0B])       // cycle mask
        XCTAssertEqual(engine.state.ancCycleMask, 0x0B)

        let max = ANCProfile.classic.modes.first { $0.id == "max" }!
        let before = sent.count
        engine.setANC(max)
        XCTAssertEqual(engine.state.anc?.value, 0x08, "optimistic update")
        // the set is queued behind the remaining refresh queries; drain them
        while sent.last?.command != OPOCmd.setANC {
            reply([0x00])
            XCTAssertGreaterThan(sent.count, before - 1)
        }
        XCTAssertEqual(sent.last?.payload, [0x01, 0x01, 0x08])
        reply([0x00])
        clock.advance(0.3)
        XCTAssertEqual(sent.last?.command, OPOCmd.anc)
        XCTAssertEqual(sent.last?.payload, OPOBuild.ancModeQuery)
    }

    func testEventsAreAckedAndApplied() {
        engine.linkReady()
        let event = OPOFrame(command: OPOCmd.notificationEvent, seq: 0x33, payload: [0x03, 0x01, 0x01, 0x20])
        engine.receive(event.encoded(), channel: "N")
        XCTAssertEqual(engine.state.anc?.value, 0x20)
        let ack = sent.last!
        XCTAssertEqual(ack.command, 0x8204)
        XCTAssertEqual(ack.seq, 0x33)
        XCTAssertEqual(ack.payload, [0x00, 0x03])
    }

    func testDuplicateOnSecondChannelIsIgnored() {
        engine.linkReady()
        let event = OPOFrame(command: OPOCmd.notificationEvent, seq: 0x10, payload: [0x05, 0x01]).encoded()
        engine.receive(event, channel: "A", at: Date(timeIntervalSince1970: 0))
        engine.receive(event, channel: "B", at: Date(timeIntervalSince1970: 0.1))
        XCTAssertEqual(engine.state.framesReceived, 1)
        XCTAssertEqual(engine.state.features[FeatureID.gameMode], true)
    }

    func testRejectedSetRaisesNotice() {
        var notices: [String] = []
        engine.onNotice = { notices.append($0) }
        var settings = EngineSettings()
        settings.legacyRegister = false
        engine.settings = settings
        engine.linkReady()
        engine.setFeature(FeatureID.gameMode, on: true)
        while sent.last?.command != OPOCmd.setFeatureSwitch { reply([0x00]) }
        reply([0x01])
        XCTAssertEqual(notices.count, 1)
    }

    func testCustomEQModifySelects() {
        engine.linkReady()
        let eq = CustomEQ(id: 5, name: "Car", bands: CustomEQ.defaultFrequencies.map { EQBand(frequency: $0, gain: 1) })
        engine.writeCustomEQ(eq, action: .add)
        XCTAssertEqual(engine.state.eqPreset, 5)
        XCTAssertEqual(engine.state.customEQs.first?.selected, true)
        engine.writeCustomEQ(eq, action: .delete)
        XCTAssertTrue(engine.state.customEQs.isEmpty)
    }

    func testDockingABudRereadsBattery() {
        var settings = EngineSettings()
        settings.legacyRegister = false
        engine.settings = settings
        engine.linkReady()
        while engine.pendingCount > 0 { reply([0x00]) }
        // Right bud goes into the open case (state 0), case present (4).
        let ev = OPOFrame(command: OPOCmd.notificationEvent, seq: 0x50,
                          payload: [0x02, 0x03, 0x01, 0x07, 0x02, 0x00, 0x03, 0x04])
        engine.receive(ev.encoded(), channel: "N")
        XCTAssertEqual(sent.last?.command, 0x8204, "event acked right away")
        clock.advance(1.0)
        XCTAssertEqual(sent.last?.command, OPOCmd.battery, "battery re-read after the bud settles")
        reply([0x00, 0x03, 0x01, 0x64, 0x02, 0xE3, 0x03, 0x37])
        XCTAssertEqual(engine.state.battery.caseLevel, BatteryLevel(percent: 0x37, charging: false))
        XCTAssertEqual(engine.state.battery.right, BatteryLevel(percent: 0x63, charging: true))

        // The same wear state again doesn't trigger another read.
        let count = sent.count
        engine.receive(OPOFrame(command: OPOCmd.notificationEvent, seq: 0x51,
                                payload: [0x02, 0x03, 0x01, 0x07, 0x02, 0x00, 0x03, 0x04]).encoded(), channel: "N")
        clock.advance(2.0)
        XCTAssertEqual(sent.count, count + 1, "only the ack")
    }

    func testLinkLostClearsQueue() {
        engine.linkReady()
        XCTAssertGreaterThan(engine.pendingCount, 5)
        engine.linkLost()
        XCTAssertEqual(engine.pendingCount, 0)
        clock.advance(5)
        XCTAssertEqual(sent.count, 1)
    }
}
