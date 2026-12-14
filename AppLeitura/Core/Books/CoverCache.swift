import Foundation
import ReadiumShared
import UIKit

/// Serializes thumbnail I/O away from the main actor. The EPUB remains the source of truth.
actor CoverCache {
    static let shared = CoverCache()
    private let directory = URL.cachesDirectory.appending(path: "Covers", directoryHint: .isDirectory)

    private func url(for id: UUID) -> URL {
        directory.appending(path: "\(id).jpg")
    }

    func image(for id: UUID) -> UIImage? {
        guard let data = try? Data(contentsOf: url(for: id)),
              let image = UIImage(data: data) else { return nil }
        return image.preparingForDisplay()
    }

    func prepare(for id: UUID, from publication: Publication) async {
        guard image(for: id) == nil else { return }
        do {
            let size = CGSize(width: 300, height: 450)
            guard let cover = try await publication.coverFitting(maxSize: size).get(),
                  let data = cover.jpegData(compressionQuality: 0.85) else { return }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: url(for: id), options: .atomic)
        } catch {
            // A missing thumbnail must never prevent opening a valid book.
            #if DEBUG
            print("Miniatura indisponível: \(error.localizedDescription)")
            #endif
        }
    }
}
