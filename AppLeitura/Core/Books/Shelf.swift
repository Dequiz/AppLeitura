import Foundation

enum Shelf: String, CaseIterable, Identifiable {
    case all = "Todos", reading = "Lendo", finished = "Lidos", unread = "Não lidos", wishlist = "Quero ler"
    var id: String { rawValue }
    var status: String {
        switch self {
        case .finished: "Finalizado"
        case .unread: "Não lido"
        default: rawValue
        }
    }

    func includes(_ row: Volume) -> Bool {
        !row.pendingRemoval && (self == .all || row.shelf == self)
    }

    static func continuing(_ rows: [Volume]) -> [Volume] {
        rows.filter { Shelf.reading.includes($0) }.sorted {
            ($0.opened ?? $0.added) > ($1.opened ?? $1.added)
        }
    }
}

extension Volume {
    var shelf: Shelf {
        if status == Shelf.finished.status { return .finished }
        if status == Shelf.wishlist.status { return .wishlist }
        if status == Shelf.unread.status { return .unread }
        if reachedEnd == true && (statusChanged ?? .distantPast) <= (positionChanged ?? .distantPast) {
            return .finished
        }
        return .reading
    }

    var displayProgress: Double { shelf == .finished ? 1 : progress }
    var percentage: String {
        displayProgress.formatted(.percent.precision(.fractionLength(0...1)).rounded(rule: .down))
    }

    func assign(_ shelf: Shelf) {
        guard shelf != .all else { return }
        status = shelf.status
        statusChanged = .now
    }
}
