import CryptoKit
import Foundation

/// O convite novo é apenas o identificador público do clube.
nonisolated struct ClubInvitation {
    let id: String
    var text: String { "CLUBE-" + id }

    init() { id = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased() }

    init?(_ input: String) {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("LEITURA-"), text.count == 52,
           let bytes = Data(base64Encoded: String(text.dropFirst(8))), bytes.count == 32 {
            // Convites antigos só servem para localizar os metadados. Descarte a chave.
            id = SHA256.hash(data: bytes).prefix(16).map { String(format: "%02x", $0) }.joined()
            return
        }
        let hex = text.dropFirst(6).lowercased()
        guard text.uppercased().hasPrefix("CLUBE-"), hex.count == 32,
              hex.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        id = hex
    }
}

struct ClubMembership: Codable, Equatable {
    let club: BookClub
    var invitation: String { "CLUBE-" + club.id }
    let digest: String
    let account: String
    let alias: String
    let joined: Date

    func volume(in store: LibraryStore) -> Volume? {
        store.volumes.first { !$0.pendingRemoval && $0.digest == digest }
    }

    func minutes(in store: LibraryStore, now: Date) -> Int {
        guard let volume = volume(in: store) else { return 0 }
        return WeeklyScore.minutes(store.periods, bookID: volume.id, joined: joined, now: now)
    }
}
