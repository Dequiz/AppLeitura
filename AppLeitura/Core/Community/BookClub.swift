import CloudKit
import CryptoKit
import Foundation
import Observation

struct BookClub: Codable, Identifiable, Equatable {
    let id: String
    let name: String
    let book: String
    let goal: Int
    var author: String?

    func matches(_ title: String) -> Bool {
        func normalized(_ value: String) -> String {
            value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "pt_BR"))
                .components(separatedBy: CharacterSet.alphanumerics.inverted).joined()
        }
        return !normalized(book).isEmpty && normalized(book) == normalized(title)
    }

    static let fields = ["name", "book", "goal", "author"]

    func publicRecord() -> CKRecord {
        let record = CKRecord(recordType: "LeituraClub", recordID: .init(recordName: "club-" + id))
        record["name"] = name
        record["book"] = book
        record["goal"] = goal
        if let author { record["author"] = author }
        return record
    }

}

struct WeeklyScore: Identifiable, Codable, Equatable {
    let id: String
    let alias: String
    let minutes: Int

    static func start(_ date: Date) -> Date {
        var cal = Calendar(identifier: .iso8601)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal.dateInterval(of: .weekOfYear, for: date)?.start ?? date
    }

    static func minutes(_ periods: [ReadingPeriod], bookID: UUID, joined: Date, now: Date) -> Int {
        let monday = max(start(now), joined)
        let seconds = periods.reduce(0.0) { total, period in
            guard period.bookID == bookID else { return total }
            let end = min(now, period.start.addingTimeInterval(period.seconds))
            return total + max(0, end.timeIntervalSince(max(period.start, monday)))
        }
        return Int(seconds / 60)
    }

    static func sorted(_ scores: [Self]) -> [Self] {
        scores.sorted {
            if $0.minutes != $1.minutes { return $0.minutes > $1.minutes }
            let comparison = $0.alias.localizedCaseInsensitiveCompare($1.alias)
            return comparison == .orderedSame ? $0.id < $1.id : comparison == .orderedAscending
        }
    }
}

/// O clube publica apenas dados da recomendação e pontuações.
struct ClubService {
    let container: CKContainer
    let account: String
    private var database: CKDatabase { container.publicCloudDatabase }

    enum Problem: LocalizedError {
        case account, invalid, missing
        var errorDescription: String? {
            switch self {
            case .account: "Confira sua conexão e a conta do iCloud em Ajustes."
            case .invalid: "Os dados do clube estão incompletos."
            case .missing: "Clube não encontrado. Confira o código."
            }
        }
    }

    init(account: String?) throws {
        guard let account, let identifier = Bundle.main.object(forInfoDictionaryKey: "CloudContainer") as? String,
              identifier.hasPrefix("iCloud.") else { throw Problem.account }
        self.account = account
        container = CKContainer(identifier: identifier)
    }

    private func verify() async throws {
        try Task.checkCancellation()
        guard try await container.userRecordID().recordName == account else { throw Problem.account }
    }

    func create(_ club: BookClub) async throws {
        try await verify()
        _ = try await database.save(club.publicRecord())
    }

    func recommendation(_ invitation: ClubInvitation) async throws -> BookClub {
        try await verify()
        let id = CKRecord.ID(recordName: "club-" + invitation.id)
        // Nunca solicitar o asset dos clubes criados por versões anteriores.
        let result = try await database.records(for: [id], desiredKeys: BookClub.fields)
        guard let item = result[id] else { throw Problem.missing }
        let record: CKRecord
        do { record = try item.get() }
        catch let error as CKError where error.code == .unknownItem { throw Problem.missing }
        guard record.recordType == "LeituraClub", let name = record["name"] as? String,
              let book = record["book"] as? String, let goal = record["goal"] as? Int,
              (1...10080).contains(goal) else { throw Problem.invalid }
        return BookClub(id: invitation.id, name: name, book: book, goal: goal, author: record["author"] as? String)
    }

