import XCTest
import ReadiumShared
import SwiftData
@testable import AppLeitura

@MainActor
final class LibraryTests: XCTestCase {
    let location = #"{"href":"c1.xhtml","type":"application/xhtml+xml","locations":{"position":2,"totalProgression":0.33}}"#

    func testRestartAndRemovalDoNotRepeatMigration() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // O sistema limpa tmp após o SQLite liberar os arquivos auxiliares.
        let url = folder.appending(path: "test.store")
        let id = UUID()
        let defaults = UserDefaults(suiteName: id.uuidString)!
        defer { defaults.removePersistentDomain(forName: id.uuidString) }
        let data = Data("[{\"id\":\"\(id)\",\"title\":\"Antigo\"}]".utf8)
        defaults.set(data, forKey: "library")
        defaults.set(location, forKey: "position.\(id)")
        func restart() throws -> LibraryStore {
            try LibraryStore(container: LibraryStore.container(url: url), defaults: defaults)
        }
        do {
            let store = try restart()
            XCTAssertEqual(store.books.map(\.id), [id])
            XCTAssertEqual(store.volume(id)?.locator, location)
            store.volume(id)?.status = "Finalizado"
            try store.save()
        }
        do {
            let store = try restart()
            let row = try XCTUnwrap(store.volume(id))
            XCTAssertEqual(row.status, "Finalizado")
            XCTAssertEqual(row.progress, 0.33, accuracy: 0.001)
            try await store.delete(row)
        }
        let finalStore = try restart()
        XCTAssertTrue(finalStore.books.isEmpty)
        XCTAssertEqual(defaults.data(forKey: "library"), data)
        XCTAssertEqual(defaults.string(forKey: "position.\(id)"), location)
    }

    func testInvalidIndexAndLocatorAllowRetry() throws {
        let id = UUID()
        let defaults = UserDefaults(suiteName: id.uuidString)!
        defer { defaults.removePersistentDomain(forName: id.uuidString) }
        let container = try LibraryStore.container(memory: true)
        defaults.set(Data("bad".utf8), forKey: "library")
        XCTAssertThrowsError(try LibraryStore(container: container, defaults: defaults))
        let book = Book(id: id, title: "Teste")
        defaults.set(try JSONEncoder().encode([book]), forKey: "library")
        defaults.set("bad", forKey: book.positionKey)
        XCTAssertThrowsError(try LibraryStore(container: container, defaults: defaults))
        defaults.set(location, forKey: book.positionKey)
        let store = try LibraryStore(container: container, defaults: defaults)
        XCTAssertEqual(store.books, [book])
    }

    func testTwoBooksAndClock() async throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let store = try LibraryStore(container: LibraryStore.container(memory: true), defaults: defaults)
        let a = Book(id: UUID(), title: "A")
        let b = Book(id: UUID(), title: "B")
        try store.update([a,b])
        let row = try XCTUnwrap(store.volume(a.id))
        for book in [a,b] {
            try store.add(Passage(bookID: book.id, location: location, chapter: book.title,
                                  quote: book.id == a.id ? "texto" : nil, color: "Verde", note: "nota"))
        }
        let clock = ReadingClock()
        let start = Calendar.current.startOfDay(for: .now).addingTimeInterval(-30)
        clock.resume(at: start, progress: 0)
        try clock.tick(at: start.addingTimeInterval(200), row: row, store: store)
        clock.pause()
        try clock.tick(at: start.addingTimeInterval(300), row: row, store: store)
        XCTAssertEqual(store.periods.map(\.seconds), [90,30])
        store.activeReaders.insert(a.id)
        do { try await store.delete(row); XCTFail("Livro em uso") } catch {}
        XCTAssertEqual(store.books.count, 2)
        store.activeReaders.remove(a.id)
        try await store.delete(row)
        XCTAssertEqual(store.passages.map(\.bookID), [b.id])
        XCTAssertTrue(store.periods.isEmpty)
    }

    func testInvalidImportKeepsLibraryAndFiles() async throws {
        let source = URL.temporaryDirectory.appending(path: "\(UUID()).epub")
        let bytes = Data("Arquivo inválido".utf8)
        try bytes.write(to: source)
        defer { try? FileManager.default.removeItem(at: source) }
        let directory = URL.applicationSupportDirectory.appending(path: "Books")
        func files() -> Set<String> {
            Set((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
        }
        let before = files()
        do {
            _ = try await EPUBReader().importBook(from: source, library: []) { _ in
                XCTFail("Índice alterado")
            }
            XCTFail("Arquivo inválido aceito")
        } catch LibraryError.invalidEPUB {}
        XCTAssertEqual(files(), before)
        XCTAssertEqual(try Data(contentsOf: source), bytes)
    }

    func testImportDuplicateAndDelete() async throws {
        let store = try LibraryStore(container: LibraryStore.container(memory: true),
                                     defaults: UserDefaults(suiteName: UUID().uuidString)!)
        let reader = EPUBReader()
        let file = try XCTUnwrap(Bundle.main.url(forResource: "Exemplo", withExtension: "epub"))
        let original = try Data(contentsOf: file)
        let result = try await reader.importBook(from: file, library: [], save: store.update)
        guard case .added(let loaded) = result else { return XCTFail("Importação") }
        let id = loaded.book.id
        let row = try XCTUnwrap(store.volume(id))
        let reading = try await reader.open(loaded.book, position: location)
        XCTAssertEqual(reading.id, id)
        let toc = try await reading.navigator.publication.tableOfContents().get()
        XCTAssertEqual(toc.count, 3)
        let duplicate = try await reader.importBook(from: file, library: store.books, save: store.update)
        guard case .duplicate(let existing) = duplicate else { return XCTFail("Duplicata") }
        XCTAssertEqual(existing.id, id)
        XCTAssertEqual(store.books.count, 1)
        try await store.delete(row)
        XCTAssertFalse(FileManager.default.fileExists(atPath: loaded.book.file.path))
        XCTAssertEqual(try Data(contentsOf: file), original)
    }
    func testBookmarkIgnoresJSONKeyOrder() throws {
        let mark = Passage(bookID: UUID(), location: location, chapter: "Um",
                           quote: nil, color: "Amarelo", note: "")
        let reordered = #"{"locations":{"totalProgression":0.33,"position":2},"type":"application/xhtml+xml","href":"c1.xhtml"}"#
        let locator = try Locator(jsonString: reordered)
        XCTAssertTrue(mark.isBookmark(at: locator))
        mark.quote = "Trecho"
        XCTAssertFalse(mark.isBookmark(at: locator))
    }

    func testMarksAndPendingDeletionAcrossContexts() async throws {
        let book = Book(id: UUID(), title: "Anotações")
        let container = try LibraryStore.container(memory: true)
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let store = try LibraryStore(container: container, defaults: defaults)
        try store.update([book])
        for quote in [nil, "Trecho"] {
            try store.add(Passage(bookID: book.id, location: location, chapter: "Um",
                                  quote: quote, color: "Verde", note: ""))
        }
        let highlight = try XCTUnwrap(store.passages.first { $0.quote != nil })
        highlight.note = "Nota"
        highlight.color = "Rosa"
        try store.save()
        let next = try LibraryStore(container: container, defaults: defaults)
        let saved = try XCTUnwrap(next.passages.first { $0.quote == "Trecho" })
        XCTAssertEqual(saved.note, "Nota")
        XCTAssertEqual(saved.color, "Rosa")
        XCTAssertEqual(saved.location, location)
        try next.remove(saved)
        let row = try XCTUnwrap(next.volume(book.id))
        row.pendingRemoval = true
        try next.save()
        let restarted = try LibraryStore(container: container, defaults: defaults)
        XCTAssertEqual(restarted.passages.count, 1)
        XCTAssertNil(restarted.passages.first?.quote)
        let pending = try XCTUnwrap(restarted.volume(book.id))
        XCTAssertTrue(pending.pendingRemoval)
        try await restarted.delete(pending)
        XCTAssertTrue(restarted.books.isEmpty)
        XCTAssertTrue(restarted.passages.isEmpty)
    }

    func testMigrationInterruptedBeforeReceipt() throws {
        let container = try LibraryStore.container(memory: true)
        let book = Book(id: UUID(), title: "Original", authors: ["Ana"], sha256: "abc")
        let defaults = UserDefaults(suiteName: book.id.uuidString)!
        defer { defaults.removePersistentDomain(forName: book.id.uuidString) }
        let context = ModelContext(container)
        context.insert(Volume(book))
        try context.save()
        for invalid in [[book, book], [Book(id: book.id, title: "Outro")]] {
            defaults.set(try JSONEncoder().encode(invalid), forKey: "library")
            XCTAssertThrowsError(try LibraryStore(container: container, defaults: defaults))
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<LibraryV1.MigrationReceipt>()), 0)
        }
        defaults.set(try JSONEncoder().encode([book]), forKey: "library")
        let store = try LibraryStore(container: container, defaults: defaults)
        XCTAssertEqual(store.books, [book])
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<LibraryV1.MigrationReceipt>()), 1)
    }
}
