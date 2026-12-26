import SwiftUI

@main
struct MyBibleMPApp: App {
    @StateObject private var library = BibleLibraryStore()

    @StateObject private var themes = ThemeStore()
    @StateObject private var telegram = TelegramSync()

    var body: some Scene {
        WindowGroup {
            MainTabView()
                .environmentObject(library)
                .environmentObject(themes)
                .environmentObject(telegram)
                .preferredColorScheme(themes.preferredScheme)
        }
    }
}
