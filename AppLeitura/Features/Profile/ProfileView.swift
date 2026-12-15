import Charts
import SwiftUI

struct ProfileView: View {
    let store: LibraryStore
    @Environment(AppleSession.self) private var session
    @Environment(CloudLibrary.self) private var cloud
    @Environment(Membership.self) private var membership
    @State private var settings = false
    @State private var history = false
    @State private var editing = false
    @State private var draft = ""

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 60)) { time in
                let metrics = ProfileMetrics(store: store, now: time.date)
                List {
                    Section {
                        HStack(spacing: 15) {
                            ProfilePhoto(store: store)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(store.profile.displayName).font(Brand.title)
                                Text(membership.premium ? "Leitura Plus" : "Plano gratuito").font(.subheadline)
                                Text(session.state == .authenticated ? "Conta Apple" : "Perfil local")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Editar") { draft = store.profile.name; editing = true }.buttonStyle(.borderless)
                        }
                        if cloud.busy || cloud.checking { BookLoading("Sincronizando…") }
                        if cloud.connected {
                            Label(cloud.automatic ? "Sincronização automática" : "Sincronização manual", systemImage: "icloud")
                            if let date = cloud.lastSync {
                                LabeledContent("Última atualização", value: date.formatted(date: .abbreviated, time: .shortened))
                            }
                        }
                        if let message = cloud.message { Text(message).font(.footnote) }
                    }
                    Section("Meta de hoje") {
                        ProgressView(value: min(Double(metrics.todayMinutes) / Double(store.profile.goal), 1)) {
                            Text("\(metrics.todayMinutes) de \(store.profile.goal) minutos").font(.headline)
                        }
                        Stepper("Meta diária · \(store.profile.goal) min", value: Binding(
                            get: { store.profile.goal }, set: { value in store.editProfile { $0.goal = value } }
                        ), in: 1...240)
                    }
                    Section("Últimos 7 dias · minutos") {
                        if !metrics.pastWeek.contains(where: { $0.minutes > 0 }) {
                            Label("Seu gráfico aparecerá após o primeiro minuto de leitura da semana.", systemImage: "chart.bar")
                                .foregroundStyle(.secondary)
                        } else {
                            Chart(metrics.pastWeek) { day in
                                BarMark(x: .value("Dia", day.id, unit: .day), y: .value("Minutos", day.minutes))
                                    .foregroundStyle(Color.accentColor.gradient).cornerRadius(5)
                            }
                            .chartXAxis { AxisMarks(values: .stride(by: .day)) { _ in AxisValueLabel(format: .dateTime.weekday(.narrow)) } }
                            .frame(height: 156).padding(.vertical, 8)
                        }
                    }
                    Section("Visão geral") {
                        LabeledContent("Tempo de leitura", value: "\(metrics.totalMinutes / 60) h \(metrics.totalMinutes % 60) min")
                        LabeledContent("Dias ativos", value: "\(metrics.activeDays)")
                        LabeledContent("Sequência atual", value: "\(metrics.streak) dias")
                        LabeledContent("Melhor sequência", value: "\(metrics.longestStreak) dias")
                        LabeledContent("Sessões", value: "\(metrics.sessions)")
                        LabeledContent("Livros lidos", value: "\(metrics.finished)")
                        LabeledContent("Em leitura", value: "\(metrics.reading)")
                        LabeledContent("Marca-páginas", value: "\(metrics.pagesMarked)")
                        LabeledContent("Destaques", value: "\(metrics.highlights)")
                        Button("Ver histórico") { history = true }
                    }
                    Section("Conquistas") {
                        badge("Primeiro livro", "Conclua um livro", metrics.finished > 0)
                        badge("Ritmo de leitura", "Leia ao menos um minuto por três dias seguidos", metrics.longestStreak >= 3)
                        badge("Uma hora entre páginas", "Acumule 60 minutos", metrics.totalMinutes >= 60)
                    }
                }
            }
            .navigationTitle("Perfil")
            .toolbar { Button("Ajustes", systemImage: "gearshape") { settings = true } }
            .sheet(isPresented: $history) { HistoryView(store: store) }
            .sheet(isPresented: $settings) { SettingsView(store: store) }
            .alert("Nome do perfil", isPresented: $editing) {
                TextField("Como quer ser chamado?", text: $draft)
                Button("Cancelar", role: .cancel) {}
                Button("Salvar") {
                    store.editProfile { $0.name = String(draft.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40)) }
                }
            }
        }
    }

    private func badge(_ title: String, _ detail: String, _ earned: Bool) -> some View {
        Label {
            VStack(alignment: .leading) {
                Text(title).font(.headline)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: earned ? "medal.fill" : "lock.fill").foregroundStyle(earned ? Color.orange : .secondary)
                .accessibilityLabel(earned ? "Conquistado" : "Bloqueado")
        }
    }
}