    func scoreID(_ code: String) -> String {
        "score-" + SHA256.hash(data: Data((code + "|" + account).utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func publish(_ code: String, alias: String, minutes: Int, now: Date) async throws -> WeeklyScore {
        guard code.count == 32, (1...24).contains(alias.count), (0...10080).contains(minutes) else {
            throw Problem.invalid
        }
        let id = CKRecord.ID(recordName: scoreID(code))
        try await verify()
        let record: CKRecord
        do { record = try await database.record(for: id) }
        catch let error as CKError where error.code == .unknownItem {
            record = CKRecord(recordType: "LeituraScore", recordID: id)
        }
        // Um aparelho que ainda não recebeu todas as sessões não deve reduzir a pontuação.
        if let week = record["week"] as? Date, let previous = record["minutes"] as? Int,
           week == WeeklyScore.start(now), previous >= minutes, record["alias"] as? String == alias {
            return WeeklyScore(id: id.recordName, alias: alias, minutes: previous)
        }
        record["clubID"] = code
        record["alias"] = alias
        record["minutes"] = minutes
        record["week"] = WeeklyScore.start(now)
        try await verify()
        _ = try await database.save(record)
        return WeeklyScore(id: id.recordName, alias: alias, minutes: minutes)
    }

    func withdraw(_ code: String) async throws {
        try await verify()
        do { _ = try await database.deleteRecord(withID: .init(recordName: scoreID(code))) }
        catch let error as CKError where error.code == .unknownItem {}
    }

    func ranking(_ code: String, now: Date) async throws -> [WeeklyScore] {
        try await verify()
        let query = CKQuery(recordType: "LeituraScore", predicate: NSPredicate(format: "clubID == %@", code))
        var page = try await database.records(matching: query)
        var rows = [WeeklyScore]()
        while true {
            for (id, result) in page.matchResults {
                let row = try result.get()
                guard let alias = row["alias"] as? String, let minutes = row["minutes"] as? Int,
                      (0...10080).contains(minutes), let start = row["week"] as? Date,
                      start == WeeklyScore.start(now) else { continue }
                rows.append(WeeklyScore(id: id.recordName, alias: alias, minutes: minutes))
            }
            guard let cursor = page.queryCursor else { break }
            try Task.checkCancellation()
            page = try await database.records(continuingMatchFrom: cursor)
        }
        return WeeklyScore.sorted(rows)
    }
}

@Observable final class ClubScores {
    private struct Update: Equatable {
        let member: ClubMembership
        let week: Date
        let minutes: Int
    }
    private var sent = [String: Update]()
    private var retry = [String: Date]()
    private(set) var sending: String?
    var leaving: String?
    var pending: Bool { !retry.isEmpty }
    func pending(_ id: String) -> Bool { retry[id] != nil }
    private(set) var latest = [String: WeeklyScore]()

    func reset() {
        sent.removeAll()
        latest.removeAll()
        retry.removeAll()
    }

    func forget(_ id: String) {
        sent[id] = nil
        latest[id] = nil
        retry[id] = nil
    }

    func update(store: LibraryStore, account: String?, now: Date,
                publish: (ClubMembership, Int, Date) async throws -> WeeklyScore) async {
        guard sending == nil, !store.importing else { return }
        let members = store.profile.clubs(for: account)
        let ids = Set(members.map { $0.club.id })
        for id in Set(sent.keys).union(retry.keys).subtracting(ids) { forget(id) }
        for member in members {
            let id = member.club.id
            guard !Task.isCancelled else { return }
            guard leaving != id, now >= retry[id, default: .distantPast],
                  member.volume(in: store) != nil, store.profile.clubs(for: account).contains(member) else { continue }
            let update = Update(member: member, week: WeeklyScore.start(now), minutes: member.minutes(in: store, now: now))
            guard update != sent[id] else { continue }
            sending = id
            defer { sending = nil }
            do {
                let score = try await publish(member, update.minutes, now)
                guard !Task.isCancelled, store.profile.clubs(for: account).contains(member) else { continue }
                sent[id] = update
                latest[id] = score
                retry[id] = nil
            } catch {
                guard !Task.isCancelled else { return }
                retry[id] = now.addingTimeInterval(30)
            }
        }
    }
}
