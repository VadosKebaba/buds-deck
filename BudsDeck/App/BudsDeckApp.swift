// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Vadym (VadosKebaba)

import SwiftUI

enum AppInfo {
    /// Keep in step with MARKETING_VERSION in project.yml (shown in Lab so updates are easy to confirm).
    static let version = "0.2.1"
}

final class AppModel: ObservableObject {
    let logs: LogStore
    let transport: BLETransport
    let session: BudsSession

    init() {
        let logs = LogStore()
        let transport = BLETransport()
        self.logs = logs
        self.transport = transport
        self.session = BudsSession(transport: transport, logs: logs)
    }
}

@main
struct BudsDeckApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model.transport)
                .environmentObject(model.session)
                .environmentObject(model.logs)
        }
    }
}

struct RootView: View {
    @EnvironmentObject var buds: BudsSession

    var body: some View {
        TabView {
            HomeView()
                .tabItem { Label("Buds", systemImage: "earbuds") }
            SoundView()
                .tabItem { Label("Sound", systemImage: "slider.vertical.3") }
            ControlsView()
                .tabItem { Label("Controls", systemImage: "hand.tap") }
            LabView()
                .tabItem { Label("Lab", systemImage: "wrench.and.screwdriver") }
        }
        .alert("Earbuds", isPresented: Binding(
            get: { buds.notice != nil },
            set: { if !$0 { buds.notice = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(buds.notice ?? "")
        }
    }
}

struct NotConnectedView: View {
    var body: some View {
        ContentUnavailableView(
            "Not connected",
            systemImage: "earbuds",
            description: Text("Connect your earbuds on the Buds tab first.")
        )
    }
}
