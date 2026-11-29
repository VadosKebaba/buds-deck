// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Vadym (VadosKebaba)

import SwiftUI
import OPOKit

struct ControlsView: View {
    @EnvironmentObject var link: BLETransport

    var body: some View {
        NavigationStack {
            Group {
                if link.isReady {
                    List {
                        GestureSections()
                        CycleSection()
                        FindSection()
                        FitTestSection()
                    }
                } else {
                    NotConnectedView()
                }
            }
            .navigationTitle("Controls")
        }
    }
}

struct GestureSections: View {
    @EnvironmentObject var buds: BudsSession

    var body: some View {
        let slots = buds.state.gestures.filter { $0.gesture != 0 }
        let devices = Array(Set(slots.map(\.device))).sorted()
        if slots.isEmpty {
            Section("Gestures") {
                Text("The buds haven't reported their gesture settings.")
                    .foregroundStyle(.secondary)
            }
        } else {
            ForEach(devices, id: \.self) { device in
                Section {
                    ForEach(slots.filter { $0.device == device }.sorted { $0.gesture < $1.gesture }) { slot in
                        Picker(GestureNames.gesture(slot.gesture, button: slot.button), selection: Binding(
                            get: { slot.action },
                            set: { buds.setGesture(slot, action: $0) }
                        )) {
                            ForEach(GestureNames.options(for: slot), id: \.self) { action in
                                Text(GestureNames.action(action)).tag(action)
                            }
                        }
                    }
                } header: {
                    Text("\(GestureNames.device(device)) earbud gestures")
                } footer: {
                    if device == devices.last {
                        Text("A pinch is a squeeze on the stem. Tap an action to change it; the buds save it immediately.")
                    }
                }
            }
        }
    }
}

struct CycleSection: View {
    @EnvironmentObject var buds: BudsSession

    var body: some View {
        if let mask = buds.state.ancCycleMask {
            let options = buds.profile.cycleOptions
            Section {
                ForEach(options) { option in
                    Toggle(option.title, isOn: Binding(
                        get: { mask & option.bit != 0 },
                        set: { on in
                            let updated = on ? (mask | option.bit) : (mask & ~option.bit)
                            let known = options.reduce(UInt32(0)) { $0 | $1.bit }
                            if (updated & known).nonzeroBitCount >= 2 {
                                buds.setCycle(mask: updated)
                            } else {
                                buds.notice = "The noise-control gesture needs at least two modes to switch between."
                            }
                        }
                    ))
                }
            } header: {
                Text("Noise-control gesture cycles through")
            } footer: {
                Text("Raw mask \(String(format: "0x%X", mask)) · decoded with “\(buds.profile.name)”.")
            }
        }
    }
}

struct FindSection: View {
    @EnvironmentObject var buds: BudsSession
    @State private var ringing = false

    var body: some View {
        Section {
            Button {
                ringing.toggle()
                buds.findBuds(ringing)
            } label: {
                Label(ringing ? "Stop the sound" : "Play a sound on the buds",
                      systemImage: ringing ? "speaker.slash.fill" : "speaker.wave.3.fill")
            }
        } header: {
            Text("Find my earbuds")
        } footer: {
            Text("It's loud. Take the buds out of your ears first.")
        }
    }
}

struct FitTestSection: View {
    @EnvironmentObject var buds: BudsSession

    var body: some View {
        Section {
            Button {
                buds.startFitTest()
            } label: {
                Label("Run ear-tip fit test", systemImage: "ear")
            }
            if let result = buds.state.fitResult {
                LabeledContent("Left", value: result.leftGood ? "Good seal" : "Try another tip size")
                LabeledContent("Right", value: result.rightGood ? "Good seal" : "Try another tip size")
            }
        } header: {
            Text("Fit test")
        } footer: {
            Text("Wear both buds and stay quiet while the test tone plays.")
        }
    }
}
