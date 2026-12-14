import SwiftUI
import StoreKit

struct SettingsView: View {
    let store: LibraryStore
    @Environment(Membership.self) private var membership
    @Environment(AdService.self) private var ads
    @Environment(CloudLibrary.self) private var cloud
    @Environment(\.dismiss) private var dismiss
    @State private var managing = false
    @State private var removing: CloudBook?

    var body: some View {
        NavigationStack {
            List {
                Section("Leitura Plus") {
                    Label("Biblioteca sem anúncios", systemImage: "rectangle.slash")
                    Label("Análise dos últimos 7 e 30 dias", systemImage: "chart.bar")
                    if membership.premium {
                        Button("Gerenciar assinatura") { managing = true }
                    } else {
                        ForEach(membership.products, id: \.id) { product in
                            Button {
                                Task { await membership.purchase(product) }
                            } label: {
                                let period = product.id == Membership.plans.first ? "mês" : "ano"
                                Text("Assinar por \(product.displayPrice) por \(period)")
                            }
                        }
                        if membership.products.isEmpty {
                            Button("Consultar planos") { Task { await membership.load() } }
                        }
                        Text("Renovação automática até o cancelamento. Gerencie sua assinatura nos ajustes da App Store.")
                            .font(.footnote)
                    }
                    Button("Restaurar compras") { Task { await membership.restore() } }
                    if let message = membership.message { Text(message).font(.footnote) }
                    Link("Termos de uso da Apple", destination: URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!)
                    if let address = Bundle.main.object(forInfoDictionaryKey: "PrivacyURL") as? String,
                       let url = URL(string: address), url.scheme == "https" {
                        Link("Política de privacidade", destination: url)
                    }
                }.disabled(membership.busy)
                if ads.privacyOptions {
                    Button("Opções de privacidade dos anúncios") { Task { await ads.showPrivacyOptions() } }
                }
                cloudSections
            }
            .navigationTitle("Ajustes")
            .toolbar { Button("Fechar") { dismiss() } }
            .manageSubscriptionsSheet(isPresented: $managing)
            .task { if !membership.premium { await membership.load() } }
            .confirmationDialog("Excluir do iCloud?", isPresented: .init(
                get: { removing != nil }, set: { if !$0 { removing = nil } }
            ), titleVisibility: .visible, presenting: removing) { book in
                Button("Excluir do iCloud", role: .destructive) { run(.remove(book.id)) }
                Button("Cancelar", role: .cancel) {}
            } message: { book in
                Text("O EPUB, as anotações e as sessões de “\(book.title)” serão apagados do iCloud. Cópias locais serão mantidas.")
            }
        }
    }

    private func run(_ action: CloudLibrary.Action) {
        Task { await cloud.run(action, store: store) }
    }

    @ViewBuilder private var cloudSections: some View {
        Section("iCloud") {
            if cloud.configured {
                Text("Sincronize um livro para enviar o EPUB, a posição, as marcações e o histórico ao seu iCloud privado e combinar alterações. Repita após ler em outro aparelho.")
                    .font(.footnote)
                Button("Buscar livros no iCloud") { run(.list) }
                if cloud.busy { ProgressView("Sincronizando…") }
                if let message = cloud.message { Text(message) }
            } else {
                Text("O iCloud ainda não foi configurado nesta versão. Sua biblioteca continua disponível offline.")
            }
        }.disabled(cloud.busy)
        if cloud.configured {
            Section("Sincronizar livro deste aparelho") {
                ForEach(store.volumes.filter { !$0.pendingRemoval }) { row in
                    Button(row.title, systemImage: "arrow.triangle.2.circlepath.icloud") { run(.sync(row.id)) }
                }
            }.disabled(cloud.busy)
            Section("Disponíveis no iCloud") {
                ForEach(cloud.catalog) { book in
                    Button(book.title, systemImage: "icloud.and.arrow.down") { run(.download(book.id)) }
                        .swipeActions {
                            Button("Excluir", role: .destructive) { removing = book }
                        }
                }
            }.disabled(cloud.busy)
        }
    }
}
