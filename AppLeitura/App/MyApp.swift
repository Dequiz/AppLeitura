import SwiftUI
import AuthenticationServices
import CloudKit

@main struct MyApp: App {
    @State private var membership = Membership()
    @State private var ads = AdService()
    @State private var session = AppleSession()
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
                    Group {
                        if session.state == .welcome {
                            LoginView()
                        } else {
                            ContentView(store: store)
                        }
                    }
                        .environment(session)
                        .environment(membership)
                        .environment(ads)
                        .environment(cloud)
                        .task { await membership.observe() }
                        .task(id: phase) {
                            guard phase == .active else { return }
                            await session.refresh()
                            await membership.refresh()
                            while session.state == .offline && !Task.isCancelled {
                                do { try await Task.sleep(for: .seconds(20)) } catch { return }
                                await session.refresh()
                            }
                        }
                        .onChange(of: session.state, initial: true) { _, state in
                            if state != .authenticated { cloud.disconnect() }
                            else if phase == .active { cloud.start(store: store) }
                        }
                        .onChange(of: phase) { _, value in
                            if value == .active && session.state == .authenticated {
                                cloud.start(store: store)
                            } else if value == .background && session.state == .authenticated {
                                cloud.enterBackground(store: store)
                            } else {
                                cloud.pause()
                            }
                        }
                        .onReceive(NotificationCenter.default.publisher(for: ASAuthorizationAppleIDProvider.credentialRevokedNotification)) { _ in
                            guard session.state == .authenticated || session.state == .offline else { return }
                            cloud.disconnect()
                            session.signOut()
                        }
                        .onReceive(NotificationCenter.default.publisher(for: .CKAccountChanged)) { _ in
                            cloud.disconnect()
                            if session.state == .authenticated && phase == .active {
                                cloud.start(store: store)
                            }
                        }
                } else if let failure {
                    ContentUnavailableView("Biblioteca indisponível", systemImage: "exclamationmark.triangle",
                        description: Text("Os dados antigos foram preservados. \(failure)"))
                } else {
                    BookLoading("Preparando biblioteca…", size: 64)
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
