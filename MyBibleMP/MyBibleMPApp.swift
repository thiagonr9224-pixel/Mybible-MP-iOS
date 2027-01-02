import SwiftUI

@main
struct MyBibleMPApp: App {
    @StateObject private var library = BibleLibraryStore()

    @StateObject private var themes = ThemeStore()
    @StateObject private var telegram = TelegramSync()
    @StateObject private var userData = UserDataStore()

    var body: some Scene {
        WindowGroup {
            MainTabView()
                .environmentObject(library)
                .environmentObject(themes)
                .environmentObject(telegram)
                .environmentObject(userData)
                .preferredColorScheme(themes.preferredScheme)
        }
    }
}
