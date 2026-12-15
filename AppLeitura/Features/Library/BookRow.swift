import SwiftUI

struct BookRow: View {
    let row: Volume
    let refresh: UUID?
    var body: some View {
        HStack(spacing: 14) {
            BookCover(book: row.book, refresh: refresh, compact: true).frame(width: 58, height: 87)
            VStack(alignment: .leading, spacing: 5) {
                Text(row.title).font(Brand.headline)
                if let authors = row.authors, !authors.isEmpty {
                    Text(authors.joined(separator: ", ")).font(.subheadline).foregroundStyle(.secondary)
                }
                Text(row.shelf.status).font(.caption).foregroundStyle(.secondary)
                ProgressView(value: row.displayProgress)
            }
            Spacer(minLength: 0)
            Text(row.percentage).font(.subheadline).monospacedDigit()
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
