import CloudKit
import XCTest
import SwiftData
import SwiftUI
import UIKit
@testable import AppLeitura

@MainActor final class CommunityTests: XCTestCase {
    private let suite = UUID().uuidString

    private func library() throws -> LibraryStore {
        let defaults = UserDefaults(suiteName: suite)!
        let store = try LibraryStore(container: LibraryStore.container(memory: true), defaults: defaults)
        let books = ["As cidades invisíveis", "A janela azul", "O caminho de casa", "Folhas de outono", "O jardim secreto"]
        try store.update(books.map { Book(id: UUID(), title: $0, authors: ["Ana Silva"]) })
        let rows = store.volumes
        for (i, state) in [Shelf.reading, .reading, .finished, .wishlist].enumerated() {
            rows[i].assign(state)
        }
        rows[1].opened = Date.now.addingTimeInterval(2)
        rows[0].opened = .now
        rows[0].locator = #"{"href":"c1.xhtml","type":"application/xhtml+xml","locations":{"totalProgression":0.36}}"#
        rows[1].locator = #"{"href":"c2.xhtml","type":"application/xhtml+xml","locations":{"totalProgression":0.82}}"#
        try store.save()
        return store
    }

    func testProfilePhotoPersistenceAndRemoval() throws {
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let store = try library()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let source = UIGraphicsImageRenderer(size: CGSize(width: 720, height: 480)).pngData { ctx in
            UIColor.orange.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 720, height: 480))
        }
        let data = try Portrait.thumbnail(source)
        let image = try XCTUnwrap(UIImage(data: data))
        XCTAssertEqual(image.size.width, image.size.height)
        XCTAssertLessThanOrEqual(image.size.width, 640)
        XCTAssertThrowsError(try Portrait.thumbnail(Data([0, 1])))
        store.editProfile { $0.photo = data }
        let saved = ReaderProfile.load(defaults)
        XCTAssertEqual(saved.photo, data)
        var other = ReaderProfile()
        other.name = "Ana"
        other.changed = Date.now.addingTimeInterval(30)
        store.applyProfile(other)
        XCTAssertEqual(store.profile.photo, data)
        store.editProfile { $0.photo = nil }
        store.applyProfile(saved)
        XCTAssertNil(ReaderProfile.load(defaults).photo)
        XCTAssertEqual(store.profile.name, "Ana")
    }

    func testShelfFiltersAndContinuation() throws {
        let store = try library()
        XCTAssertEqual(Shelf.continuing(store.volumes).map(\.id), [store.volumes[1].id, store.volumes[0].id])
        XCTAssertEqual(store.volumes.filter(Shelf.finished.includes).count, 1)
        XCTAssertEqual(store.volumes.filter(Shelf.wishlist.includes).count, 1)
        XCTAssertEqual(store.volumes.filter(Shelf.unread.includes).count, 1)
        XCTAssertEqual(store.volumes[2].displayProgress, 1)
        store.volumes[0].assign(.wishlist)
        XCTAssertEqual(store.volumes[0].progress, 0.36, accuracy: 0.001)
        XCTAssertEqual(Shelf.continuing(store.volumes).count, 1)
    }

    func testLegacyWishlistDownload() throws {
        let store = try library()
        let unread = try XCTUnwrap(store.volumes.first(where: Shelf.unread.includes))
        var remote = try store.snapshot(unread)
        remote.status = Shelf.wishlist.status
        try store.apply(remote, to: unread)
        XCTAssertEqual(unread.shelf, .wishlist)
        unread.assign(.unread)
        try store.apply(remote, to: unread)
        XCTAssertEqual(unread.shelf, .unread)
    }

    func testProfileAndStreakAcrossMidnight() throws {
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let store = try library()
        let now = Date(timeIntervalSince1970: 1_740_000_000)
        for days in [0, 1, 2, 5] {
            let period = ReadingPeriod(bookID: store.volumes[0].id,
                start: Calendar.current.date(byAdding: .day, value: -days, to: now)!, progress: 0)
            period.seconds = 125
            try store.add(period)
        }
        let metrics = ProfileMetrics(store: store, now: now)
        XCTAssertEqual(metrics.activeDays, 4)
        XCTAssertEqual(metrics.streak, 3)
        let later = ProfileMetrics(store: store, now: now.addingTimeInterval(3 * 86400))
        XCTAssertEqual(later.streak, 0)
        XCTAssertEqual(later.longestStreak, 3)
        XCTAssertEqual(metrics.totalMinutes, 8)
        XCTAssertEqual(metrics.pastWeek.count, 7)
        XCTAssertEqual(metrics.finished, 1)
        XCTAssertEqual(metrics.reading, 2)
        store.editProfile { $0.name = "Ana"; $0.goal = 31 }
        let saved = ReaderProfile.load(UserDefaults(suiteName: suite)!)
        XCTAssertEqual(saved.goal, 31)
        var remote = ReaderProfile()
        remote.clubCode = "ABCD01234567"
        remote.clubChanged = .now
        XCTAssertEqual(saved.merging(remote).clubCode, remote.clubCode)
        XCTAssertEqual(remote.merging(saved).name, "Ana")
    }

    func testClubCodeAndWeeklyRanking() {
        XCTAssertNil(ClubInvitation("ABCD01234567"))
        let invite = ClubInvitation()
        XCTAssertEqual(ClubInvitation(invite.text)?.id, invite.id)
        let monday = Date(timeIntervalSince1970: 1_735_516_800)
        XCTAssertEqual(WeeklyScore.start(monday), monday)
        let period = ReadingPeriod(bookID: UUID(), start: monday.addingTimeInterval(-120), progress: 0)
        period.seconds = 420
        XCTAssertEqual(WeeklyScore.minutes([period], bookID: period.bookID, joined: .distantPast, now: monday.addingTimeInterval(600)), 5)
        let scores = [WeeklyScore(id: "a", alias: "Ana", minutes: 20),
                      WeeklyScore(id: "b", alias: "Bia", minutes: 32),
                      WeeklyScore(id: "c", alias: "Caio", minutes: 20)]
        XCTAssertEqual(WeeklyScore.sorted(scores).map(\.id), ["b", "a", "c"])
    }

    func testRecommendationHasNoFileOrKey() throws {
        let old = "LEITURA-" + Data(repeating: 9, count: 32).base64EncodedString()
        let invite = try XCTUnwrap(ClubInvitation(old))
        XCTAssertEqual(ClubInvitation(invite.text)?.id, invite.id)
        XCTAssertTrue(invite.text.hasPrefix("CLUBE-"))
        let club = BookClub(id: invite.id, name: "Clássicos", book: "O Cortiço", goal: 90, author: "Aluísio Azevedo")
        XCTAssertTrue(club.matches("O CORTICO"))
        XCTAssertFalse(club.matches("O Primo Basílio"))
        XCTAssertEqual(Set(club.publicRecord().allKeys()), ["name", "goal", "book", "author"])
        XCTAssertFalse(BookClub.fields.contains("encryptedEPUB"))
        let member = ClubMembership(club: club, digest: "local", account: "A", alias: "Ana", joined: .now)
        XCTAssertEqual(member.invitation, invite.text)
        let data = try JSONEncoder().encode(member)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("invitation"))
    }

    func testAutomaticScoreOnlyForClubEditionAfterJoiningAndRetry() async throws {
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let store = try library()
        let invite = ClubInvitation()
        let club = BookClub(id: invite.id, name: "Grupo", book: store.volumes[0].title, goal: 60)
        let joined = Date(timeIntervalSince1970: 1_735_516_800 + 3600)
        store.volumes[0].digest = "edicao-a"
        store.volumes[1].title = club.book
        store.volumes[1].digest = "edicao-b"
        let member = ClubMembership(club: club, digest: "edicao-a",
                                    account: "ana", alias: "Ana", joined: joined)
        store.editProfile { $0.membership = member; $0.clubCode = club.id }
        XCTAssertEqual(ReaderProfile.load(UserDefaults(suiteName: suite)!).membership, member)
        for index in [0, 1] {
            let period = ReadingPeriod(bookID: store.volumes[index].id,
                                       start: joined.addingTimeInterval(-120), progress: 0)
            period.seconds = 420
            try store.add(period)
        }
        let now = joined.addingTimeInterval(600)
        XCTAssertEqual(member.minutes(in: store, now: now), 5)
        let scores = ClubScores()
        var attempts = [Int]()
        func send(_ member: ClubMembership, _ minutes: Int, _ date: Date) async throws -> WeeklyScore {
            attempts.append(minutes)
            if attempts.count == 1 { throw URLError(.notConnectedToInternet) }
            return WeeklyScore(id: "a", alias: member.alias, minutes: minutes)
        }
        await scores.update(store: store, account: "outra", now: now, publish: send)
        XCTAssertTrue(attempts.isEmpty)
        for delta in [0.0, 10, 31, 45, 604800] {
            await scores.update(store: store, account: "ana", now: now.addingTimeInterval(delta), publish: send)
        }
        XCTAssertEqual(attempts, [5, 5, 0])
        XCTAssertFalse(scores.pending)
    }

    func testMultipleClubsMigrationMergeAndAutomaticScores() async throws {
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let store = try library()
        let now = Date(timeIntervalSince1970: 1_735_521_000)
        func make(_ name: String, _ digest: String, _ ago: Double) -> ClubMembership {
            let invite = ClubInvitation()
            let club = BookClub(id: invite.id, name: name, book: name, goal: 45)
            return ClubMembership(club: club, digest: digest, account: "conta",
                                  alias: "Ana", joined: now.addingTimeInterval(-ago))
        }
        let first = make("Contos", "a", 600)
        let second = make("Romances", "b", 600)
        let third = make("Releitura", "a", 60)
        var legacy = ReaderProfile()
        legacy.membership = first
        legacy.clubCode = first.club.id
        legacy.clubChanged = first.joined
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.set(try JSONEncoder().encode(legacy), forKey: "reader.profile")
        var phone = ReaderProfile.load(defaults)
        XCTAssertEqual(phone.clubs(for: "conta"), [first])
        var tablet = phone
        phone.join(second)
        tablet.join(third)
        let both = phone.merging(tablet)
        XCTAssertEqual(both, tablet.merging(phone))
        XCTAssertEqual(both.clubs(for: "conta").count, 3)
        XCTAssertTrue(both.scoped(to: "outra").clubs(for: "conta").isEmpty)
        store.applyProfile(both)
        for (i, key) in ["a", "b"].enumerated() {
            let row = store.volumes[i]
            row.digest = key
            let seconds = Double((i + 2) * 60)
            let period = ReadingPeriod(bookID: row.id, start: now.addingTimeInterval(-seconds), progress: 0)
            period.seconds = seconds
            try store.add(period)
        }
        let scores = ClubScores()
        var values = [String: Int]()
        func send(_ member: ClubMembership, _ minutes: Int, _ date: Date) async throws -> WeeklyScore {
            values[member.club.name] = minutes
            if member == second { throw URLError(.notConnectedToInternet) }
            return WeeklyScore(id: member.club.id, alias: member.alias, minutes: minutes)
        }
        await scores.update(store: store, account: "conta", now: now, publish: send)
        XCTAssertEqual(values, ["Contos": 2, "Romances": 3, "Releitura": 1])
        XCTAssertTrue(scores.pending(second.club.id))
        XCTAssertFalse(scores.pending(first.club.id))
        store.editProfile { $0.leave(first.club.id, account: "conta") }
        store.applyProfile(legacy)
        let restored = ReaderProfile.load(defaults).clubs(for: "conta")
        XCTAssertEqual(Set(restored.map { $0.club.id }), [second.club.id, third.club.id])
    }

    func testLibraryAndProfileRendering() async throws {
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let store = try library()
        store.editProfile { $0.name = "Ana" }
        for (offset, minutes) in [12, 25, 8, 31, 0, 18, 23].enumerated() where minutes > 0 {
            let period = ReadingPeriod(bookID: store.volumes[0].id,
                start: Calendar.current.date(byAdding: .day, value: -offset, to: Date())!, progress: 0)
            period.seconds = Double(minutes * 60)
            try store.add(period)
        }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true; window.rootViewController = nil }
        let session = AppleSession(defaults: UserDefaults(suiteName: suite)!)
        session.continueLocally()
        for (name, screen) in [("Biblioteca", AnyView(ContentView(store: store))),
                               ("Perfil", AnyView(ProfileView(store: store))),
                               ("Clube", AnyView(ClubView(store: store))),
                               ("Login", AnyView(LoginView()))] {
            let root = screen.environment(session).environment(Membership()).environment(AdService())
                .environment(CloudLibrary(defaults: UserDefaults(suiteName: suite)!))
            window.rootViewController = UIHostingController(rootView: root)
            window.makeKeyAndVisible()
            try await Task.sleep(for: .milliseconds(600))
            let screenshot = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let item = XCTAttachment(image: screenshot)
            item.name = name
            item.lifetime = .keepAlways
            add(item)
        }
    }
}
