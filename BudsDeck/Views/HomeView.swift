// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Vadym (VadosKebaba)

import SwiftUI
import OPOKit

struct HomeView: View {
    @EnvironmentObject var link: BLETransport
    @EnvironmentObject var buds: BudsSession
    @State private var showConnect = false

    var body: some View {
        NavigationStack {
            List {
                ConnectionSection(showConnect: $showConnect)
                if link.isReady {
                    BatterySection()
                    NoiseSection()
                    FeaturesSection()
                    AboutSection()
                }
            }
            .navigationTitle(link.isReady ? buds.modelName : "BudsDeck")
            .refreshable { buds.refresh() }
            .sheet(isPresented: $showConnect) {
                ConnectSheet().environmentObject(link)
            }
        }
    }
}

// MARK: - Connection

struct ConnectionSection: View {
    @EnvironmentObject var link: BLETransport
    @Binding var showConnect: Bool

    var body: some View {
        Section {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.title2)
                    .foregroundStyle(tint)
                    .frame(width: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                if link.isBusy && link.state != .scanning { ProgressView() }
            }
            .padding(.vertical, 4)

            if link.isReady {
                Menu {
                    Button("Disconnect") { link.disconnect(forget: false) }
                    Button("Forget these earbuds", role: .destructive) { link.disconnect(forget: true) }
                } label: {
                    Label("Connection options", systemImage: "ellipsis.circle")
                }
            } else {
                Button {
                    showConnect = true
                } label: {
                    Label("Find my earbuds", systemImage: "magnifyingglass")
                }
                .disabled(link.state == .bluetoothOff || link.state == .unauthorized || link.state == .unsupported)
            }
        } footer: {
            if !link.isReady {
                Text("Pair the buds in iOS Settings → Bluetooth first and take them out of the case. The app then talks to them over Bluetooth LE, the same way HeyMelody does.")
            }
        }
    }

    private var icon: String {
        switch link.state {
        case .ready: return "earbuds"
        case .failed: return "exclamationmark.triangle.fill"
        case .bluetoothOff, .unsupported: return "bolt.horizontal.circle"
        case .unauthorized: return "lock.fill"
        default: return "antenna.radiowaves.left.and.right"
        }
    }

    private var tint: Color {
        switch link.state {
        case .ready: return .green
        case .failed, .unauthorized: return .orange
        case .bluetoothOff, .unsupported: return .secondary
        default: return .accentColor
        }
    }

    private var title: String {
        switch link.state {
        case .starting: return "Starting Bluetooth…"
        case .bluetoothOff: return "Bluetooth is off"
        case .unauthorized: return "No Bluetooth permission"
        case .unsupported: return "Bluetooth LE not available"
        case .idle: return "Not connected"
        case .scanning: return "Searching…"
        case .connecting(let name): return "Connecting to \(name)…"
        case .discovering(let name): return "Setting up \(name)…"
        case .ready(let name): return name
        case .failed: return "Couldn't connect"
        }
    }

    private var subtitle: String {
        switch link.state {
        case .ready: return "Connected"
        case .unauthorized: return "Settings → LiveContainer → allow Bluetooth"
        case .bluetoothOff: return "Turn it on in Control Center"
        case .connecting: return "Keep the buds out of the case and nearby"
        case .failed(let reason): return reason
        default: return "Tap below to look for your buds"
        }
    }
}

struct ConnectSheet: View {
    @EnvironmentObject var link: BLETransport
    @Environment(\.dismiss) private var dismiss
    @State private var showAll = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(visible) { device in
                        Button {
                            link.connect(device.id)
                            dismiss()
                        } label: {
                            DeviceRow(device: device)
                        }
                        .foregroundStyle(.primary)
                    }
                    if visible.isEmpty {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text("Looking for earbuds…").foregroundStyle(.secondary)
                        }
                    }
                } footer: {
                    Text("Your buds usually show up by name, e.g. “OnePlus Buds Pro 3”. Nothing appearing? Turn on “Show all” below, or open and close the case lid next to the phone.")
                }
                Section {
                    Toggle("Show all Bluetooth devices", isOn: $showAll)
                }
            }
            .navigationTitle("Find earbuds")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .onAppear { link.startScan() }
        .onDisappear { link.stopScan() }
    }

    private var visible: [DiscoveredDevice] {
        link.devices.filter { showAll || $0.likelyBuds || $0.connectedToPhone }
    }
}

struct DeviceRow: View {
    let device: DiscoveredDevice

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: device.likelyBuds ? "earbuds" : "dot.radiowaves.left.and.right")
                .foregroundStyle(device.likelyBuds ? Color.accentColor : .secondary)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(device.name)
                HStack(spacing: 6) {
                    if device.advertisesOPO { Badge(text: "OPO service") }
                    if device.connectedToPhone { Badge(text: "Linked to iPhone") }
                    if device.manufacturerID == 0x079A { Badge(text: "OPPO ID") }
                }
            }
            Spacer()
            if device.rssi != 0 {
                Text("\(device.rssi) dBm")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct Badge: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.accentColor.opacity(0.15), in: Capsule())
    }
}

