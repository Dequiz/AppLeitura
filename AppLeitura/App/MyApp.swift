import SwiftUI

@main struct MyApp: App {
    @State private var membership = Membership()
    @State private var ads = AdService()
    @State private var cloud = CloudLibrary()
    @Environment(\.scenePhase) private var phase
    @State private var store: LibraryStore?
    @State private var failure: String?

    var body: some Scene {
        WindowGroup {
            Group {
                if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
                    Color.clear
                } else if let store {
                    ContentView(store: store)
                        .environment(membership)
                        .environment(ads)
                        .environment(cloud)
                        .task { await membership.observe() }
                        .task(id: phase) {
                            if phase == .active { await membership.refresh() }
                        }
                } else if let failure {
                    ContentUnavailableView("Biblioteca indisponível", systemImage: "exclamationmark.triangle",
                        description: Text("Os dados antigos foram preservados. \(failure)"))
                } else {
                    ProgressView("Preparando biblioteca…")
                        .task {
                            guard store == nil else { return }
                            do {
                                let repository = try LibraryStore(container: LibraryStore.container())
                                store = repository
                            } catch { failure = error.localizedDescription }
                        }
                }
            }
        }
    }
}
