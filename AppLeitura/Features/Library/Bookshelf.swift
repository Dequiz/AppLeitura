import SwiftUI

struct BookCover: View {
    let book: Book
    let refresh: UUID?
    var compact = false
    @State private var thumbnail: UIImage?

    private var tint: Color {
        let palette: [Color] = Brand.covers
        return palette[Int(book.id.uuid.0) % palette.count]
    }

    var body: some View {
        ZStack {
            if let thumbnail {
                Image(uiImage: thumbnail).resizable().scaledToFit()
            } else {
                RoundedRectangle(cornerRadius: 6).fill(tint.gradient)
                VStack(spacing: 8) {
                    Image(systemName: "book.closed.fill").font(.title2)
                    if !compact && !book.title.isEmpty {
                        ViewThatFits {
                            Text(book.title).font(.headline).fontDesign(.serif)
                                .multilineTextAlignment(.center).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                            EmptyView()
                        }
                    }
                }.foregroundStyle(.white).padding(8)
            }
        }
        .aspectRatio(2 / 3, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .shadow(color: .black.opacity(0.14), radius: 4, y: 2)
        .accessibilityHidden(true)
        .task(id: refresh) {
            let image = await CoverCache.shared.image(for: book.id)
            guard !Task.isCancelled else { return }
            thumbnail = image
        }
    }
}

struct BookTile: View {
    let row: Volume
    let refresh: UUID?
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            BookCover(book: row.book, refresh: refresh)
            Text(row.title).font(Brand.headline).lineLimit(2, reservesSpace: true)
            if let author = row.authors?.first {
                Text(author).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            HStack {
                ProgressView(value: row.displayProgress)
                Text(row.percentage).font(.caption.weight(.medium)).monospacedDigit()
            }
        }
        .multilineTextAlignment(.leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(row.title), \(row.status), \(row.percentage)")
    }
}
