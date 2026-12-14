import SwiftUI

struct ImportReport: Identifiable {
    let id = UUID()
    var added = 0
    var duplicates: [Book] = []
    var errors: [String] = []
}

struct ImportReportView: View {
    let report: ImportReport
    let open: (Book) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if report.added > 0 {
                    Text("Livros adicionados: \(report.added)")
                }
                if !report.duplicates.isEmpty {
                    Section("Já na biblioteca") {
                        ForEach(report.duplicates) { book in
                            Button {
                                open(book)
                            } label: {
                                Label("Abrir “\(book.title)”", systemImage: "book")
                            }
                        }
                    }
                }
                if !report.errors.isEmpty {
                    Section("Não foi possível abrir") {
                        ForEach(report.errors.indices, id: \.self) { index in
                            Text(report.errors[index])
                        }
                    }
                }
            }
            .navigationTitle("Importação")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fechar") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
