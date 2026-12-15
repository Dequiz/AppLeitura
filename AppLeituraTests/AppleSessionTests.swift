import AuthenticationServices
import XCTest
@testable import AppLeitura

@MainActor final class AppleSessionTests: XCTestCase {
    func testGuestCanSignInAndSignOut() async {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var key: String?
        func makeSession() -> AppleSession {
            AppleSession(defaults: defaults, read: { key }, write: { key = $0 },
                         check: { _ in .authorized })
        }
        let guest = makeSession()
        XCTAssertEqual(guest.state, .welcome)
        guest.continueLocally()
        let session = makeSession()
        XCTAssertEqual(session.state, .guest)
        session.accept("test-user")
        XCTAssertEqual(key, "test-user")
        let restored = makeSession()
        XCTAssertEqual(restored.state, .offline)
        await restored.refresh()
        XCTAssertEqual(restored.state, .authenticated)
        restored.signOut()
        XCTAssertNil(key)
        XCTAssertEqual(makeSession().state, .welcome)
    }

    func testOfflineAndRevoked() async {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var key: String?
        var online = false
        let session = AppleSession(defaults: defaults, read: { key }, write: { key = $0 }) { _ in
            if !online { throw URLError(.notConnectedToInternet) }
            return .revoked
        }
        session.accept("test-user")
        await session.refresh()
        XCTAssertEqual(session.state, .offline)
        XCTAssertEqual(key, "test-user")
        online = true
        await session.refresh()
        XCTAssertEqual(session.state, .welcome)
        XCTAssertNil(key)
    }

    func testFailedStorageDoesNotStartSession() {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let session = AppleSession(defaults: defaults, read: { nil }, write: { _ in throw CocoaError(.fileWriteUnknown) })
        session.accept("test-user")
        XCTAssertEqual(session.state, .welcome)
        XCTAssertNotNil(session.error)
    }

    func testDisconnectedCloudDoesNotSync() async throws {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = try LibraryStore(container: LibraryStore.container(memory: true), defaults: defaults)
        let cloud = CloudLibrary()
        cloud.disconnect()
        await cloud.run(.list, store: store)
        XCTAssertFalse(cloud.connected)
        XCTAssertFalse(cloud.busy)
        XCTAssertTrue(cloud.catalog.isEmpty)
        XCTAssertNil(cloud.message)
    }
}
