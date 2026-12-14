import CloudKit
import Foundation
import Observation

struct CloudBook: Identifiable {
    let id: String
    let title: String
}

@Observable final class CloudLibrary {
    private(set) var catalog: [CloudBook] = []
    private(set) var busy = false
    private(set) var message: String?
    private let identifier = Bundle.main.object(forInfoDictionaryKey: "CloudContainer") as? String
    var configured: Bool { identifier?.hasPrefix("iCloud.") == true }
    private let type = "LeituraBook"

    enum Action {
        case list, sync(UUID), download(String), remove(String)
    }

    func run(_ action: Action, store: LibraryStore) async {
        guard configured, let identifier, !busy else { return }
        busy = true
        defer { busy = false }
        message = nil
        do {
            let container = CKContainer(identifier: identifier)
            guard try await container.accountStatus() == .available else {
                message = "Verifique sua conta do iCloud nos Ajustes."
                return
            }
            let db = container.privateCloudDatabase
            switch action {
            case .list: break
            case .sync(let id):
                try await sync(id, store: store, db: db)
            case .download(let digest):
                let record = try await db.record(for: .init(recordName: digest))
                guard let file = (record["epub"] as? CKAsset)?.fileURL,
                      try await BookFiles().hashIfPresent(at: file) == digest else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                let state = try await readState(record)
                let books = store.books
                let result = try await EPUBReader().importBook(from: file, library: books) { next in
                    guard books == store.books else { throw LibraryError.changedIndex }
                    try store.update(next)
                }
                let id: UUID
                switch result {
                case .added(let loaded): id = loaded.book.id
                case .duplicate(let book): id = book.id
                }
                guard let row = store.volume(id) else { throw LibraryError.changedIndex }
                try store.apply(state, to: row)
            case .remove(let digest):
                _ = try await db.deleteRecord(withID: .init(recordName: digest))
                catalog.removeAll { $0.id == digest }
            }
            if case .list = action { try await list(db) }
            message = "Operação concluída."
        } catch let error as CKError where error.code == .serverRecordChanged {
            message = "Outro aparelho atualizou o livro. Sincronize novamente para combinar as alterações."
        } catch {
            message = "Não foi possível concluir. \(error.localizedDescription) Tente novamente."
        }
    }

    private func list(_ db: CKDatabase) async throws {
        let query = CKQuery(recordType: type, predicate: NSPredicate(value: true))
        var page = try await db.records(matching: query, desiredKeys: ["title"])
        var books = [CloudBook]()
        while true {
            for (id, result) in page.matchResults {
                let record = try result.get()
                books.append(CloudBook(id: id.recordName, title: record["title"] as? String ?? "Livro"))
            }
            guard let cursor = page.queryCursor else { break }
            page = try await db.records(continuingMatchFrom: cursor, desiredKeys: ["title"])
        }
        catalog = books.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private func readState(_ record: CKRecord) async throws -> ReadingSnapshot {
        guard let url = (record["state"] as? CKAsset)?.fileURL else { throw CocoaError(.fileReadCorruptFile) }
        let data = try await Task.detached { try Data(contentsOf: url) }.value
        return try JSONDecoder().decode(ReadingSnapshot.self, from: data)
    }

    private func sync(_ id: UUID, store: LibraryStore, db: CKDatabase) async throws {
        guard let row = store.volume(id), !row.pendingRemoval, !store.activeReaders.contains(id) else {
            throw LibraryError.changedIndex
        }
        let file = row.book.file
        guard let digest = try await BookFiles().hashIfPresent(at: file),
              row.digest == nil || row.digest == digest else { throw CocoaError(.fileReadCorruptFile) }
        row.digest = digest
        try store.save()
        let key = CKRecord.ID(recordName: digest)
        let record: CKRecord
        let remote: ReadingSnapshot?
        // A sincronização de metadados não precisa baixar novamente o EPUB.
        let results = try await db.records(for: [key], desiredKeys: ["state", "title"])
        guard let result = results[key] else { throw CocoaError(.fileReadUnknown) }
        switch result {
        case .success(let existing):
            record = existing
            remote = try await readState(record)
        case .failure(let error):
            guard (error as? CKError)?.code == .unknownItem else { throw error }
            record = CKRecord(recordType: type, recordID: key)
            record["epub"] = CKAsset(fileURL: file)
            remote = nil
        }
        guard store.volume(id) === row, !row.pendingRemoval, !store.activeReaders.contains(id) else {
            throw LibraryError.changedIndex
        }
        var snapshot = try store.snapshot(row)
        if let remote { try snapshot.merge(remote) }
        let temp = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        let data = try JSONEncoder().encode(snapshot)
        try await Task.detached { try data.write(to: temp, options: .atomic) }.value
        record["state"] = CKAsset(fileURL: temp)
        record["title"] = row.title
        _ = try await db.save(record)
        guard store.volume(id) === row else { throw LibraryError.changedIndex }
        try store.apply(snapshot, to: row)
        catalog.removeAll { $0.id == digest }
        catalog.append(CloudBook(id: digest, title: row.title))
    }
}
