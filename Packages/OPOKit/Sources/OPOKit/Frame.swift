// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Vadym (VadosKebaba)
// Protocol logic adapted in part from Gadgetbridge (AGPL-3.0-or-later) and
// BudsLink (GPL-3.0); see NOTICE.md for what came from where.

import Foundation

// Wire format used by OnePlus / OPPO / realme earbuds ("HeyMelody" protocol).
//
//   AA <len LEB128> <flags LE16> <command LE16> <seq> <payloadLen LE16> <payload...>
//
// `len` counts everything after itself (7 + payload length). Responses set bit 15
// of the command (0x0106 battery request -> 0x8106 battery response).
// Sources: Gadgetbridge (OppoHeadphonesSupport), BudsLink (opoBudsSocket.js),
// and the "Cracking OPOv1" write-up for the BLE GATT transport.

public enum LEB128 {
    public enum Decoded: Equatable {
        case value(Int, Int)   // (value, bytes consumed)
        case incomplete
        case invalid
    }

    public static func encode(_ value: Int) -> [UInt8] {
        var v = UInt(max(0, value))
        var out: [UInt8] = []
        repeat {
            var byte = UInt8(v & 0x7F)
            v >>= 7
            if v != 0 { byte |= 0x80 }
            out.append(byte)
        } while v != 0
        return out
    }

    public static func decode<C: Collection>(_ bytes: C) -> Decoded where C.Element == UInt8 {
        var result = 0
        var shift = 0
        var count = 0
        for byte in bytes {
            result |= Int(byte & 0x7F) << shift
            count += 1
            if byte & 0x80 == 0 { return .value(result, count) }
            shift += 7
            if count >= 4 { return .invalid }
        }
        return .incomplete
    }
}

public struct OPOFrame: Equatable, Sendable {
    public var command: UInt16
    public var seq: UInt8
    public var payload: [UInt8]
    /// The two bytes after the length. 0 on OPPO/OnePlus, 4 or 8 seen on some realme models.
    public var flags: UInt16

    public init(command: UInt16, seq: UInt8 = 0, payload: [UInt8] = [], flags: UInt16 = 0) {
        self.command = command
        self.seq = seq
        self.payload = payload
        self.flags = flags
    }

    public var isResponse: Bool { command & 0x8000 != 0 }

    public func encoded() -> [UInt8] {
        var out: [UInt8] = [0xAA]
        out += LEB128.encode(7 + payload.count)
        out.append(UInt8(flags & 0xFF))
        out.append(UInt8(flags >> 8))
        out.append(UInt8(command & 0xFF))
        out.append(UInt8(command >> 8))
        out.append(seq)
        out.append(UInt8(payload.count & 0xFF))
        out.append(UInt8((payload.count >> 8) & 0xFF))
        out += payload
        return out
    }
}

/// Reassembles frames from a byte stream (BLE notifications may split or join frames).
public struct OPOFrameParser {
    public private(set) var buffer: [UInt8] = []
    public private(set) var droppedBytes = 0
    public static let maxBodyLength = 4096

    public init() {}

    public mutating func reset() {
        buffer.removeAll()
    }

    public mutating func feed<S: Sequence>(_ bytes: S) -> [OPOFrame] where S.Element == UInt8 {
        buffer.append(contentsOf: bytes)
        var frames: [OPOFrame] = []
        while !buffer.isEmpty {
            guard let start = buffer.firstIndex(of: 0xAA) else {
                droppedBytes += buffer.count
                buffer.removeAll()
                break
            }
            if start > 0 {
                droppedBytes += start
                buffer.removeFirst(start)
            }
            switch LEB128.decode(buffer.dropFirst()) {
            case .incomplete:
                return frames
            case .invalid:
                droppedBytes += 1
                buffer.removeFirst()
                continue
            case .value(let bodyLength, let lengthBytes):
                if bodyLength < 7 || bodyLength > Self.maxBodyLength {
                    droppedBytes += 1
                    buffer.removeFirst()
                    continue
                }
                let total = 1 + lengthBytes + bodyLength
                if buffer.count < total { return frames }
                let body = Array(buffer[(1 + lengthBytes)..<total])
                buffer.removeFirst(total)
                let flags = UInt16(body[0]) | (UInt16(body[1]) << 8)
                let command = UInt16(body[2]) | (UInt16(body[3]) << 8)
                let seq = body[4]
                // body[5...6] is the declared payload length. Some firmwares get it wrong
                // (see Gadgetbridge issue 4672), so the outer length is what we trust.
                frames.append(OPOFrame(command: command, seq: seq, payload: Array(body[7...]), flags: flags))
            }
        }
        return frames
    }
}

public enum Hex {
    public static func string<C: Collection>(_ bytes: C, separator: String = " ") -> String where C.Element == UInt8 {
        bytes.map { String(format: "%02X", $0) }.joined(separator: separator)
    }

    public static func word(_ value: UInt16) -> String {
        String(format: "0x%04X", value)
    }

    /// Accepts "AA 07 00", "aa0700", "0xAA, 0x07" and similar. Returns nil on junk or an odd digit count.
    public static func parse(_ text: String) -> [UInt8]? {
        let cleaned = text.lowercased().replacingOccurrences(of: "0x", with: " ")
        var digits: [Character] = []
        for ch in cleaned {
            if ch.isHexDigit {
                digits.append(ch)
            } else if ch == " " || ch == "," || ch == ":" || ch == "-" || ch == "\n" || ch == "\t" || ch == "\r" {
                continue
            } else {
                return nil
            }
        }
        guard digits.count % 2 == 0 else { return nil }
        var out: [UInt8] = []
        var i = 0
        while i < digits.count {
            guard let byte = UInt8(String(digits[i..<(i + 2)]), radix: 16) else { return nil }
            out.append(byte)
            i += 2
        }
        return out
    }

    /// Little-endian integer from up to 4 bytes.
    public static func littleEndian<C: Collection>(_ bytes: C) -> UInt32 where C.Element == UInt8 {
        var value: UInt32 = 0
        for (i, b) in bytes.prefix(4).enumerated() {
            value |= UInt32(b) << (8 * UInt32(i))
        }
        return value
    }

    /// Minimal little-endian bytes for a value (at least one byte).
    public static func littleEndianBytes(_ value: UInt32) -> [UInt8] {
        var v = value
        var out: [UInt8] = []
        repeat {
            out.append(UInt8(v & 0xFF))
            v >>= 8
        } while v != 0
        return out
    }
}
