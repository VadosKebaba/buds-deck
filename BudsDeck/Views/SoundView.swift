// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Vadym (VadosKebaba)

import SwiftUI
import OPOKit

struct SoundView: View {
    @EnvironmentObject var link: BLETransport
    @EnvironmentObject var buds: BudsSession
    @State private var editing: EditTarget?
    @State private var deleting: CustomEQ?

    struct EditTarget: Identifiable {
        let eq: CustomEQ
        let isNew: Bool
        var id: String { "\(eq.id)-\(isNew)" }
    }

    var body: some View {
        NavigationStack {
            Group {
                if link.isReady { content } else { NotConnectedView() }
            }
            .navigationTitle("Sound")
            .sheet(item: $editing) { target in
                EQEditor(eq: target.eq, isNew: target.isNew)
                    .environmentObject(buds)
            }
            .confirmationDialog("Delete this EQ?", isPresented: Binding(
                get: { deleting != nil },
                set: { if !$0 { deleting = nil } }
            ), titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    if let eq = deleting { buds.writeCustomEQ(eq, action: .delete) }
                    deleting = nil
                }
            }
        }
    }

    private var content: some View {
        List {
            Section {
                ForEach(buds.presets) { preset in
                    Button {
                        buds.selectEQPreset(preset.id)
                    } label: {
                        CheckRow(title: preset.name, checked: buds.state.eqPreset == preset.id)
                    }
                    .foregroundStyle(.primary)
                }
            } header: {
                Text("Presets")
            } footer: {
                if buds.presetsAreGeneric {
                    Text("The buds don't send preset names, so they're numbered. The differences are subtle; for a clear change make a custom EQ below.")
                }
            }

            Section {
                ForEach(buds.state.customEQs) { eq in
                    Button {
                        buds.selectEQPreset(eq.id)
                    } label: {
                        CheckRow(title: eq.name.isEmpty ? "Custom \(eq.id)" : eq.name,
                                 subtitle: eq.bands.map { "\($0.gain > 0 ? "+" : "")\($0.gain)" }.joined(separator: " "),
                                 checked: eq.selected || buds.state.eqPreset == eq.id)
                    }
                    .foregroundStyle(.primary)
                    .swipeActions {
                        Button("Delete", role: .destructive) { deleting = eq }
                        Button("Edit") { editing = EditTarget(eq: eq, isNew: false) }.tint(.blue)
                    }
                    .contextMenu {
                        Button("Edit") { editing = EditTarget(eq: eq, isNew: false) }
                        Button("Delete", role: .destructive) { deleting = eq }
                    }
                }
                Button {
                    editing = EditTarget(eq: buds.newCustomEQTemplate(), isNew: true)
                } label: {
                    Label("New custom EQ", systemImage: "plus")
                }
            } header: {
                Text("Custom EQ")
            } footer: {
                Text("The numbers are each band's gain in dB; all zeros means flat, so it sounds like no EQ. Swipe an EQ to edit or delete it. Editing applies it.")
            }
        }
    }
}

/// Starting points for a custom EQ, defined by frequency so they fit any band layout.
struct EQShape: Identifiable {
    let name: String
    /// Gains for bands up to 100 Hz, 300 Hz, 1.5 kHz, 5 kHz, 10 kHz, and above.
    let gains: [Int]
    var id: String { name }

    private static let limits = [100, 300, 1500, 5000, 10000]

    func gain(_ frequency: Int) -> Int {
        let index = Self.limits.firstIndex { frequency <= $0 } ?? Self.limits.count
        return gains[min(index, gains.count - 1)]
    }

    static var all: [EQShape] {
        [
            EQShape(name: "Flat", gains: [0, 0, 0, 0, 0, 0]),
            EQShape(name: "Bass boost", gains: [6, 4, 1, 0, 0, 0]),
            EQShape(name: "Vocals", gains: [-2, -1, 2, 3, 2, 0]),
            EQShape(name: "Treble", gains: [0, 0, 0, 2, 4, 5]),
            EQShape(name: "V-shape", gains: [5, 2, -1, -1, 2, 4]),
            EQShape(name: "Podcast", gains: [-4, -1, 2, 3, 1, -2]),
        ]
    }
}

struct CheckRow: View {
    let title: String
    var subtitle: String? = nil
    let checked: Bool

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let subtitle {
                    Text(subtitle).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if checked {
                Image(systemName: "checkmark").foregroundStyle(Color.accentColor).fontWeight(.semibold)
            }
        }
        .contentShape(Rectangle())
    }
}

struct EQEditor: View {
    @EnvironmentObject var buds: BudsSession
    @Environment(\.dismiss) private var dismiss
    @State private var eq: CustomEQ
    @State private var livePreview: Bool
    private let isNew: Bool

    init(eq: CustomEQ, isNew: Bool) {
        _eq = State(initialValue: eq)
        _livePreview = State(initialValue: !isNew)
        self.isNew = isNew
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("Name", text: $eq.name)
                        .textInputAutocapitalization(.words)
                }

                Section {
                    ForEach(eq.bands.indices, id: \.self) { i in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(Self.frequencyLabel(eq.bands[i].frequency))
                                Spacer()
                                Text(Self.gainLabel(eq.bands[i].gain))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                            Slider(
                                value: Binding(
                                    get: { Double(eq.bands[i].gain) },
                                    set: { eq.bands[i].gain = Int($0.rounded()) }
                                ),
                                in: Double(eq.minGain)...Double(max(eq.maxGain, eq.minGain + 1)),
                                step: 1,
                                onEditingChanged: { editing in
                                    if !editing && livePreview && !isNew { apply() }
                                }
                            )
                        }
                    }
                } header: {
                    Text("Bands (\(eq.minGain) to +\(eq.maxGain) dB)")
                } footer: {
                    Text(isNew ? "Tap Add to save this EQ to the buds." : "Each change is sent to the buds when you let go of a slider.")
                }

                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(EQShape.all) { shape in
                                Button(shape.name) { use(shape) }
                                    .buttonStyle(.bordered)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    if !isNew {
                        Toggle("Send each slider change", isOn: $livePreview)
                    }
                } header: {
                    Text("Quick shapes")
                }
            }
            .navigationTitle(isNew ? "New EQ" : "Edit EQ")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isNew ? "Add" : "Apply") {
                        apply()
                        dismiss()
                    }
                    .disabled(eq.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func apply() {
        buds.writeCustomEQ(eq, action: isNew ? .add : .modify)
    }

    private func use(_ shape: EQShape) {
        for i in eq.bands.indices {
            let gain = shape.gain(eq.bands[i].frequency)
            eq.bands[i].gain = min(max(gain, eq.minGain), eq.maxGain)
        }
        if !isNew { apply() }
    }

    static func frequencyLabel(_ hz: Int) -> String {
        if hz >= 1000 {
            let k = Double(hz) / 1000
            return k == k.rounded() ? "\(Int(k)) kHz" : String(format: "%.1f kHz", k)
        }
        return "\(hz) Hz"
    }

    static func gainLabel(_ db: Int) -> String {
        db > 0 ? "+\(db) dB" : "\(db) dB"
    }
}
