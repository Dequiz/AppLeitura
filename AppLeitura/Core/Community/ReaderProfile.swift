import CloudKit
import Foundation

struct ReaderProfile: Codable, Equatable {
    var name = ""
    var photo: Data?
    var photoChanged: Date?
    var goal = 20
    var changed: Date = .distantPast
    var clubCode: String?
    var membership: ClubMembership?
    var clubChanged: Date = .distantPast

    // Campos opcionais permitem decodificar perfis da versão de clube único.
    struct ClubChange: Codable, Equatable {
        let account: String
        let date: Date
        let member: ClubMembership?
    }
    private var changes: [String: ClubChange]?

    private static func key(_ account: String, _ id: String) -> String { account + "/" + id }

    private var entries: [String: ClubChange] {
        var result = changes ?? [:]
        if let membership {
            let key = Self.key(membership.account, membership.club.id)
            if result[key] == nil {
                result[key] = ClubChange(account: membership.account, date: membership.joined, member: membership)
            }
        }
        return result
    }

    func clubs(for account: String?) -> [ClubMembership] {
        entries.values.compactMap(\.member).filter { $0.account == account }.sorted {
            $0.joined == $1.joined ? $0.club.id < $1.club.id : $0.joined > $1.joined
        }
    }

    mutating func join(_ member: ClubMembership) {
        let key = Self.key(member.account, member.club.id)
        guard entries[key]?.member == nil else { return }
        changes = entries
        changes?[key] = ClubChange(account: member.account, date: member.joined, member: member)
    }

    mutating func leave(_ id: String, account: String, at date: Date = .now) {
        changes = entries
        changes?[Self.key(account, id)] = ClubChange(account: account, date: date, member: nil)
        if membership?.account == account && membership?.club.id == id {
            membership = nil
            clubCode = nil
            clubChanged = date
        }
    }

    func scoped(to account: String?) -> Self {
        var local = self
        local.changes = entries.filter { $0.value.account == account }
        if local.changes?.isEmpty == true { local.changes = nil }
        if let membership, membership.account != account {
            local.membership = nil
            local.clubCode = nil
            local.clubChanged = .distantPast
        }
        return local
    }

    var displayName: String { name.isEmpty ? "Leitor" : name }

    func merging(_ other: Self) -> Self {
        var result = self
        if let date = other.photoChanged, date > (photoChanged ?? .distantPast) {
            result.photo = other.photo
            result.photoChanged = date
        }
        if other.changed > changed {
            result.name = String(other.name.prefix(40))
            result.goal = min(240, max(1, other.goal))
            result.changed = other.changed
        }
        if other.clubChanged > clubChanged {
            result.clubCode = other.clubCode
            result.membership = other.membership
            result.clubChanged = other.clubChanged
        }
        // Uma saída é registrada por clube para não recriar vínculos em aparelhos offline.
        let combined = entries.merging(other.entries) { a, b in
            if a.date == b.date { return a.member == nil ? a : b }
            return a.date > b.date ? a : b
        }
        result.changes = combined.isEmpty ? nil : combined
        return result
    }

    static func load(_ defaults: UserDefaults) -> Self {
        if let data = defaults.data(forKey: "reader.profile"),
           let profile = try? JSONDecoder().decode(Self.self, from: data) { return profile }
        var profile = Self()
        if let goal = defaults.object(forKey: "goalMinutes") as? Int {
            profile.goal = min(240, max(1, goal))
            profile.changed = Date(timeIntervalSince1970: 0)
        }
        return profile
    }
}

extension PrivateCloud {
    func reconcileProfile(_ local: ReaderProfile) async throws -> ReaderProfile {
        let id = CKRecord.ID(recordName: "reader-profile-v1")
        var record: CKRecord
        var server = ReaderProfile()
        do {
            record = try await db.record(for: id)
            guard record.recordType == "LeituraProfile", let data = record["profile"] as? Data else {
                throw CocoaError(.fileReadCorruptFile)
            }
            server = try JSONDecoder().decode(ReaderProfile.self, from: data)
        } catch let error as CKError where error.code == .unknownItem {
            record = CKRecord(recordType: "LeituraProfile", recordID: id)
        }
        let combined = local.merging(server)
        guard combined != server else { return combined }
        try Task.checkCancellation()
        record["profile"] = try JSONEncoder().encode(combined)
        _ = try await db.save(record)
        return combined
    }
}

struct ProfileMetrics {
    let totalMinutes: Int
    let todayMinutes: Int
    let activeDays: Int
    let streak: Int
    let longestStreak: Int
    let finished: Int
    let reading: Int
    let sessions: Int
    let pagesMarked: Int
    let highlights: Int
    let pastWeek: [Day]
    struct Day: Identifiable {
        let id: Date
        let minutes: Int
    }

    init(store: LibraryStore, now: Date = .now, calendar: Calendar = .current) {
        let volumes = store.volumes.filter { !$0.pendingRemoval }
        let ids = Set(volumes.map(\.id))
        let periods = store.periods.filter { ids.contains($0.bookID) && $0.seconds > 0 && $0.start <= now }
        let days = Dictionary(grouping: periods) { calendar.startOfDay(for: $0.start) }
            .mapValues { Int($0.reduce(0.0) { $0 + $1.seconds } / 60) }
        let today = calendar.startOfDay(for: now)
        func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today) ?? today }
        todayMinutes = days[today] ?? 0
        totalMinutes = Int(periods.reduce(0.0) { $0 + $1.seconds } / 60)
        activeDays = days.values.filter { $0 > 0 }.count
        var count = 0
        let offset = todayMinutes > 0 ? 0 : -1
        while count < days.count && (days[day(offset - count)] ?? 0) > 0 { count += 1 }
        streak = count
        var runs: [Date: Int] = [:]
        for date in days.keys.sorted() where days[date, default: 0] > 0 {
            let yesterday = calendar.date(byAdding: .day, value: -1, to: date) ?? date
            runs[date] = runs[yesterday, default: 0] + 1
        }
        longestStreak = runs.values.max() ?? 0
        finished = volumes.filter { $0.shelf == .finished }.count
        reading = volumes.filter { $0.shelf == .reading }.count
        sessions = periods.count
        pagesMarked = store.passages.filter { ids.contains($0.bookID) && $0.quote == nil }.count
        highlights = store.passages.filter { ids.contains($0.bookID) && $0.quote != nil }.count
        pastWeek = (-6...0).map { Day(id: day($0), minutes: days[day($0)] ?? 0) }
    }
}
