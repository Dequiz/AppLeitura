import AuthenticationServices
import SwiftUI

struct LoginView: View {
    @Environment(AppleSession.self) private var session
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    var fromSettings = false

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 0) {
                    Spacer(minLength: 24)
                    Image("LeituraMark").resizable().scaledToFit()
                        .frame(width: 114, height: 114)
                        .clipShape(RoundedRectangle(cornerRadius: 27, style: .continuous))
                        .accessibilityHidden(true)
                    Text("AppLeitura")
                        .font(.system(.largeTitle, design: .serif, weight: .bold)).padding(.top, 20)
                        .accessibilityAddTraits(.isHeader)
                    Text("Sua biblioteca, sempre com você.")
                        .font(.title3).foregroundStyle(.secondary).padding(.top, 6)
                    Spacer(minLength: 32)
                    VStack(alignment: .leading, spacing: 24) {
                        feature("icloud", "Livros no iCloud", "Acesse sua biblioteca no iPhone e no iPad.")
                        feature("bookmark", "Continue de onde parou", "Sincronize sua posição, destaques e notas.")
                        feature("wifi.slash", "Leitura offline", "Abra os livros deste aparelho mesmo sem internet.")
                    }
                    Spacer(minLength: 40)
                    if let error = session.error {
                        Text(error).font(.callout).foregroundStyle(.red).padding(.bottom, 14)
                    }
                    SignInWithAppleButton(.signIn, onRequest: { request in
                        request.requestedScopes = []
                    }, onCompletion: session.finish)
                    .signInWithAppleButtonStyle(scheme == .dark ? .white : .black)
                    .id(scheme)
                    .frame(height: 54)
                    .clipShape(RoundedRectangle(cornerRadius: 13))
                    Button(fromSettings ? "Cancelar" : "Continuar sem conta") {
                        if fromSettings { dismiss() } else { session.continueLocally() }
                    }.frame(minHeight: 52)
                    Text("Ao entrar, seus livros e dados de leitura serão sincronizados com o iCloud deste aparelho. Você pode desativar a sincronização nos Ajustes.")
                        .foregroundStyle(.secondary).font(.footnote).padding(.bottom, 12)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: 410, minHeight: max(0, geometry.size.height - 32))
                .padding(.horizontal, 28).padding(.vertical, 16)
                .frame(maxWidth: .infinity)
            }
        }
        .background(Color(uiColor: .systemBackground))
        .onChange(of: session.state) { _, state in
            if fromSettings && state == .authenticated { dismiss() }
        }
    }

    private func feature(_ symbol: String, _ title: String, _ subtitle: String) -> some View {
        HStack(spacing: 16) {
            Image(systemName: symbol)
                .font(.title2).foregroundStyle(Color.accentColor).frame(width: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(subtitle).foregroundStyle(.secondary).font(.subheadline)
            }.multilineTextAlignment(.leading)
        }.accessibilityElement(children: .combine)
    }
}
