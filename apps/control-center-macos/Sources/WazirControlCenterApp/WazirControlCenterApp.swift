import SwiftUI

@main
struct WazirControlCenterApp: App {
    @State private var store = ControlCenterStore()
    
    var body: some Scene {
        WindowGroup("Wazir Fleet Intelligence Studio") {
            ContentView(store: store)
                .preferredColorScheme(.dark)
                .frame(minWidth: 1120, minHeight: 720)
        }
        .commands {
            CommandGroup(after: .toolbar) {
                Button("Command Palette") {
                    store.isCommandPalettePresented.toggle()
                }
                .keyboardShortcut("k", modifiers: .command)
            }
        }
    }
}
