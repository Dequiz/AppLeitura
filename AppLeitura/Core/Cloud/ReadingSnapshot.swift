import Foundation
import ReadiumShared
import SwiftData

extension Volume {
    func deletions() throws -> [UUID: Date] {
        try removedMarks.map { try JSONDecoder().decode([UUID: Date].self, from: $0) } ?? [:]
    }
}

/// Um arquivo por edição. Os UUIDs locais dos livros podem diferir entre aparelhos.
struct ReadingSnapshot: Codable, Hashable {
    struct Mark: Codable, Hashable {
        var id: UUID
        var date, modified: Date
        var location, chapter: String
        var quote: String?
        var color, note: String
    }
    struct Session: Codable, Hashable {
        var id: UUID
        var start: Date
        var seconds, initial, finalProgress: Double
    }
    var locator: String?
    var finished: Bool
    var positionChanged: Date
    var status: String
    var statusChanged: Date
    var marks: [Mark]
    var deleted: [UUID: Date]
    var sessions: [Session]

    func validate() throws {
        if let locator { _ = try Locator(jsonString: locator) }
        for mark in marks { _ = try Locator(jsonString: mark.location) }
        guard sessions.allSatisfy({ $0.seconds >= 0 && $0.seconds <= 100_000 }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
    }

    mutating func normalize() {
        marks.sort { $0.id.uuidString < $1.id.uuidString }
        sessions.sort { $0.id.uuidString < $1.id.uuidString }
    }

    mutating func merge(_ other: Self) throws {
        try other.validate()
        if let json = other.locator {
            if locator == nil || other.positionChanged > positionChanged {
                locator = json
                finished = other.finished
                positionChanged = other.positionChanged
            }
        }
        // Older wishlists had no timestamp. A newly downloaded row starts as unread.
        if other.statusChanged > statusChanged ||
            (statusChanged == .distantPast && status == Shelf.unread.status) {
            statusChanged = other.statusChanged
            status = other.status
        }
        deleted.merge(other.deleted, uniquingKeysWith: max)
        let combined = Dictionary((marks + other.marks).map { ($0.id, $0) },
                                  uniquingKeysWith: { $0.modified > $1.modified ? $0 : $1 })
        marks = combined.values.filter { deleted[$0.id] == nil }
        sessions = Array(Dictionary((sessions + other.sessions).map { ($0.id, $0) },
                                    uniquingKeysWith: { $0.seconds > $1.seconds ? $0 : $1 }).values)
        normalize()
    }
}

extension LibraryStore {
    func snapshot(_ row: Volume) throws -> ReadingSnapshot {
        let marks = passages.filter { $0.bookID == row.id }.map {
            ReadingSnapshot.Mark(id: $0.id, date: $0.date, modified: $0.modified ?? $0.date,
                location: $0.location, chapter: $0.chapter, quote: $0.quote, color: $0.color, note: $0.note)
        }
        let sessions = periods.filter { $0.bookID == row.id }.map { period in
            let id = period.syncID ?? UUID()
            if period.syncID == nil { period.syncID = id }
            return ReadingSnapshot.Session(id: id, start: period.start, seconds: period.seconds,
                                            initial: period.initial, finalProgress: period.finalProgress)
        }
        try save(notify: false)
        var snapshot = try ReadingSnapshot(locator: row.locator, finished: row.reachedEnd ?? false,
            positionChanged: row.positionChanged ?? row.opened ?? .distantPast,
            status: row.status, statusChanged: row.statusChanged ?? row.opened ?? .distantPast,
            marks: marks, deleted: row.deletions(), sessions: sessions)
        snapshot.normalize()
        return snapshot
    }

    func apply(_ remote: ReadingSnapshot, to row: Volume) throws {
        guard !row.pendingRemoval, !activeReaders.contains(row.id) else { throw LibraryError.changedIndex }
        var value = try snapshot(row)
        try value.merge(remote)
        let removed = try JSONEncoder().encode(value.deleted)
        row.locator = value.locator
        row.positionChanged = value.positionChanged
        row.reachedEnd = value.finished
        if value.locator != nil { row.opened = max(row.opened ?? .distantPast, value.positionChanged) }
        row.status = value.status
        row.statusChanged = value.statusChanged
        row.removedMarks = removed
        let local = passages.filter { $0.bookID == row.id }
        for mark in local where value.deleted[mark.id] != nil { context.delete(mark) }
        for item in value.marks {
            let mark = local.first { $0.id == item.id } ?? Passage(bookID: row.id, location: item.location,
                chapter: item.chapter, quote: item.quote, color: item.color, note: item.note)
            if mark.modelContext == nil { context.insert(mark) }
            mark.id = item.id
            mark.date = item.date
            mark.modified = item.modified
            mark.note = item.note
            mark.color = item.color
        }
        let existing = periods.filter { $0.bookID == row.id }
        for item in value.sessions {
            let session = existing.first { $0.syncID == item.id } ??
                ReadingPeriod(bookID: row.id, start: item.start, progress: item.initial)
            if session.modelContext == nil { context.insert(session) }
            session.syncID = item.id
            session.seconds = item.seconds
            session.finalProgress = item.finalProgress
        }
        try save(notify: false)
        try reload()
    }
}
