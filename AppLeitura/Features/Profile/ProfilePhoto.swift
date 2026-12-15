import ImageIO
import PhotosUI
import SwiftUI

enum Portrait {
    nonisolated static func thumbnail(_ data: Data) throws -> Data {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 640
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let side = min(image.width, image.height)
        let crop = CGRect(x: (image.width - side) / 2, y: (image.height - side) / 2, width: side, height: side)
        guard let square = image.cropping(to: crop) else { throw CocoaError(.fileReadCorruptFile) }
        // Recrie o JPEG sem copiar o EXIF ou as coordenadas da foto original.
        let bytes = NSMutableData()
        guard let output = CGImageDestinationCreateWithData(bytes, "public.jpeg" as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(output, square, [kCGImageDestinationLossyCompressionQuality: 0.78] as CFDictionary)
        guard CGImageDestinationFinalize(output), bytes.length <= 350_000 else { throw CocoaError(.fileWriteUnknown) }
        return bytes as Data
    }
}

struct ProfilePhoto: View {
    let store: LibraryStore
    @State private var item: PhotosPickerItem?
    @State private var picking = false
    @State private var failed = false
    @State private var removing = false

    var body: some View {
        Menu {
            Button("Escolher foto", systemImage: "photo") { picking = true }
            if store.profile.photo != nil {
                Button("Remover foto", systemImage: "trash", role: .destructive) { removing = true }
            }
        } label: {
            ZStack {
                Circle().fill(Brand.ink.gradient)
                if let data = store.profile.photo, let image = UIImage(data: data) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Text(String(store.profile.displayName.prefix(1)).uppercased())
                        .font(.title.bold()).foregroundStyle(.white)
                }
            }
            .frame(width: 68, height: 68).clipShape(Circle())
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "camera.fill").font(.caption).foregroundStyle(.white)
                    .padding(6).background(Brand.ink, in: Circle())
                    .overlay(Circle().stroke(Color(uiColor: .secondarySystemGroupedBackground), lineWidth: 2))
            }
        }
        .accessibilityLabel("Editar foto do perfil")
        .photosPicker(isPresented: $picking, selection: $item, matching: .images)
        .confirmationDialog("Remover a foto do perfil?", isPresented: $removing, titleVisibility: .visible) {
            Button("Remover foto", role: .destructive) { store.editProfile { $0.photo = nil } }
        }
        .alert("Não foi possível carregar a foto", isPresented: $failed) {
            Button("OK") {}
        } message: { Text("Tente outra imagem ou verifique se ela está disponível no aparelho.") }
        .task(id: item) {
            guard let item else { return }
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                let jpeg = try await Task.detached(priority: .userInitiated) { try Portrait.thumbnail(data) }.value
                try Task.checkCancellation()
                store.editProfile { $0.photo = jpeg }
            } catch {
                guard !Task.isCancelled else { return }
                failed = true
            }
            self.item = nil
        }
    }
}
