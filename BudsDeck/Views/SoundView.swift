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
                if buds.knownModel == nil {
                    Text("Preset names for this model aren't mapped yet, so they're numbered. The buds report preset \(buds.state.eqPreset.map { String($0) } ?? "–").")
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
                Text("Swipe a custom EQ to edit or delete it. Editing applies it to the buds.")
            }
        }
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
                    Button("Flatten all bands") {
                        for i in eq.bands.indices { eq.bands[i].gain = 0 }
                        if !isNew { apply() }
                    }
                    if !isNew {
                        Toggle("Send each slider change", isOn: $livePreview)
                    }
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
