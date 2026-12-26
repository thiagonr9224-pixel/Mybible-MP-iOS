import SwiftUI

@main
struct MyBibleMPApp: App {
    @StateObject private var library = BibleLibraryStore()

    var body: some Scene {
        WindowGroup {
            MainTabView()
                .environmentObject(library)
                .preferredColorScheme(nil)
        }
    }
}