// MARK: - Battery

struct BatterySection: View {
    @EnvironmentObject var buds: BudsSession

    var body: some View {
        let battery = buds.state.battery
        Section("Battery") {
            if battery.isEmpty {
                Text("Waiting for the buds to report…").foregroundStyle(.secondary)
            } else {
                HStack(alignment: .top) {
                    BatteryGauge(title: "Left", level: battery.left, wear: wearText(1))
                    BatteryGauge(title: "Right", level: battery.right, wear: wearText(2))
                    BatteryGauge(title: "Case", level: battery.caseLevel ?? buds.lastCase?.level,
                                 wear: caseNote, stale: battery.caseLevel == nil)
                }
                .padding(.vertical, 6)
            }
        }
    }

    private var caseNote: String? {
        if buds.state.battery.caseLevel != nil { return nil }
        guard let last = buds.lastCase else { return "Dock a bud, lid open" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return "Seen " + formatter.localizedString(for: last.date, relativeTo: Date())
    }

    private func wearText(_ side: UInt8) -> String? {
        guard let state = buds.state.wear[side] else { return nil }
        return WearNames.describe(state)
    }
}

struct BatteryGauge: View {
    let title: String
    let level: BatteryLevel?
    let wear: String?
    /// Showing a remembered value rather than a live one.
    var stale = false

    var body: some View {
        VStack(spacing: 6) {
            Gauge(value: Double(level?.percent ?? 0), in: 0...100) {
                Text(title)
            } currentValueLabel: {
                Text(level.map { "\($0.percent)" } ?? "–")
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .tint(color)
            .opacity(stale && level != nil ? 0.45 : 1)
            HStack(spacing: 3) {
                if level?.charging == true {
                    Image(systemName: "bolt.fill").foregroundStyle(.green)
                }
                Text(title)
            }
            .font(.caption.weight(.medium))
            if let wear {
                Text(wear).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var color: Color {
        guard let level else { return .gray }
        if level.percent <= 15 { return .red }
        if level.percent <= 30 { return .orange }
        return .green
    }
}

// MARK: - Noise control

struct NoiseSection: View {
    @EnvironmentObject var buds: BudsSession

    var body: some View {
        let profile = buds.profile
        let current = buds.currentANCMode
        Section {
            Picker("Mode", selection: Binding<ANCGroup?>(
                get: { current?.group },
                set: { if let g = $0 { buds.selectGroup(g) } }
            )) {
                ForEach(ANCGroup.allCases, id: \.self) { group in
                    Text(group.title).tag(Optional(group))
                }
            }
            .pickerStyle(.segmented)
            .padding(.vertical, 4)

            if current?.group == .noiseCancelling {
                Picker("Strength", selection: Binding<String>(
                    get: { current?.id ?? "" },
                    set: { id in
                        if let mode = profile.modes.first(where: { $0.id == id }) { buds.setANC(mode) }
                    }
                )) {
                    ForEach(profile.modes(in: .noiseCancelling)) { mode in
                        Text(mode.title).tag(mode.id)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.vertical, 4)
            }
        } header: {
            Text("Noise control")
        } footer: {
            footer
        }
    }

    @ViewBuilder private var footer: some View {
        if let raw = buds.ancRawText, buds.currentANCMode == nil {
            Text("The buds report mode \(raw), which isn't in the “\(buds.profile.name)” table. Pick another code table on the Lab tab.")
        } else if buds.state.anc == nil {
            Text("Mode not reported yet.")
        } else if let dynamic = buds.state.ancDynamic, buds.currentANCMode?.group == .noiseCancelling {
            Text("Adaptive level right now: \(buds.profile.mode(matching: dynamic.value)?.title ?? "0x" + Hex.string(dynamic.valueBytes, separator: ""))")
        }
    }
}

// MARK: - Features

struct FeaturesSection: View {
    @EnvironmentObject var buds: BudsSession

    var body: some View {
        let ids = FeatureID.all.filter { buds.state.features[$0] != nil && $0 != FeatureID.findPhone }
        if !ids.isEmpty {
            Section("Features") {
                ForEach(ids, id: \.self) { id in
                    Toggle(isOn: Binding(
                        get: { buds.state.features[id] ?? false },
                        set: { buds.setFeature(id, on: $0) }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(FeatureID.name(id))
                            if let note = FeatureID.note(id) {
                                Text(note).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }
}

struct AboutSection: View {
    @EnvironmentObject var buds: BudsSession

    var body: some View {
        Section("About") {
            LabeledContent("Model", value: buds.knownModel?.name ?? "Unknown model")
            LabeledContent("Product ID", value: buds.state.productID ?? "–")
            LabeledContent("Firmware", value: buds.state.firmwareVersion ?? "–")
        }
    }
}
