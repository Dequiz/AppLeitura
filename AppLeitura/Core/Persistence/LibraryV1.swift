import Foundation
import SwiftData
import Observation
import ReadiumShared

enum LibraryV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { .init(1, 0, 0) }
    static var models: [any PersistentModel.Type] {
        [Volume.self, Passage.self, ReadingPeriod.self, MigrationReceipt.self]
    }

    @Model final class MigrationReceipt {
        var count: Int
        init(count: Int) { self.count = count }
    }

    @Model final class Volume {
        @Attribute(.unique) var id: UUID
        var title: String
        var authors: [String]?
        var digest: String?
        var locator: String?
        var status = "Quero ler"
        var opened: Date?
        var added: Date
        var pendingRemoval = false

        init(_ book: Book, added: Date = .now) {
            id = book.id
            title = book.title
            authors = book.authors
            digest = book.sha256
            self.added = added
        }

        var book: Book { Book(id: id, title: title, authors: authors, sha256: digest) }
        var progress: Double {
            locator.flatMap { try? Locator(jsonString: $0).locations.totalProgression } ?? 0
        }
    }

    @Model final class Passage {
        var bookID: UUID
        var id: UUID
        var date: Date
        var location: String
        var chapter: String
        var quote: String?
        var color: String
        var note: String
        func isBookmark(at locator: Locator) -> Bool {
            quote == nil && (try? Locator(jsonString: location)) == locator
        }

        init(bookID: UUID, location: String, chapter: String, quote: String?, color: String, note: String) {
            self.bookID = bookID
            self.location = location
            self.chapter = chapter
            self.quote = quote
            self.color = color
            self.note = note
            id = UUID()
            date = .now
        }
    }

    @Model final class ReadingPeriod {
        var bookID: UUID
        var start: Date
        var seconds = 0.0
        var initial: Double
        var finalProgress: Double
        init(bookID: UUID, start: Date, progress: Double) {
            self.bookID = bookID
            self.start = start
            initial = progress
            finalProgress = progress
        }
    }
}
