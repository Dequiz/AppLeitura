import Foundation
import SwiftData
import Observation
import ReadiumShared

typealias Volume = LibraryV2.Volume
typealias Passage = LibraryV2.Passage
typealias ReadingPeriod = LibraryV2.ReadingPeriod

@MainActor @Observable final class LibraryStore {
    let context: ModelContext
    private(set) var volumes: [Volume] = []
    private(set) var passages: [Passage] = []
    private(set) var periods: [ReadingPeriod] = []
    var books: [Book] { volumes.map(\.book) }
    private let defaults: UserDefaults
    private(set) var profile: ReaderProfile

    func editProfile(_ update: (inout ReaderProfile) -> Void) {
        var next = profile
        update(&next)
        if next.photo != profile.photo { next.photoChanged = .now }
        if next.name != profile.name || next.goal != profile.goal { next.changed = .now }
        if next.clubCode != profile.clubCode || next.membership != profile.membership { next.clubChanged = .now }
        guard next != profile else { return }
        applyProfile(next)
        revision &+= 1
    }

    func applyProfile(_ remote: ReaderProfile) {
        let next = profile.merging(remote)
        guard profile != next, let data = try? JSONEncoder().encode(next) else { return }
        defaults.set(data, forKey: "reader.profile")
        defaults.set(next.goal, forKey: "goalMinutes")
        profile = next
    }

    private(set) var revision = 0
    var importing = false
    var activeReaders: Set<UUID> = [] {
        didSet { if !oldValue.isSubset(of: activeReaders) { revision &+= 1 } }
    }

    func excluded(_ digest: String) -> Bool {
        defaults.bool(forKey: "library.removed." + digest)
    }

    func allowDownload(_ digest: String) {
        defaults.removeObject(forKey: "library.removed." + digest)
    }

    static func container(memory: Bool = false, url: URL? = nil) throws -> ModelContainer {
        let schema = Schema(versionedSchema: LibraryV2.self)
        let config = url.map { ModelConfiguration(schema: schema, url: $0, cloudKitDatabase: .none) }
            ?? ModelConfiguration(schema: schema, isStoredInMemoryOnly: memory, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, migrationPlan: LibraryMigration.self, configurations: [config])
    }

    init(container: ModelContainer, defaults: UserDefaults = .standard) throws {
        self.defaults = defaults
        self.profile = ReaderProfile.load(defaults)
        context = ModelContext(container)
        context.autosaveEnabled = false
        try migrate(defaults)
        try reload()
    }

    func reload() throws {
        volumes = try context.fetch(FetchDescriptor<Volume>(sortBy: [SortDescriptor(\.added, order: .reverse)]))
        passages = try context.fetch(FetchDescriptor<Passage>(sortBy: [SortDescriptor(\.date, order: .reverse)]))
        periods = try context.fetch(FetchDescriptor<ReadingPeriod>(sortBy: [SortDescriptor(\.start, order: .reverse)]))
    }

    private func migrate(_ defaults: UserDefaults) throws {
        guard try context.fetchCount(FetchDescriptor<LibraryV2.MigrationReceipt>()) == 0 else { return }
        let raw = defaults.object(forKey: "library")
        guard raw == nil || raw is Data else { throw CocoaError(.fileReadCorruptFile) }
        let legacy = try (raw as? Data).map { try JSONDecoder().decode([Book].self, from: $0) } ?? []
        guard Set(legacy.map(\.id)).count == legacy.count else { throw LibraryError.changedIndex }
        var positions = [UUID: String]()
        for book in legacy {
            if let value = defaults.object(forKey: book.positionKey) {
                guard let json = value as? String else { throw CocoaError(.fileReadCorruptFile) }
                _ = try Locator(jsonString: json)
                positions[book.id] = json
            }
        }
        // Se o processo parou entre o primeiro save e o recibo, valide o lote existente.
        if try context.fetchCount(FetchDescriptor<Volume>()) == 0 {
            let now = Date()
            for (i, book) in legacy.enumerated() {
                let row = Volume(book, added: now.addingTimeInterval(-Double(i)))
                row.locator = positions[book.id]
                if row.locator != nil {
                    row.opened = row.added
                    row.status = "Lendo"
                }
                context.insert(row)
            }
            try context.save()
        }
        let verification = ModelContext(context.container)
        let saved = try verification.fetch(FetchDescriptor<Volume>())
        let originals = Dictionary(uniqueKeysWithValues: legacy.map { ($0.id, $0) })
        guard saved.count == legacy.count, Set(saved.map(\.id)) == Set(legacy.map(\.id)),
              saved.allSatisfy({ $0.book == originals[$0.id] && $0.locator == positions[$0.id] }) else {
            throw LibraryError.changedIndex
        }
        context.insert(LibraryV2.MigrationReceipt(count: saved.count))
        try context.save()
    }

    func save(notify: Bool = true) throws {
        guard context.hasChanges else { return }
        do {
            try context.save()
            if notify { revision &+= 1 }
        }
        catch { context.rollback(); throw error }
    }

    func volume(_ id: UUID) -> Volume? { volumes.first { $0.id == id } }

    func update(_ books: [Book]) throws {
        let byID = Dictionary(uniqueKeysWithValues: volumes.map { ($0.id, $0) })
        var newRows: [Volume] = []
        for book in books {
            if let row = byID[book.id] {
                if row.digest != book.sha256 { row.digest = book.sha256 }
                if row.title != book.title { row.title = book.title }
                if row.authors != book.authors { row.authors = book.authors }
            } else {
                let row = Volume(book)
                row.status = Shelf.unread.status
                context.insert(row)
                newRows.append(row)
            }
        }
        try save()
        for row in newRows { if let digest = row.digest { allowDownload(digest) } }
        volumes.insert(contentsOf: newRows, at: 0)
    }

    func add(_ mark: Passage) throws {
        context.insert(mark)
        try save()
        passages.insert(mark, at: 0)
    }

    func remove(_ mark: Passage) throws {
        if let row = volume(mark.bookID) {
            var removed = try row.deletions()
            removed[mark.id] = .now
            row.removedMarks = try JSONEncoder().encode(removed)
        }
        context.delete(mark)
        try save()
        passages.removeAll { $0 === mark }
    }

    func add(_ period: ReadingPeriod) throws {
        context.insert(period)
        try save()
        periods.insert(period, at: 0)
    }

    // A intenção persistida permite retomar a limpeza depois de uma interrupção.
    func delete(_ row: Volume) async throws {
        let id = row.id
        guard !activeReaders.contains(id) else { throw LibraryError.changedIndex }
        row.pendingRemoval = true
        try save()
        if let digest = row.digest { defaults.set(true, forKey: "library.removed." + digest) }
        try await BookFiles().removeLocalFiles(book: row.book.file, id: id)
        for mark in passages where mark.bookID == id { context.delete(mark) }
        for period in periods where period.bookID == id { context.delete(period) }
        context.delete(row)
        try save()
        try reload()
    }
}
