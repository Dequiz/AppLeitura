import CryptoKit
import Foundation

/// Isola a leitura em disco e o cálculo do hash da interface.
actor BookFiles {
    func copyAndHash(from source: URL, to destination: URL) throws -> String {
        try Task.checkCancellation()
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }

        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        try FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        // Só assumimos a propriedade do arquivo se ele ainda não existia.
        try Data().write(to: destination, options: .withoutOverwriting)
        do {
            let output = try FileHandle(forWritingTo: destination)
            defer { try? output.close() }
            let digest = try digest(of: input, copyingTo: output)
            try output.synchronize()
            return digest
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    func hashIfPresent(at url: URL) throws -> String? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        return try digest(of: input)
    }

    func discardCopy(at url: URL) throws {
        try FileManager.default.removeItem(at: url)
    }

    private func digest(of input: FileHandle, copyingTo output: FileHandle? = nil) throws -> String {
        var hash = SHA256()
        while true {
            try Task.checkCancellation()
            guard let chunk = try input.read(upToCount: 1_048_576), !chunk.isEmpty else { break }
            try output?.write(contentsOf: chunk)
            hash.update(data: chunk)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

extension BookFiles {
    func removeLocalFiles(book: URL, id: UUID) throws {
        for url in [URL.cachesDirectory.appending(path: "Covers/\(id).jpg"), book] {
            do { try FileManager.default.removeItem(at: url) }
            catch CocoaError.fileNoSuchFile { continue }
        }
    }
}
