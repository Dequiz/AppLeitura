import Foundation
import ReadiumShared
import ReadiumStreamer
import ReadiumNavigator
import SwiftUI

struct Book: Identifiable, Codable, Equatable {
    let id: UUID
    let title: String
    var authors: [String]? = nil
    var sha256: String?

    var file: URL {
        URL.applicationSupportDirectory.appending(path: "Books/\(id).epub")
    }

    var positionKey: String { "position.\(id)" }
}

struct Reading: Identifiable {
    let book: Book
    let navigator: EPUBNavigatorViewController
    let initialPreferences: EPUBPreferences
    var id: UUID { book.id }
}

struct LoadedBook {
    let book: Book
    let publication: Publication
}

enum ImportResult {
    case added(LoadedBook)
    case duplicate(Book)
}

enum LibraryError: LocalizedError {
    case invalidEPUB, protectedEPUB, changedIndex

    var errorDescription: String? {
        switch self {
        case .invalidEPUB: "O arquivo não é um EPUB válido."
        case .protectedEPUB: "Este livro tem proteção DRM. Escolha um EPUB sem DRM."
        case .changedIndex: "A biblioteca mudou durante a importação. Tente novamente."
        }
    }
}

final class EPUBReader {
    private let files = BookFiles()
    private let client = DefaultHTTPClient()
    private lazy var retriever = AssetRetriever(httpClient: client)
    private lazy var opener = PublicationOpener(
        parser: DefaultPublicationParser(
            httpClient: client,
            assetRetriever: retriever,
            pdfFactory: DefaultPDFDocumentFactory()
        )
    )

    /// O índice só é alterado depois de validar a publicação ou localizar uma cópia existente.
    func importBook(
        from source: URL, library: [Book], save: ([Book]) throws -> Void
    ) async throws -> ImportResult {
        var book = Book(id: UUID(), title: source.deletingPathExtension().lastPathComponent)
        let digest = try await files.copyAndHash(from: source, to: book.file)
        if let existing = library.first(where: { $0.sha256 == digest }) {
            try await files.discardCopy(at: book.file)
            try Task.checkCancellation()
            return .duplicate(existing)
        }
        book.sha256 = digest
        let outcome: ImportResult
        do {
            try Task.checkCancellation()
            var index = library
            if let existing = try await legacyDuplicate(of: digest, in: &index) {
                try Task.checkCancellation()
                try save(index)
                outcome = .duplicate(existing)
            } else {
                let loaded = try await loadPublication(for: book)
                try Task.checkCancellation()
                await CoverCache.shared.prepare(for: book.id, from: loaded.publication)
                try Task.checkCancellation()
                try save([loaded.book] + index)
                outcome = .added(loaded)
            }
        } catch {
            try? await files.discardCopy(at: book.file)
            throw error
        }

        if case .duplicate = outcome {
            try await files.discardCopy(at: book.file)
        }
        return outcome
    }

    private func legacyDuplicate(of digest: String, in index: inout [Book]) async throws -> Book? {
        // Só leia arquivos antigos quando os hashes já conhecidos não bastarem.
        for i in index.indices where index[i].sha256 == nil {
            try Task.checkCancellation()
            index[i].sha256 = try await files.hashIfPresent(at: index[i].file)
            if index[i].sha256 == digest { return index[i] }
        }
        return nil
    }

    private func loadPublication(for book: Book) async throws -> LoadedBook {
        guard let url = FileURL(url: book.file) else { throw CocoaError(.fileReadInvalidFileName) }
        guard case .success(let asset) = await retriever.retrieve(url: url),
              asset.format.conformsTo(.epub),
              case .success(let publication) = await opener.open(asset: asset, allowUserInteraction: false),
              publication.conforms(to: .epub), !publication.readingOrder.isEmpty else {
            throw LibraryError.invalidEPUB
        }
        guard !publication.isProtected, !publication.isRestricted,
              !publication.readingOrder.contains(where: { $0.properties.encryption != nil }) else {
            throw LibraryError.protectedEPUB
        }
        let title = publication.metadata.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let authors = publication.metadata.authors
            .map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let updated = Book(
            id: book.id,
            title: title.flatMap { $0.isEmpty ? nil : $0 } ?? book.title,
            authors: authors.isEmpty ? book.authors : authors,
            sha256: book.sha256
        )
        return LoadedBook(book: updated, publication: publication)
    }

