import SwiftUI
import UniformTypeIdentifiers
import ReadiumNavigator

struct ContentView: View {
    @Environment(CloudLibrary.self) private var cloud
    @Environment(Membership.self) private var membership
    @Environment(AdService.self) private var ads
    @State private var filter: Shelf = .all
    @AppStorage("library.grid") private var grid = true
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var settings = false
    @State private var reader = EPUBReader()
    @State private var reading: Reading?
    @State private var choosingFile = false
    @State private var loading = false
    @State private var importTask: Task<Void, Never>?
    @State private var importStatus = ""
    @State private var report: ImportReport?
    @State private var pendingBook: Book?
    @State private var errorMessage: String?
    let store: LibraryStore
    @State private var query = ""
    @State private var alphabetical = false
    @State private var deleting: Volume?
    @State private var showHistory = false
    @State private var refreshedCover: (id: UUID, version: UUID)?

    private var recent: [Volume] {
        store.volumes.filter { !$0.pendingRemoval }.sorted {
            ($0.opened ?? $0.added) > ($1.opened ?? $1.added)
        }
    }

    private var results: [Volume] {
        let matches = recent.filter { filter.includes($0) }.filter {
            query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) ||
            ($0.authors ?? []).contains { $0.localizedCaseInsensitiveContains(query) }
        }
        return alphabetical ? matches.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending } : matches
    }

    var body: some View {
        TabView {
            library.tabItem { Label("Biblioteca", systemImage: "books.vertical") }
            ClubView(store: store).tabItem { Label("Clubes", systemImage: "person.3.fill") }
            ProfileView(store: store).tabItem { Label("Perfil", systemImage: "person.crop.circle") }
        }
        .tint(.accentColor)
    }

    private var library: some View {
        NavigationStack {
            List {
                if query.isEmpty && filter == .all {
                    continuing
                }
                libraryRows(results)
                ForEach(store.volumes.filter(\.pendingRemoval)) { row in
                    Button("Concluir exclusão de “\(row.title)”") { remove(row) }
                }
            }
            .listStyle(.plain)
            .searchable(text: $query, prompt: "Título ou autor")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Importar EPUB", systemImage: "plus") { choosingFile = true }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Ajustes", systemImage: "gearshape") { settings = true }
                    Button("Histórico", systemImage: "chart.bar") { showHistory = true }
                    Menu("Ordenar", systemImage: "arrow.up.arrow.down") {
                        Button(grid ? "Mostrar lista" : "Mostrar grade",
                               systemImage: grid ? "list.bullet" : "square.grid.2x2") { grid.toggle() }
                        Picker("Ordem", selection: $alphabetical) {
                            Text("Recentes").tag(false)
                            Text("Título").tag(true)
                        }
                    }
                }
            }
            .sheet(isPresented: $settings) { SettingsView(store: store) }
            .sheet(isPresented: $showHistory) { HistoryView(store: store) }
            .confirmationDialog("Excluir livro?", isPresented: .init(
                get: { deleting != nil }, set: { if !$0 { deleting = nil } }
            ), titleVisibility: .visible, presenting: deleting) { row in
                Button("Excluir cópia local", role: .destructive) { remove(row) }
                Button("Cancelar", role: .cancel) {}
            } message: { row in
                Text("“\(row.title)”, seu progresso, marcações e histórico serão removidos deste dispositivo. O original em Arquivos será preservado.")
            }
            .navigationTitle("Biblioteca")
            .disabled(loading)
            .overlay(alignment: .bottom) {
                if (cloud.busy || cloud.checking) && !loading {
                    BookLoading(cloud.checking ? "Conectando ao iCloud…" : "Sincronizando…", size: 32)
                        .padding(10).background(.regularMaterial, in: Capsule())
                        .padding(.bottom, 12).allowsHitTesting(false)
                }
            }
            .safeAreaInset(edge: .bottom) { advertisement }
            .task(id: membership.checked && !membership.premium) {
                await ads.prepare(membership: membership)
            }
            .overlay {
                if loading {
                    VStack(spacing: 12) {
                        BookLoading(importTask == nil ? "Abrindo livro…" : importStatus, size: 56)
                        if let importTask {
                            Button("Cancelar") { importTask.cancel() }
                        }
                    }
                    .padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
            }
            .fileImporter(
                isPresented: $choosingFile, allowedContentTypes: [.epub], allowsMultipleSelection: true
            ) { result in
                switch result {
                case .success(let urls): importBooks(urls)
                case .failure(let error):
                    if !isCancellation(error) { errorMessage = error.localizedDescription }
                }
            }
            .sheet(item: $report, onDismiss: openPendingBook) { result in
                ImportReportView(report: result) { book in
                    pendingBook = book
                    report = nil
                }
            }
            .fullScreenCover(item: $reading) { ReaderScreen(reading: $0, store: store) }
            .alert("Não foi possível concluir", isPresented: .init(
                get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
            )) { Button("OK") {} } message: { Text(errorMessage ?? "") }
        }
    }

    private func refresh(_ row: Volume) -> UUID? {
        refreshedCover?.id == row.id ? refreshedCover?.version : nil
    }

    @ViewBuilder private var continuing: some View {
        let books = Shelf.continuing(recent)
        if !books.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Continuar lendo").font(Brand.title).accessibilityAddTraits(.isHeader)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(books) { row in
                            Button { open(row.book) } label: {
                                BookRow(row: row, refresh: refresh(row))
                                    .padding(12).frame(width: typeSize.isAccessibilitySize ? 315 : 280)
                                    .background(Color.accentColor.opacity(0.11), in: RoundedRectangle(cornerRadius: 18))
                            }.buttonStyle(.plain).contextMenu { actions(row) }
                        }
                    }
                }
            }.listRowSeparator(.hidden)
        }
    }

    @ViewBuilder private func libraryRows(_ books: [Volume]) -> some View {
        if !recent.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Minha biblioteca · \(books.count)").font(Brand.title)
                    .accessibilityAddTraits(.isHeader)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Shelf.allCases) { shelf in
                            Button {
                                filter = shelf
                            } label: {
                                Text(shelf.rawValue).font(.subheadline.weight(.medium))
                                    .padding(.horizontal, 14).padding(.vertical, 9)
                                    .foregroundStyle(filter == shelf ? Color.white : Color.primary)
                                    .background(filter == shelf ? Brand.ink : Color.secondary.opacity(0.12), in: Capsule())
                            }.buttonStyle(.plain)
                                .accessibilityAddTraits(filter == shelf ? .isSelected : [])
                        }
                    }
                }
            }.listRowSeparator(.hidden)
        }
        if books.isEmpty && !query.isEmpty {
            ContentUnavailableView.search(text: query)
        } else if books.isEmpty && !recent.isEmpty {
            ContentUnavailableView("Nenhum livro nesta categoria", systemImage: "books.vertical",
                description: Text("Mantenha um livro pressionado para alterar sua categoria."))
        } else if books.isEmpty {
            ContentUnavailableView("Sua biblioteca está vazia", systemImage: "books.vertical",
                description: Text("Importe um EPUB sem DRM ou abra o exemplo para testar o leitor."))
            Button("Importar EPUB", systemImage: "square.and.arrow.down") { choosingFile = true }
            if store.volumes.isEmpty, let sample = Bundle.main.url(forResource: "Exemplo", withExtension: "epub") {
                Button("Abrir livro de exemplo", systemImage: "book") { importBooks([sample]) }
            }
        } else if grid && !typeSize.isAccessibilitySize {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 135, maximum: 205), spacing: 20)],
                      alignment: .leading, spacing: 22) {
                ForEach(books) { row in
                    Button { open(row.book) } label: {
                        BookTile(row: row, refresh: refresh(row))
                    }.buttonStyle(.plain)
                        .contextMenu { actions(row) }
                        .accessibilityHint("Mantenha pressionado para mudar de categoria.")
                }
            }.listRowSeparator(.hidden)
        } else {
            ForEach(books) { row in
                Button { open(row.book) } label: {
                    BookRow(row: row, refresh: refresh(row))
                }.buttonStyle(.plain)
                    .swipeActions { Button("Excluir", role: .destructive) { deleting = row } }
                    .contextMenu { actions(row) }
            }
        }
    }

    @ViewBuilder private func actions(_ row: Volume) -> some View {
        ForEach(Shelf.allCases.filter { $0 != .all }) { shelf in
            Button {
                row.assign(shelf)
                do { try store.save() } catch { errorMessage = error.localizedDescription }
            } label: {
                Label(shelf.status, systemImage: row.shelf == shelf ? "checkmark.circle.fill" : "circle")
            }
        }
        Button("Excluir", role: .destructive) { deleting = row }
    }

    @ViewBuilder private var advertisement: some View {
        if membership.checked && !membership.premium && ads.ready, let unit = ads.unit,
           reading == nil && !settings && !showHistory && !choosingFile && !loading && report == nil {
            LibraryBanner(unit: unit)
                .frame(width: 320, height: 50)
                .accessibilityLabel("Publicidade")
        }
    }

    private func importBooks(_ urls: [URL]) {
        guard !loading, !store.importing, !urls.isEmpty else { return }
        store.importing = true
        loading = true
        importStatus = "Importando…"
        importTask = Task {
            defer {
                loading = false
                importTask = nil
                store.importing = false
            }
            var result = ImportReport()
            for (offset, url) in urls.enumerated() {
                if Task.isCancelled { break }
                importStatus = urls.count == 1 ? "Importando…" : "Importando \(offset + 1) de \(urls.count)…"
                do {
                    let books = store.books
                    let outcome = try await reader.importBook(from: url, library: books) { updated in
                        guard store.books == books else { throw LibraryError.changedIndex }
                        try store.update(updated)
                    }
                    switch outcome {
                    case .duplicate(let book):
                        if !result.duplicates.contains(where: { $0.id == book.id }) {
                            result.duplicates.append(book)
                        }
                    case .added(let loaded):
                        result.added += 1
                        refreshedCover = (loaded.book.id, UUID())
                        if urls.count == 1, !Task.isCancelled {
                            try present(reader.makeReading(for: loaded))
                        }
                    }
                } catch {
                    if isCancellation(error) { break }
                    result.errors.append("\(url.lastPathComponent) — \(error.localizedDescription)")
                }
            }
            if !result.duplicates.isEmpty || !result.errors.isEmpty {
                report = result
            }
        }
    }

    private func isCancellation(_ error: Error) -> Bool {
        error is CancellationError || (error as? CocoaError)?.code == .userCancelled
    }

    private func openPendingBook() {
        guard let pendingBook else { return }
        self.pendingBook = nil
        open(pendingBook)
    }

    private func remove(_ row: Volume) {
        loading = true
        Task {
            defer { loading = false }
            do { try await store.delete(row) }
            catch { errorMessage = error.localizedDescription }
        }
    }

    private func present(_ session: Reading) throws {
        guard let row = store.volume(session.id), !row.pendingRemoval,
              !store.activeReaders.contains(row.id) else { throw LibraryError.changedIndex }
        row.opened = .now
        if row.shelf == .wishlist || row.shelf == .unread { row.assign(.reading) }
        try store.save()
        store.activeReaders.insert(session.id)
        reading = session
    }

    private func open(_ book: Book) {
        guard !loading else { return }
        loading = true
        Task {
            defer { loading = false }
            do {
                let session = try await reader.open(book, position: store.volume(book.id)?.locator)
                guard let row = store.volume(book.id), !row.pendingRemoval else { throw LibraryError.changedIndex }
                try store.update([session.book])
                refreshedCover = (session.id, UUID())
                try present(session)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
