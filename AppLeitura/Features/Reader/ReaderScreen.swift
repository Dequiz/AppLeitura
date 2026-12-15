import SwiftData
import SwiftUI
import ReadiumShared
import ReadiumNavigator
import UIKit

private enum Panel: String, Identifiable {
    case appearance, outline, marks, edit
    var id: String { rawValue }
}

struct ReaderScreen: View {
    let reading: Reading
    let store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var panel: Panel?
    @State private var message: String?
    @State private var clock = ReadingClock()
    @State private var preferences = Appearance.current()
    @State private var pageTurn = Appearance.pageTurnEnabled
    @State private var toc: [ReadiumShared.Link] = []
    @State private var editing: Passage?
    @State private var note = ""
    @State private var color = "Amarelo"
    @State private var pendingMark: Passage?
    @State private var pendingLink: ReadiumShared.Link?
    @State private var saved = false

    private var nav: EPUBNavigatorViewController { reading.navigator }
    private var row: Volume? { store.volume(reading.id) }
    private var marks: [Passage] { store.passages.filter { $0.bookID == reading.id } }

    var body: some View {
        NavigationStack {
            EPUBView(reading: reading, preferences: preferences, pageTurn: pageTurn, onLocation: moved, errorMessage: $message)
                .navigationTitle(reading.book.title)
                .navigationBarTitleDisplayMode(.inline)
                .simultaneousGesture(TapGesture().onEnded { tick(activity: true) })
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Fechar") { dismiss() }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Aparência", systemImage: "textformat.size") { panel = .appearance }
                    }
                }
                .safeAreaInset(edge: .bottom) {
                    HStack {
                        Button("Sumário", systemImage: "list.bullet") { panel = .outline }
                        Spacer()
                        Button(saved ? "Ver marcações" : "Adicionar marca-página", systemImage: saved ? "bookmark.fill" : "bookmark") {
                            create(highlight: false)
                        }
                        Spacer()
                        Text((row?.progress ?? 0).formatted(.percent.precision(.fractionLength(0...2)).rounded(rule: .down))).monospacedDigit()
                        Spacer()
                        Button("Destacar seleção", systemImage: "highlighter") { create(highlight: true) }
                        Spacer()
                        Button("Marcações", systemImage: "books.vertical") { panel = .marks }
                    }.labelStyle(.iconOnly).padding(.horizontal).frame(minHeight: 48).background(.bar)
                }
                .sheet(item: $panel, onDismiss: afterPanel) { selected in
                    if selected == .appearance {
                        Appearance(fixed: nav.publication.metadata.layout == .fixed)
                    } else {
                        NavigationStack {
                            panelContent(selected)
                                .toolbar { Button("Fechar") { panel = nil } }
                        }
                    }
                }
                .alert("Leitura", isPresented: .init(get: { message != nil }, set: { if !$0 { message = nil } })) {
                    Button("OK") {}
                } message: { Text(message ?? "") }
        }
        .task {
            resume()
            decorate()
            let publication = nav.publication
            let links = (try? await publication.tableOfContents().get()) ?? []
            toc = links.isEmpty ? publication.readingOrder : flatten(links)
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(10)) } catch { return }
                tick()
            }
        }
        .onChange(of: phase) { _, value in
            if value == .active { resume() } else { pause() }
        }
        .onChange(of: panel) { _, value in
            if value != nil { pause() }
        }
        .onDisappear {
            pause()
            store.activeReaders.remove(reading.id)
        }
    }

    private func flatten(_ links: [ReadiumShared.Link]) -> [ReadiumShared.Link] {
        links.flatMap { [$0] + flatten($0.children) }
    }

    @ViewBuilder private func panelContent(_ selected: Panel) -> some View {
        switch selected {
        case .outline:
            List(toc.indices, id: \.self) { index in
                Button(toc[index].title ?? "Parte \(index + 1)") {
                    pendingLink = toc[index]
                    panel = nil
                }
            }.navigationTitle("Sumário")
        case .marks:
            List {
                if marks.isEmpty {
                    ContentUnavailableView("Sem marcações", systemImage: "bookmark",
                        description: Text("Use o marcador ou selecione um trecho e toque no marca-texto."))
                }
                ForEach(marks) { mark in
                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            pendingMark = mark
                            panel = nil
                        } label: {
                            VStack(alignment: .leading) {
                                Label(mark.chapter, systemImage: mark.quote == nil ? "bookmark" : "highlighter")
                                if let quote = mark.quote { Text(quote).lineLimit(4).foregroundStyle(.primary) }
                                if !mark.note.isEmpty { Text(mark.note).font(.callout) }
                                Text(mark.date, style: .date).font(.caption)
                            }
                        }.buttonStyle(.borderless)
                        if mark.quote != nil {
                            Button("Editar destaque · \(mark.color)") { edit(mark) }.buttonStyle(.borderless)
                        }
                    }.swipeActions {
                        Button("Excluir", role: .destructive) {
                            perform {
                                try store.remove(mark)
                                decorate()
                                saved = nav.currentLocation.map { locator in
                                    marks.contains { $0.isBookmark(at: locator) }
                                } ?? false
                            }
                        }
                    }
                }
            }.navigationTitle("Marcações")
        case .edit:
            Form {
                Text(editing?.quote ?? "")
                Picker("Cor", selection: $color) {
                    ForEach(["Amarelo", "Verde", "Rosa"], id: \.self) { Text($0) }
                }
                TextField("Nota opcional", text: $note, axis: .vertical)
                Button("Salvar destaque") {
                    guard let mark = editing else { return }
                    perform {
                        mark.modified = .now
                        mark.note = note
                        mark.color = color
                        if mark.modelContext == nil { try store.add(mark) } else { try store.save() }
                        nav.clearSelection()
                        decorate()
                        panel = nil
                    }
                }
            }.navigationTitle("Destaque")
        case .appearance: EmptyView()
        }
    }

    private func perform(_ work: () throws -> Void) {
        do { try work() }
        catch { panel = nil; message = error.localizedDescription }
    }

    private func moved(_ locator: Locator, _ finished: Bool) {
        guard let row else { return }
        perform {
            let json = try locator.jsonString()
            guard row.reachedEnd != finished || row.locator.flatMap({ try? Locator(jsonString: $0) }) != locator else {
                saved = marks.contains { $0.isBookmark(at: locator) }
                return
            }
            row.locator = json
            row.reachedEnd = finished
            row.positionChanged = .now
            if finished && row.status == Shelf.reading.status { row.assign(.finished) }
            try store.save()
            saved = marks.contains { $0.isBookmark(at: locator) }
            tick(activity: true)
        }
    }

    private func create(highlight: Bool) {
        guard let location = highlight ? nav.currentSelection?.locator : nav.currentLocation else {
            message = highlight ? "Selecione um trecho do livro primeiro." : "Aguarde a página carregar."
            return
        }
        let text = highlight ? location.text.highlight : nil
        if highlight && (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            message = "Selecione um trecho do livro primeiro."
            return
        }
        perform {
            let json = try location.jsonString()
            let mark = Passage(bookID: reading.id, location: json,
                chapter: location.title ?? nav.currentLocation?.title ?? location.href.string,
                quote: text, color: "Amarelo", note: "")
            if highlight { edit(mark) }
            else if !marks.contains(where: { $0.isBookmark(at: location) }) {
                try store.add(mark)
                saved = true
            }
            else { panel = .marks }
        }
    }

    private func edit(_ mark: Passage) {
        editing = mark
        note = mark.note
        color = mark.color
        panel = .edit
    }

    private func decorate() {
        let items: [Decoration] = marks.compactMap { mark in
            guard mark.quote != nil, let location = try? Locator(jsonString: mark.location) else { return nil }
            let tint: UIColor = mark.color == "Verde" ? .systemGreen : mark.color == "Rosa" ? .systemPink : .systemYellow
            return Decoration(id: mark.id.uuidString, locator: location, style: .highlight(tint: tint, isActive: false))
        }
        nav.apply(decorations: items, in: "highlights")
    }

    private func afterPanel() {
        preferences = Appearance.current()
        pageTurn = Appearance.pageTurnEnabled
        resume()
        let mark = pendingMark
        let link = pendingLink
        pendingMark = nil
        pendingLink = nil
        Task {
            if let link {
                if !(await nav.go(to: link, options: .init())) { message = "Não foi possível abrir o capítulo." }
            } else if let mark {
                guard let location = try? Locator(jsonString: mark.location), await nav.go(to: location, options: .init()) else {
                    message = "Não foi possível localizar a marcação."
                    return
                }
            }
        }
    }

    private func resume() {
        if phase == .active && panel == nil { clock.resume(at: .now, progress: row?.progress ?? 0) }
    }

    private func tick(activity: Bool = false) {
        if let row { perform { try clock.tick(at: .now, row: row, store: store, activity: activity) } }
    }

    private func pause() { tick(); clock.pause() }
}
