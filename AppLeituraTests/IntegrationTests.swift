import XCTest
import SwiftData
import ReadiumShared
@testable import AppLeitura

@MainActor final class IntegrationTests: XCTestCase {
    let end = #"{"href":"c2.xhtml","type":"application/xhtml+xml","locations":{"position":3,"totalProgression":0.6637}}"#

    func testLastPageAndReturnToPreviousPage() throws {
        let row = Volume(Book(id: UUID(), title: "Fim"))
        row.locator = end
        XCTAssertEqual(row.progress, 0.6637, accuracy: 0.0001)
        XCTAssertFalse(ReadingProgress.atEnd(lastVisible: "c1", lastChapter: "c2", upperBound: 1))
        XCTAssertFalse(ReadingProgress.atEnd(lastVisible: "c2", lastChapter: "c2", upperBound: 0.98))
        row.reachedEnd = ReadingProgress.atEnd(lastVisible: "c2", lastChapter: "c2", upperBound: 1)
        XCTAssertEqual(row.progress, 1)
        XCTAssertEqual(row.locator, end)
        row.reachedEnd = false
        XCTAssertEqual(row.progress, 0.6637, accuracy: 0.0001)
    }

    func testSwiftDataV1ToV2() throws {
        let id = UUID()
        let url = URL.temporaryDirectory.appending(path: "\(id).store")
        do {
            let old = Schema(versionedSchema: LibraryV1.self)
            let container = try ModelContainer(for: old, configurations: [
                ModelConfiguration(schema: old, url: url, cloudKitDatabase: .none)
            ])
            let context = ModelContext(container)
            let row = LibraryV1.Volume(Book(id: id, title: "Antigo"))
            row.locator = end
            context.insert(row)
            context.insert(LibraryV1.MigrationReceipt(count: 1))
            context.insert(LibraryV1.Passage(bookID: id, location: end, chapter: "Fim",
                quote: "teste", color: "Verde", note: "Preservar"))
            context.insert(LibraryV1.ReadingPeriod(bookID: id, start: .now, progress: 0.6))
            try context.save()
        }
        let defaults = UserDefaults(suiteName: id.uuidString)!
        do {
            let store = try LibraryStore(container: LibraryStore.container(url: url), defaults: defaults)
            let row = try XCTUnwrap(store.volume(id))
            XCTAssertEqual(row.locator, end)
            XCTAssertEqual(store.passages.first?.note, "Preservar")
            XCTAssertEqual(store.periods.count, 1)
            row.reachedEnd = true
            try store.save()
        }
        let next = try LibraryStore(container: LibraryStore.container(url: url), defaults: defaults)
        XCTAssertEqual(next.volume(id)?.progress, 1)
        XCTAssertEqual(next.volume(id)?.locator, end)
    }

    func testOfflineMergeAndDeletionAcrossDevices() throws {
        func device() throws -> LibraryStore {
            let store = try LibraryStore(container: LibraryStore.container(memory: true),
                                         defaults: UserDefaults(suiteName: UUID().uuidString)!)
            try store.update([Book(id: UUID(), title: "Exemplo", sha256: "mesmo")])
            return store
        }
        let a = try device(), b = try device()
        let first = try XCTUnwrap(a.volumes.first), second = try XCTUnwrap(b.volumes.first)
        first.locator = end
        first.reachedEnd = true
        first.positionChanged = .now
        let mark = Passage(bookID: first.id, location: end, chapter: "Fim", quote: "a", color: "Rosa", note: "a")
        try a.add(mark)
        let period = ReadingPeriod(bookID: first.id, start: .now, progress: 0.6)
        period.seconds = 180
        try a.add(period)
        let bytes = try JSONEncoder().encode(a.snapshot(first))
        let snapshot = try JSONDecoder().decode(ReadingSnapshot.self, from: bytes)
        try b.apply(snapshot, to: second)
        try b.apply(snapshot, to: second)
        XCTAssertEqual(second.progress, 1)
        XCTAssertEqual(b.passages.count, 1)
        XCTAssertEqual(b.periods.count, 1)
        XCTAssertEqual(b.passages.first?.bookID, second.id)
        let copied = try XCTUnwrap(b.passages.first)
        copied.note = "editada"
        copied.modified = .now.addingTimeInterval(1)
        try a.apply(b.snapshot(second), to: first)
        XCTAssertEqual(mark.note, "editada")
        try b.remove(copied)
        try a.apply(b.snapshot(second), to: first)
        try a.apply(snapshot, to: first)
        XCTAssertTrue(a.passages.isEmpty)
        XCTAssertEqual(ReadingStats(days: 7, periods: a.periods).minutes, 3)
    }

    func testSubscriptionAccess() {
        for id in Membership.plans {
            XCTAssertTrue(Membership.grantsAccess(id, revoked: nil, upgraded: false))
            XCTAssertFalse(Membership.grantsAccess(id, revoked: .now, upgraded: false))
            XCTAssertFalse(Membership.grantsAccess(id, revoked: nil, upgraded: true))
        }
        XCTAssertFalse(Membership.grantsAccess("outro", revoked: nil, upgraded: false))
    }
}
