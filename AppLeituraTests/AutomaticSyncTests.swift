import XCTest
import CloudKit
import SwiftData
@testable import AppLeitura

@MainActor private final class TestCloud: CloudBackend {
    var owner = "test-account"
    var offline = false
    var conflict = false
    var writes = 0
    var uploads = 0
    var downloads = 0
    var records = [String: ReadingSnapshot]()
    var file: URL?

    var profile = ReaderProfile()
    func reconcileProfile(_ local: ReaderProfile) async throws -> ReaderProfile {
        profile = profile.merging(local)
        return profile
    }

    func accountID() async throws -> String {
        if offline { throw CKError(.networkUnavailable) }
        return owner
    }

    func catalog() async throws -> [CloudBook] {
        records.keys.map { CloudBook(id: $0, title: "Exemplo", tag: String(writes)) }
    }

    func fetch(_ digest: String, includeFile: Bool) async throws -> CloudCopy? {
        guard let state = records[digest] else { return nil }
        if includeFile { downloads += 1 }
        return CloudCopy(state: state, record: nil, file: includeFile ? file : nil)
    }

    func save(_ state: ReadingSnapshot, book: Book, digest: String, previous: CloudCopy?) async throws -> CloudBook {
        if conflict {
            conflict = false
            records[digest]?.status = "Finalizado"
            records[digest]?.statusChanged = .now.addingTimeInterval(10)
            throw CKError(.serverRecordChanged)
        }
        if previous == nil { uploads += 1 }
        writes += 1
        let encoded = try JSONEncoder().encode(state)
        records[digest] = try JSONDecoder().decode(ReadingSnapshot.self, from: encoded)
        return CloudBook(id: digest, title: book.title, tag: String(writes))
    }

    func remove(_ digest: String) async throws { records[digest] = nil }
}

@MainActor final class AutomaticSyncTests: XCTestCase {
    private let location = #"{"href":"c1.xhtml","type":"application/xhtml+xml","locations":{"position":2,"totalProgression":0.33}}"#

    func testTwoDevicesOfflineEditsConflictAndDeletion() async throws {
        let backend = TestCloud()
        let file = try XCTUnwrap(Bundle.main.url(forResource: "Exemplo", withExtension: "epub"))
        backend.file = file
        let names = [UUID().uuidString, UUID().uuidString]
        let defaults = names.map { UserDefaults(suiteName: $0)! }
        defer { for i in names.indices { defaults[i].removePersistentDomain(forName: names[i]) } }
        let a = try LibraryStore(container: LibraryStore.container(memory: true), defaults: defaults[0])
        let b = try LibraryStore(container: LibraryStore.container(memory: true), defaults: defaults[1])
        defer {
            for book in a.books + b.books { try? FileManager.default.removeItem(at: book.file) }
        }
        let phone = CloudLibrary(backend: backend, defaults: defaults[0])
        let tablet = CloudLibrary(backend: backend, defaults: defaults[1])
        await phone.connect()
        await tablet.connect()
        _ = try await EPUBReader().importBook(from: file, library: [], save: a.update)
        let row = try XCTUnwrap(a.volumes.first)
        let digest = try XCTUnwrap(row.digest)
        a.activeReaders.insert(row.id)
        row.locator = location
        row.positionChanged = .now
        try a.save()
        a.editProfile { $0.name = "Ana"; $0.goal = 43 }
        phone.start(store: a)
        for _ in 0..<100 {
            if phone.lastSync != nil { break }
            try await Task.sleep(for: .milliseconds(30))
        }
        phone.pause()
        XCTAssertEqual(backend.uploads, 1)
        await tablet.run(.reconcile, store: b)
        XCTAssertEqual(b.profile.name, "Ana")
        XCTAssertEqual(b.profile.goal, 43)
        let copy = try XCTUnwrap(b.volumes.first)
        XCTAssertNotEqual(copy.id, row.id)
        XCTAssertEqual(copy.progress, 0.33, accuracy: 0.001)
        XCTAssertEqual(try Data(contentsOf: copy.book.file), try Data(contentsOf: file))

        backend.offline = true
        let mark = Passage(bookID: copy.id, location: location, chapter: "Dois",
                           quote: "Teste", color: "Verde", note: "Offline")
        try b.add(mark)
        let period = ReadingPeriod(bookID: row.id, start: .now, progress: 0.33)
        period.seconds = 77
        try a.add(period)
        await tablet.run(.reconcile, store: b)
        XCTAssertNotNil(tablet.message)
        XCTAssertTrue(backend.records[digest]?.marks.isEmpty == true)
        backend.offline = false
        let resumed = CloudLibrary(backend: backend, defaults: defaults[1])
        await resumed.connect()
        backend.conflict = true
        await resumed.run(.reconcile, store: b)
        XCTAssertEqual(copy.status, "Finalizado")
        await phone.run(.reconcile, store: a)
        XCTAssertTrue(a.passages.isEmpty)
        XCTAssertEqual(backend.records[digest]?.sessions.count, 1)
        a.activeReaders.remove(row.id)
        await phone.run(.reconcile, store: a)
        XCTAssertEqual(a.passages.first?.note, "Offline")
        await resumed.run(.reconcile, store: b)
        XCTAssertEqual(b.periods.map(\.seconds), [77])
        let writes = backend.writes
        await resumed.run(.reconcile, store: b)
        XCTAssertEqual(backend.writes, writes)
        XCTAssertEqual(backend.downloads, 1)
        XCTAssertEqual(backend.uploads, 1)

        try b.remove(mark)
        await resumed.run(.reconcile, store: b)
        await phone.run(.reconcile, store: a)
        XCTAssertTrue(a.passages.isEmpty)
        try await b.delete(copy)
        await resumed.run(.reconcile, store: b)
        XCTAssertTrue(b.volumes.isEmpty)
        XCTAssertNotNil(backend.records[digest])
        await resumed.run(.remove(digest), store: b)
        await phone.run(.reconcile, store: a)
        XCTAssertTrue(backend.records.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: row.book.file.path))
    }

    func testAccountChangePausesAutomaticSharing() async throws {
        let name = UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let backend = TestCloud()
        let cloud = CloudLibrary(backend: backend, defaults: defaults)
        await cloud.connect()
        XCTAssertTrue(cloud.automatic)
        cloud.disconnect()
        backend.owner = "another-account"
        await cloud.connect()
        XCTAssertFalse(cloud.automatic)
        let restarted = CloudLibrary(backend: backend, defaults: defaults)
        XCTAssertFalse(restarted.automatic)
    }
}
