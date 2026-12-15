import SwiftUI
import ReadiumNavigator

struct Appearance: View {
    let fixed: Bool
    @AppStorage("fontSize") var size = 1.0
    @AppStorage("theme") var theme = Theme.light
    @AppStorage("family") var family = "Original"
    @AppStorage("lines") var lines = 1.5
    @AppStorage("margins") var margins = 1.0
    @AppStorage("scroll") var scroll = false
    @AppStorage("pageTurn") var pageTurn = true
    @Environment(\.dismiss) private var dismiss

    static var pageTurnEnabled: Bool {
        UserDefaults.standard.object(forKey: "pageTurn") as? Bool ?? true
    }

    static func current() -> EPUBPreferences {
        let d = UserDefaults.standard
        let family = d.string(forKey: "family")
        return EPUBPreferences(
            fontFamily: family == "Serifada" ? .serif : family == "Sem serifa" ? .sansSerif : nil,
            fontSize: d.object(forKey: "fontSize") as? Double ?? 1,
            lineHeight: d.object(forKey: "lines") as? Double,
            pageMargins: d.object(forKey: "margins") as? Double,
            publisherStyles: d.object(forKey: "lines") == nil ? nil : false,
            scroll: d.bool(forKey: "scroll"),
            theme: Theme(rawValue: d.string(forKey: "theme") ?? "") ?? .light
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                if fixed { Text("Este EPUB tem layout fixo. Algumas opções de aparência não se aplicam.") }
                Picker("Tema", selection: $theme) {
                    Text("Claro").tag(Theme.light)
                    Text("Sépia").tag(Theme.sepia)
                    Text("Escuro").tag(Theme.dark)
                }
                Section("Texto") {
                    Picker("Fonte", selection: $family) {
                        ForEach(["Original", "Serifada", "Sem serifa"], id: \.self) { Text($0) }
                    }
                    Stepper("Tamanho: \(size.formatted(.percent))", value: $size, in: 0.75...2, step: 0.125)
                    Stepper("Entrelinhas: \(lines, specifier: "%.1f")", value: $lines, in: 1...2.5, step: 0.1)
                    Stepper("Margens: \(margins, specifier: "%.1f")", value: $margins, in: 0.5...2, step: 0.25)
                    Toggle("Rolagem vertical", isOn: $scroll)
                    Toggle("Animação de virar página", isOn: $pageTurn)
                        .disabled(scroll)
                }.disabled(fixed)
                Button("Restaurar padrão") {
                    for key in ["fontSize", "theme", "family", "lines", "margins", "scroll", "pageTurn"] {
                        UserDefaults.standard.removeObject(forKey: key)
                    }
                }
            }.navigationTitle("Aparência")
                .toolbar { Button("Concluir") { dismiss() } }
        }
    }
}
