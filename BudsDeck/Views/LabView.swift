// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Vadym (VadosKebaba)

import SwiftUI
import UIKit
import OPOKit

/// Diagnostics: link status, code tables, handshake options, manual commands and the log.
struct LabView: View {
    @EnvironmentObject var link: BLETransport
    @EnvironmentObject var buds: BudsSession
    @EnvironmentObject var logs: LogStore
    @State private var commandText = "010C"
    @State private var payloadText = "01 01"
    @State private var rawText = ""
    @State private var tokenText = ""
    @State private var confirmProbe = false
    @State private var showGATT = false
    @State private var copied = false

    var body: some View {
        NavigationStack {
            List {
                statusSection
                profileSection
                handshakeSection
                sendSection
                gattSection
                logSection
                licenseSection
            }
            .navigationTitle("Lab")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: logs.text) {
                        Image(systemName: "square.and.arrow.up")
                    }
                }
            }
            .confirmationDialog("Probe 48 query codes?", isPresented: $confirmProbe, titleVisibility: .visible) {
                Button("Run probe") { buds.probe() }
            } message: {
                Text("Sends each 0x0101–0x0130 “get” command with no payload and logs what answers. Read-only by convention, takes up to a minute.")
            }
            .onAppear { tokenText = Hex.string(buds.settings.registerToken) }
        }
    }

    // MARK: Sections

    private var statusSection: some View {
        Section("Status") {
            LabeledContent("App version", value: AppInfo.version)
            LabeledContent("Link", value: linkText)
            LabeledContent("Handshake", value: buds.state.handshakeOK ? "answered" : "no answer yet")
            LabeledContent("Frames received", value: "\(buds.state.framesReceived)")
            LabeledContent("Unanswered requests", value: "\(buds.state.unanswered)")
            LabeledContent("Product ID", value: buds.state.productID ?? "–")
            LabeledContent("Noise mode (raw)", value: buds.ancRawText ?? "–")
            LabeledContent("Gesture cycle mask", value: buds.state.ancCycleMask.map { String(format: "0x%X", $0) } ?? "–")
            if let fw = buds.state.firmwareRaw {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Firmware string")
                    Text(fw).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            Button("Refresh everything") { buds.refresh() }
                .disabled(!link.isReady)
        }
    }

    private var profileSection: some View {
        Section {
            Picker("Code table", selection: $buds.profileID) {
                ForEach(ANCProfile.all) { profile in
                    Text(profile.name).tag(profile.id)
                }
            }
        } header: {
            Text("Noise-control codes")
        } footer: {
            Text("\(buds.profile.summary)\n\nIf the Buds tab shows the wrong mode, change modes with the stem gesture and watch “Noise mode (raw)” above. Send me the values and I'll add a table for your model.")
        }
    }

    private var handshakeSection: some View {
        Section {
            Toggle("Send legacy register after handshake", isOn: $buds.settings.legacyRegister)
            HStack {
                Text("Token")
                TextField("B5 50 A0 69", text: $tokenText)
                    .font(.body.monospaced())
                    .multilineTextAlignment(.trailing)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.characters)
                    .onSubmit(saveToken)
            }
            Toggle("Acknowledge events", isOn: $buds.settings.ackEvents)
            Button("Run handshake again") { buds.rerunHandshake() }
                .disabled(!link.isReady)
        } header: {
            Text("Handshake")
        } footer: {
            Text("On Bluetooth LE some buds ignore commands until they've had a 0x0100 handshake and a 0x8500 register frame. The token is the one from the Nord Buds 3 Pro capture.")
        }
    }

    private var sendSection: some View {
        Section {
            HStack {
                Text("Command")
                TextField("010C", text: $commandText)
                    .font(.body.monospaced())
                    .multilineTextAlignment(.trailing)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.characters)
            }
            HStack {
                Text("Payload")
                TextField("01 01", text: $payloadText)
                    .font(.body.monospaced())
                    .multilineTextAlignment(.trailing)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.characters)
            }
            Button("Send framed command") {
                guard let cmd = Hex.parse(commandText), cmd.count == 2,
                      let payload = Hex.parse(payloadText.isEmpty ? "" : payloadText) else {
                    buds.notice = "Command must be 2 hex bytes (e.g. 010C) and the payload hex bytes."
                    return
                }
                buds.sendManual(command: UInt16(cmd[0]) << 8 | UInt16(cmd[1]), payload: payload)
            }
            .disabled(!link.isReady)

            TextField("Raw bytes, e.g. AA 07 00 00 06 01 25 00 00", text: $rawText, axis: .vertical)
                .font(.callout.monospaced())
                .autocorrectionDisabled()
                .textInputAutocapitalization(.characters)
            Button("Send raw bytes") {
                guard let bytes = Hex.parse(rawText), !bytes.isEmpty else {
                    buds.notice = "Not valid hex."
                    return
                }
                buds.sendRaw(bytes)
            }
            .disabled(!link.isReady)

            Button("Probe query codes…") { confirmProbe = true }
                .disabled(!link.isReady)
        } header: {
            Text("Send")
        } footer: {
            Text("Framed commands get AA/length/sequence added for you. Avoid unknown 0x04xx (set) codes; one of them may be a factory reset.")
        }
    }

    private var gattSection: some View {
        Section {
            DisclosureGroup("GATT table (\(link.gattSummary.count) lines)", isExpanded: $showGATT) {
                ForEach(Array(link.gattSummary.enumerated()), id: \.offset) { _, line in
                    Text(line).font(.caption2.monospaced()).textSelection(.enabled)
                }
            }
        }
    }

    private var logSection: some View {
        Section {
            HStack {
                Button(copied ? "Copied" : "Copy log") {
                    UIPasteboard.general.string = logs.text
                    copied = true
                }
                .buttonStyle(.borderless)
                Spacer()
                Button("Clear", role: .destructive) { logs.clear() }
                    .buttonStyle(.borderless)
            }
            ForEach(Array(logs.lines.suffix(400).reversed())) { line in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(LogStore.tag(line.kind))
                        .foregroundStyle(color(line.kind))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(line.text)
                        Text(logs.timestamp(line)).foregroundStyle(.tertiary)
                    }
                }
                .font(.caption2.monospaced())
                .textSelection(.enabled)
            }
        } header: {
            Text("Log (newest first)")
        }
    }

    private var licenseSection: some View {
        Section("About & license") {
            Text("BudsDeck \(AppInfo.version) · Copyright © 2026 Vadym. Free software under the GNU AGPL v3.0 or later, with no warranty. Source: github.com/VadosKebaba/buds-deck")
                .font(.footnote)
            Text("Protocol work adapted from Gadgetbridge (AGPL-3.0), BudsLink (GPL-3.0) and the “Cracking OPOv1” write-up (MIT). Not affiliated with OnePlus, OPPO or realme.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Helpers

    private var linkText: String {
        switch link.state {
        case .starting: return "starting"
        case .bluetoothOff: return "Bluetooth off"
        case .unauthorized: return "no permission"
        case .unsupported: return "unsupported"
        case .idle: return "idle"
        case .scanning: return "scanning"
        case .connecting: return "connecting"
        case .discovering: return "discovering"
        case .ready: return "ready"
        case .failed(let why): return "failed: \(why)"
        }
    }

    private func color(_ kind: LogKind) -> Color {
        switch kind {
        case .tx: return .blue
        case .rx: return .green
        case .info: return .secondary
        case .error: return .red
        }
    }

    private func saveToken() {
        guard let bytes = Hex.parse(tokenText), bytes.count == 4 else {
            buds.notice = "The token must be exactly 4 hex bytes."
            tokenText = Hex.string(buds.settings.registerToken)
            return
        }
        buds.settings.registerToken = bytes
    }
}
