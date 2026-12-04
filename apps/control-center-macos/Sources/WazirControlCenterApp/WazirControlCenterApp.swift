import SwiftUI

@main
struct WazirControlCenterApp: App {
    @State private var store = ControlCenterStore()
    @AppStorage("studioColorScheme") private var colorSchemePref: String = "dark"

    private var resolvedColorScheme: ColorScheme? {
        switch colorSchemePref {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }

    var body: some Scene {
        WindowGroup("Wazir Fleet Intelligence Studio") {
            ContentView(store: store)
                .preferredColorScheme(resolvedColorScheme)
                .frame(minWidth: 1120, minHeight: 720)
        }
        .defaultSize(width: 1400, height: 880)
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