    func open(_ book: Book, position: String? = nil) async throws -> Reading {
        let loaded = try await loadPublication(for: book)
        await CoverCache.shared.prepare(for: book.id, from: loaded.publication)
        return try makeReading(for: loaded, position: position)
    }

    func makeReading(for loaded: LoadedBook, position: String? = nil) throws -> Reading {
        let book = loaded.book
        let location = try position.map { try Locator(jsonString: $0) }
        let preferences = Appearance.current()
        let navigator = try EPUBNavigatorViewController(
            publication: loaded.publication, initialLocation: location,
            config: .init(preferences: preferences)
        )
        return Reading(book: book, navigator: navigator, initialPreferences: preferences)
    }
}

struct EPUBView: UIViewControllerRepresentable {
    let reading: Reading
    let preferences: EPUBPreferences
    let pageTurn: Bool
    let onLocation: (Locator, Bool) -> Void
    @Binding var errorMessage: String?

    func makeCoordinator() -> Coordinator {
        let coordinator = Coordinator(onLocation: onLocation, error: $errorMessage)
        coordinator.preferences = reading.initialPreferences
        return coordinator
    }

    func makeUIViewController(context: Context) -> PageTurnContainerViewController {
        reading.navigator.delegate = context.coordinator
        let container = PageTurnContainerViewController(navigator: reading.navigator)
        applyPageTurnSettings(to: container)
        return container
    }

    func updateUIViewController(_ controller: PageTurnContainerViewController, context: Context) {
        applyPageTurnSettings(to: controller)
        guard context.coordinator.preferences != preferences else { return }
        context.coordinator.preferences = preferences
        controller.navigator.submitPreferences(preferences)
    }

    private func applyPageTurnSettings(to controller: PageTurnContainerViewController) {
        controller.isPageTurnEnabled = pageTurn
        controller.isScrollMode = preferences.scroll == true
        controller.paperColor = switch preferences.theme {
        case .dark: UIColor(red: 0.07, green: 0.07, blue: 0.07, alpha: 1)
        case .sepia: UIColor(red: 0.98, green: 0.95, blue: 0.89, alpha: 1)
        default: .systemBackground
        }
    }

    final class Coordinator: EPUBNavigatorDelegate {
        let onLocation: (Locator, Bool) -> Void
        let error: Binding<String?>
        var preferences: EPUBPreferences?

        init(onLocation: @escaping (Locator, Bool) -> Void, error: Binding<String?>) {
            self.onLocation = onLocation
            self.error = error
        }

        func navigator(_ navigator: Navigator, locationDidChange locator: Locator) {
            guard let epub = navigator as? EPUBNavigatorViewController else { return }
            report(locator, epub)
        }

        func navigator(_ navigator: any ViewportObservingNavigator, viewportDidChange viewport: NavigatorViewport?) {
            guard let epub = navigator as? EPUBNavigatorViewController, let locator = epub.currentLocation,
                  viewport != nil else { return }
            report(locator, epub)
        }

        private func report(_ locator: Locator, _ epub: EPUBNavigatorViewController) {
            let last = epub.viewport?.resources.last
            let finished = ReadingProgress.atEnd(
                lastVisible: last?.href.string, lastChapter: epub.publication.readingOrder.last?.url().string,
                upperBound: last?.progression.upperBound
            )
            onLocation(locator, finished)
        }

        func navigator(_ navigator: Navigator, presentError error: NavigatorError) {
            self.error.wrappedValue = error.localizedDescription
        }
    }
}

enum ReadingProgress {
    static func atEnd(lastVisible: String?, lastChapter: String?, upperBound: Double?) -> Bool {
        guard let lastVisible, lastVisible == lastChapter, let upperBound else { return false }
        return upperBound >= 1 - 0.000001
    }
}
