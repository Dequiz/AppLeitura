import SwiftUI

@MainActor final class ReadingClock {
    private var last: Date?
    private var deadline = Date.distantPast
    private var period: ReadingPeriod?
    private var previous = 0.0

    func resume(at date: Date, progress: Double) {
        last = date
        previous = progress
        deadline = date.addingTimeInterval(120)
    }

    func tick(at date: Date, row: Volume, store: LibraryStore, activity: Bool = false) throws {
        guard var cursor = last else { return }
        let end = min(date, deadline)
        while cursor < end {
            let midnight = Calendar.current.dateInterval(of: .day, for: cursor)!.end
            let stop = min(midnight, end)
            let elapsed = stop.timeIntervalSince(cursor)
            if let period {
                period.seconds += elapsed
                period.finalProgress = row.progress
                try store.save()
            } else {
                let next = ReadingPeriod(bookID: row.id, start: cursor, progress: previous)
                next.seconds = elapsed
                next.finalProgress = row.progress
                try store.add(next)
                period = next
            }
            previous = row.progress
            cursor = stop
            last = stop
            if cursor == midnight { period = nil }
        }
        previous = row.progress
        if date >= deadline { period = nil }
        last = date
        if activity { deadline = date.addingTimeInterval(120) }
    }

    func pause() {
        last = nil
        period = nil
    }
}

struct HistoryView: View {
    let store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @Environment(Membership.self) private var membership
    @State private var filterID: UUID?
    private var goal: Int { store.profile.goal }

    var body: some View {
        let filtered = store.periods.filter { filterID == nil || $0.bookID == filterID }
        let days = Dictionary(grouping: filtered) { Calendar.current.startOfDay(for: $0.start) }
        let today = store.periods.filter { Calendar.current.isDateInToday($0.start) }
        let minutes = today.reduce(0) { $0 + $1.seconds } / 60
        NavigationStack {
            List {
                Section {
                    ProgressView(value: min(minutes / Double(goal), 1)) {
                        Text("\(Int(minutes)) de \(goal) minutos")
                    }
                    Stepper("Meta diária: \(goal) min", value: Binding(get: { goal }, set: { value in store.editProfile { $0.goal = value } }), in: 1...240)
                } header: { Text("Hoje") } footer: {
                    Text("A contagem pausa em segundo plano e após dois minutos sem interação ou mudança de posição.")
                }
                Picker("Histórico por livro", selection: $filterID) {
                    Text("Todos").tag(UUID?.none)
                    ForEach(store.volumes) { Text($0.title).tag(Optional($0.id)) }
                }
                if membership.premium {
                    Section("Leitura Plus") {
                        ForEach([7, 30], id: \.self) { interval in
                            let stats = ReadingStats(days: interval, periods: filtered)
                            VStack(alignment: .leading) {
                                Text("Últimos \(interval) dias").font(.headline)
                                Text("\(stats.minutes) min · \(stats.activeDays) dias de leitura")
                                Text("\(stats.books) livros · média diária de \(stats.minutes / interval) min")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if filtered.isEmpty {
                    Text("Ainda não há sessões de leitura.").foregroundStyle(.secondary)
                }
                ForEach(days.keys.sorted(by: >), id: \.self) { day in
                    let entries = days[day] ?? []
                    let total = entries.reduce(0) { $0 + $1.seconds }
                    Section("\(day.formatted(date: .abbreviated, time: .omitted)) · \(Int(total / 60)) min") {
                        ForEach(entries) { entry in
                            VStack(alignment: .leading) {
                                Text(store.volume(entry.bookID)?.title ?? "Livro").font(.headline)
                                Text("\(entry.start.formatted(date: .omitted, time: .shortened)) · \(Int(entry.seconds) / 60) min \(Int(entry.seconds) % 60) s")
                                Text("\(entry.initial.formatted(.percent)) → \(entry.finalProgress.formatted(.percent))")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Section {
                    NavigationLink("Licenças de código aberto") {
                        ScrollView {
                            Text(Bundle.main.url(forResource: "Licencas", withExtension: "txt")
                                .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "Licenças indisponíveis")
                                .font(.footnote).padding().textSelection(.enabled)
                        }.navigationTitle("Licenças")
                    }
                }
            }.navigationTitle("Histórico")
                .toolbar { Button("Fechar") { dismiss() } }
        }
    }
}

struct ReadingStats {
    let minutes, activeDays, books: Int
    init(days: Int, periods: [ReadingPeriod], now: Date = .now) {
        let calendar = Calendar.current
        let start = calendar.date(byAdding: .day, value: 1 - days, to: calendar.startOfDay(for: now)) ?? now
        let recent = periods.filter { $0.start >= start && $0.start <= now && $0.seconds > 0 }
        minutes = Int(recent.reduce(0) { $0 + $1.seconds } / 60)
        activeDays = Set(recent.map { calendar.startOfDay(for: $0.start) }).count
        books = Set(recent.map(\.bookID)).count
    }
}
