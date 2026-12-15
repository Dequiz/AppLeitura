import CloudKit
import Foundation

struct CloudBook: Identifiable {
    let id: String
    let title: String
    let tag: String?
}

struct CloudCopy {
    let state: ReadingSnapshot
    let record: CKRecord?
    let file: URL?
    let needsMigration: Bool

    init(state: ReadingSnapshot, record: CKRecord?, file: URL?, needsMigration: Bool = false) {
        self.state = state
        self.record = record
        self.file = file
        self.needsMigration = needsMigration
    }
}

@MainActor protocol CloudBackend {
    func accountID() async throws -> String
    func reconcileProfile(_ local: ReaderProfile) async throws -> ReaderProfile
    func catalog() async throws -> [CloudBook]
    func fetch(_ digest: String, includeFile: Bool) async throws -> CloudCopy?
    func save(_ state: ReadingSnapshot, book: Book, digest: String, previous: CloudCopy?) async throws -> CloudBook
    func remove(_ digest: String) async throws
}

struct PrivateCloud: CloudBackend {
    let identifier: String
    private var container: CKContainer { CKContainer(identifier: identifier) }
    var db: CKDatabase { container.privateCloudDatabase }
    private let type = "LeituraBook"
    private let zoneID = CKRecordZone.ID(zoneName: "LeituraZone", ownerName: CKCurrentUserDefaultName)

    func accountID() async throws -> String {
        guard try await container.accountStatus() == .available else { throw CKError(.notAuthenticated) }
        return try await container.userRecordID().recordName
    }

    /// Usa uma zona própria com recordZoneChanges para listar livros sem depender de índices Queryable no CloudKit Console.
    func catalog() async throws -> [CloudBook] {
        var token: CKServerChangeToken?
        var booksByID: [String: CloudBook] = [:]
        while true {
            try Task.checkCancellation()
            let page: (
                modificationResultsByID: [CKRecord.ID: Result<CKDatabase.RecordZoneChange.Modification, any Error>],
                deletions: [CKDatabase.RecordZoneChange.Deletion],
                changeToken: CKServerChangeToken,
                moreComing: Bool
            )
            do {
                page = try await db.recordZoneChanges(inZoneWith: zoneID, since: token, desiredKeys: ["title"])
            } catch let error as CKError where error.code == .zoneNotFound || error.code == .userDeletedZone {
                return []
            }
            for (_, result) in page.modificationResultsByID {
                let record = try result.get().record
                guard record.recordType == type else { continue }
                let item = summary(record)
                booksByID[item.id] = item
            }
            for deletion in page.deletions {
                booksByID.removeValue(forKey: deletion.recordID.recordName)
            }
            guard page.moreComing else { break }
            token = page.changeToken
        }
        return booksByID.values.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private func summary(_ record: CKRecord) -> CloudBook {
        CloudBook(id: record.recordID.recordName, title: record["title"] as? String ?? "Livro",
                  tag: record.recordChangeTag)
    }

    func fetch(_ digest: String, includeFile: Bool) async throws -> CloudCopy? {
        if let copy = try await fetchRecord(id: CKRecord.ID(recordName: digest, zoneID: zoneID),
                                            includeFile: includeFile, preserveRecord: true) {
            return copy
        }
        // Fallback de leitura para registros legados salvos na zona padrão antes da migração para LeituraZone.
        return try await fetchRecord(id: CKRecord.ID(recordName: digest),
                                     includeFile: includeFile, preserveRecord: false)
    }

    private func fetchRecord(id key: CKRecord.ID, includeFile: Bool, preserveRecord: Bool) async throws -> CloudCopy? {
        let results: [CKRecord.ID: Result<CKRecord, any Error>]
        do {
            results = try await db.records(for: [key], desiredKeys: includeFile ? nil : ["state", "title"])
        } catch let error as CKError where error.code == .zoneNotFound || error.code == .userDeletedZone {
            return nil
        }
        guard let result = results[key] else { throw CocoaError(.fileReadUnknown) }
        let record: CKRecord
        do { record = try result.get() }
        catch let error as CKError where error.code == .unknownItem || error.code == .zoneNotFound || error.code == .userDeletedZone {
            return nil
        }
        guard record.recordType == type, let url = (record["state"] as? CKAsset)?.fileURL else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let data = try await Task.detached { try Data(contentsOf: url) }.value
        let state = try JSONDecoder().decode(ReadingSnapshot.self, from: data)
        try state.validate()
        return CloudCopy(state: state, record: preserveRecord ? record : nil,
                         file: (record["epub"] as? CKAsset)?.fileURL,
                         needsMigration: !preserveRecord)
    }

    func save(_ state: ReadingSnapshot, book: Book, digest: String, previous: CloudCopy?) async throws -> CloudBook {
        let record = previous?.record ?? CKRecord(recordType: type, recordID: .init(recordName: digest, zoneID: zoneID))
        if previous?.record == nil { record["epub"] = CKAsset(fileURL: book.file) }
        let temp = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        let data = try JSONEncoder().encode(state)
        try await Task.detached { try data.write(to: temp, options: .atomic) }.value
        record["state"] = CKAsset(fileURL: temp)
        record["title"] = book.title
        try Task.checkCancellation()
        // O change tag da leitura anterior impede substituir uma edição concorrente.
        let saved = try await saveEnsuringZone(record)
        return summary(saved)
    }

    private func saveEnsuringZone(_ record: CKRecord) async throws -> CKRecord {
        do {
            return try await performSave(record)
        } catch let error as CKError where error.code == .zoneNotFound || error.code == .userDeletedZone {
            _ = try await db.save(CKRecordZone(zoneID: zoneID))
            return try await performSave(record)
        }
    }

    private func performSave(_ record: CKRecord) async throws -> CKRecord {
        let response = try await db.modifyRecords(saving: [record], deleting: [],
                                                  savePolicy: .ifServerRecordUnchanged, atomically: false)
        guard let result = response.saveResults[record.recordID] else { throw CocoaError(.fileWriteUnknown) }
        return try result.get()
    }

    func remove(_ digest: String) async throws {
        do {
            _ = try await db.deleteRecord(withID: .init(recordName: digest, zoneID: zoneID))
        } catch let error as CKError where error.code == .unknownItem || error.code == .zoneNotFound || error.code == .userDeletedZone {}
        do {
            _ = try await db.deleteRecord(withID: .init(recordName: digest))
        } catch let error as CKError where error.code == .unknownItem {}
    }
}
