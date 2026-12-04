import SwiftUI

@main
struct WazirControlCenterApp: App {
    @State private var store = ControlCenterStore()

    var body: some Scene {
        WindowGroup("Wazir Control Center") {
            ContentView(store: store)
                .frame(minWidth: 980, minHeight: 640)
                .task {
                    await store.start()
                }
        }
        .defaultSize(width: 1180, height: 760)

        MenuBarExtra("Wazir", systemImage: "cpu") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Wazir Control Center")
                    .font(.headline)
                Text("State: \(store.connectionState.label)")
                    .font(.caption)
                Text(store.apiBaseURL)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                if let ov = store.overview {
                    Text("Machines: \(ov.machines.online)/\(ov.machines.total) · Models: \(ov.models.total) · Runs: \(ov.runs.total)")
                        .font(.caption)
                }
                Divider()
                Button("Refresh Now") { store.retry() }
                Button("Quit") { NSApplication.shared.terminate(nil) }
            }
            .padding(12)
            .frame(width: 280)
        }
        .menuBarExtraStyle(.window)
    }
}
