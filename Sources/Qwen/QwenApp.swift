import SwiftUI

@main
struct QwenApp: App {
    @State private var store = ChatStore()
    @AppStorage(Theme.accentKey) private var accentHex = Theme.defaultAccent
    @AppStorage(Theme.appearanceKey) private var appearance = Appearance.system

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(store)
                .tint(Color(hex: accentHex))
                .preferredColorScheme(appearance.scheme)
        }
    }
}
