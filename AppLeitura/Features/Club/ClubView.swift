import SwiftUI

struct ClubView: View {
    let store: LibraryStore
    @Environment(CloudLibrary.self) private var cloud
    @Environment(AppleSession.self) private var session
    @Environment(\.scenePhase) private var phase
    @State private var settings = false
    @State private var creating = false
    @State private var code = ""
    @State private var title = ""
    @State private var selection: UUID?
    @State private var goal = 120
    @State private var alias = ""
    @State private var suggestion: BookClub?
    @State private var scores = [WeeklyScore]()
    @State private var busy = false
    @State private var error: String?
    @State private var leaving = false
    @State private var refreshID = UUID()

    @State private var selectedClub: String?
    private var clubs: [ClubMembership] { store.profile.clubs(for: cloud.account) }
    private var current: String? { clubs.first { $0.club.id == selectedClub }?.club.id }
    private var connected: Bool { session.state == .authenticated && cloud.connected }
    private var available: [Volume] { store.volumes.filter { !$0.pendingRemoval } }
    private var selected: Volume? { available.first { $0.id == selection } }
    private func clean(_ value: String) -> String { value.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            List {
                if !connected {
                    Section {
                        ContentUnavailableView("Conecte o iCloud", systemImage: "person.3",
                            description: Text("Entre com a Apple e conecte o iCloud para participar de um clube."))
                        Button("Abrir ajustes") { settings = true }
                    }
                } else if let current {
                    Button("Meus clubes", systemImage: "chevron.backward") { selectedClub = nil }
                    if let member = clubs.first(where: { $0.club.id == current }) {
                        details(member)
                        Button("Sair do clube", role: .destructive) { leaving = true }
                            .disabled(cloud.scores.sending == current)
                            .confirmationDialog("Sair do clube?", isPresented: $leaving, titleVisibility: .visible) {
                                Button("Sair e remover minha pontuação", role: .destructive) {
                                    perform { service in
                                        cloud.scores.leaving = current
                                        defer { cloud.scores.leaving = nil }
                                        guard cloud.scores.sending != current else { throw LibraryError.changedIndex }
                                        try await service.withdraw(current)
                                        try validate(service, expected: current)
                                        store.editProfile { $0.leave(current, account: service.account) }
                                        cloud.scores.forget(current)
                                        selectedClub = nil
                                    }
                                }
                            } message: { Text("O livro ficará na sua biblioteca. O convite continuará válido.") }
                    }
                } else {
                    if !clubs.isEmpty {
                        Section("Meus clubes") {
                            ForEach(clubs, id: \.club.id) { member in
                                Button { selectedClub = member.club.id } label: {
                                    ClubSummary(member: member, store: store)
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                    if let legacy = store.profile.clubCode, store.profile.membership == nil, legacy.count == 12 {
                        Section("Clube anterior") {
                            Text("O clube antigo não tinha um EPUB vinculado. Peça um novo convite ao anfitrião.")
                            Button("Sair do clube antigo", role: .destructive) {
                                perform { service in
                                    try await service.withdraw(legacy)
                                    try validate(service, expected: nil)
                                    store.editProfile { $0.clubCode = nil }
                                }
                            }
                        }
                    }
                    enrollment
                }
                if busy { BookLoading("Atualizando…") }
                if let error { Text(error).foregroundStyle(.secondary) }
            }
            .disabled(busy)
            .navigationTitle(current == nil ? "Clubes" : "Clube do livro")
            .sheet(isPresented: $settings) { SettingsView(store: store) }
            .onChange(of: [cloud.account, current]) { _, _ in
                scores = []
                alias = ""
                code = ""
                suggestion = nil
                selection = nil
                error = nil
            }
        }
    }

    @ViewBuilder private var enrollment: some View {
        Section {
            Picker("Participação", selection: $creating) {
                Text("Entrar").tag(false)
                Text("Criar").tag(true)
            }.pickerStyle(.segmented)
                .onChange(of: creating) { selection = nil; suggestion = nil }
            TextField("Apelido público", text: $alias).autocorrectionDisabled()
        } footer: {
            Text("Ao participar, seu apelido e os minutos semanais do livro escolhido serão publicados automaticamente no ranking público. Só conta a leitura após sua entrada.")
        }
        if creating {
            Section {
                TextField("Nome do clube", text: $title)
                bookPicker
                Stepper("Meta semanal · \(goal) min", value: $goal, in: 15...1260, step: 15)
                Button("Criar clube e sugerir livro") { enroll() }
                    .disabled(selected == nil || !(1...50).contains(clean(title).count) || !validAlias)
            } footer: {
                Text("Nome do clube, título, autoria e meta são públicos. Cada pessoa usa sua própria cópia. O clube não envia arquivos ou capas.")
            }
        } else {
            Section {
                TextField("Cole o convite CLUBE-…", text: $code)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .onChange(of: code) { suggestion = nil; selection = nil; error = nil }
                if let invite = ClubInvitation(code), clubs.contains(where: { $0.club.id == invite.id }) {
                    Text("Você já participa deste clube.").foregroundStyle(.secondary)
                } else if let suggestion, suggestion.id == ClubInvitation(code)?.id {
                    Text(suggestion.name).font(Brand.title)
                    Text(suggestion.book).font(Brand.headline)
                    if let author = suggestion.author { Text(author).foregroundStyle(.secondary) }
                    Text("Meta semanal · \(suggestion.goal) min")
                    bookPicker
                    if let selected, !suggestion.matches(selected.title) {
                        Text("Os títulos diferem. Confira se a sua edição corresponde à obra sugerida.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Button("Confirmar minha edição e entrar") { enroll() }
                        .disabled(selected == nil || !validAlias)
                } else {
                    Button("Ver livro sugerido") { preview() }.disabled(ClubInvitation(code) == nil)
                }
            } footer: {
                Text("Escolha a mesma obra na sua biblioteca. Se necessário, importe sua cópia antes de entrar. O convite não dá acesso ao EPUB. Use um apelido de 1 a 24 caracteres.")
            }
        }
    }

    @ViewBuilder private var bookPicker: some View {
        if available.isEmpty {
            Text("Importe sua cópia na aba Biblioteca.")
        } else {
            Picker("Minha cópia", selection: $selection) {
                Text("Escolha um livro").tag(UUID?.none)
                ForEach(available) { row in
                    Text([row.title, row.authors?.first].compactMap { $0 }.joined(separator: " · "))
                        .tag(Optional(row.id))
                }
            }
            if let selected { BookRow(row: selected, refresh: nil) }
        }
    }

    private var validAlias: Bool { (1...24).contains(clean(alias).count) }

    private func preview() {
        guard let invite = ClubInvitation(code) else { return }
        perform { service in
            let result = try await service.recommendation(invite)
            try validate(service, expected: nil)
            guard ClubInvitation(code)?.id == result.id else { return }
            suggestion = result
            let matches = available.filter { result.matches($0.title) }
            selection = matches.count == 1 ? matches.first?.id : nil
        }
    }

    private func enroll() {
        let nickname = clean(alias)
        let hosting = creating
        guard let chosen = selected, validAlias else { return }
        let club: BookClub
        if hosting {
            club = BookClub(id: ClubInvitation().id, name: clean(title), book: chosen.title,
                            goal: goal, author: chosen.authors?.first)
        } else {
            guard let suggestion, suggestion.id == ClubInvitation(code)?.id else { return }
            club = suggestion
        }
        guard !clubs.contains(where: { $0.club.id == club.id }) else { return }
        perform { service in
            guard let digest = try await BookFiles().hashIfPresent(at: chosen.book.file),
                  chosen.digest == nil || chosen.digest == digest, !chosen.pendingRemoval,
                  store.volume(chosen.id) != nil else { throw LibraryError.changedIndex }
            try validate(service, expected: nil)
            chosen.digest = digest
            try store.save()
            if hosting { try await service.create(club) }
            try validate(service, expected: nil)
            store.editProfile {
                $0.join(ClubMembership(club: club, digest: digest,
                    account: service.account, alias: nickname, joined: .now))
            }
            title = ""
            selection = nil
            selectedClub = club.id
        }
    }

    @ViewBuilder private func details(_ member: ClubMembership) -> some View {
        let club = member.club
        Section {
            Text(club.name).font(Brand.title)
            if let row = member.volume(in: store) {
                BookRow(row: row, refresh: nil)
            } else {
                Text(club.book)
                Text("Reimporte a cópia vinculada na Biblioteca para retomar a pontuação.")
            }
            ShareLink(item: member.invitation) { Label("Compartilhar convite", systemImage: "square.and.arrow.up") }
            TimelineView(.periodic(from: .now, by: 60)) { context in
                let minutes = member.minutes(in: store, now: context.date)
                ProgressView(value: min(1, Double(minutes) / Double(club.goal))) {
                    Text("Sua meta · \(minutes) de \(club.goal) min")
                }
            }
            if cloud.scores.pending(club.id) { Label("Envio pendente. Tentaremos novamente.", systemImage: "icloud.slash") }
        } footer: { Text("O convite compartilha a recomendação. Cada participante lê sua própria cópia.") }

        Section {
            if scores.isEmpty { Text("Nenhuma pontuação nesta semana.") }
            ForEach(scores) { score in
                let rank = (scores.firstIndex { $0.minutes == score.minutes } ?? 0) + 1
                HStack {
                    Text("\(rank)º").font(.headline).foregroundStyle(Color.accentColor)
                    Text(score.alias)
                    Spacer()
                    Text("\(score.minutes) min").monospacedDigit()
                }
            }
            Button("Atualizar ranking", systemImage: "arrow.clockwise") { refreshID = UUID() }
        } header: { Text("Ranking semanal") } footer: {
            Text("Somente a leitura de “\(club.book)” após sua entrada conta. Reinicia na segunda-feira às 00h UTC. Seu apelido é \(member.alias).")
        }
        .task(id: [club.id, refreshID.uuidString, phase == .active ? "active" : "paused"]) {
            guard phase == .active else { return }
            while !Task.isCancelled {
                do {
                    let service = try ClubService(account: member.account)
                    let rows = try await service.ranking(club.id, now: .now)
                    try validate(service, expected: club.id)
                    scores = rows
                    error = nil
                } catch {
                    guard !Task.isCancelled else { return }
                    self.error = error.localizedDescription
                }
                do { try await Task.sleep(for: .seconds(45)) } catch { return }
            }
        }
        .onChange(of: cloud.scores.latest[club.id]) { _, value in
            if let value { scores = WeeklyScore.sorted(scores.filter { $0.id != value.id } + [value]) }
        }
    }

    private func validate(_ service: ClubService, expected: String?) throws {
        try Task.checkCancellation()
        guard connected, cloud.account == service.account, current == expected else { throw ClubService.Problem.account }
    }

    private func perform(_ operation: @escaping (ClubService) async throws -> Void) {
        guard connected, !busy else { return }
        let account = cloud.account
        busy = true
        error = nil
        Task {
            defer { busy = false }
            guard connected, cloud.account == account else { return }
            do { try await operation(ClubService(account: account)) }
            catch { self.error = error.localizedDescription }
        }
    }
}

struct ClubSummary: View {
    let member: ClubMembership
    let store: LibraryStore

    var body: some View {
        HStack(spacing: 14) {
            if let row = member.volume(in: store) {
                BookCover(book: row.book, refresh: nil, compact: true).frame(width: 52, height: 78)
            } else {
                Image(systemName: "book.closed").frame(width: 52)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(member.club.name).font(Brand.headline)
                Text(member.club.book).font(.subheadline).foregroundStyle(.secondary)
                let minutes = member.minutes(in: store, now: .now)
                ProgressView(value: min(1, Double(minutes) / Double(member.club.goal)))
                Text("\(minutes) de \(member.club.goal) min nesta semana").font(.caption).monospacedDigit()
            }
            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
        }
        .contentShape(Rectangle()).padding(.vertical, 5)
    }
}
