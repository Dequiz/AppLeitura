import AuthenticationServices
import Foundation
import Observation
import Security

/// Guarda apenas o identificador opaco fornecido pela Apple, sem tokens ou dados de contato.
struct AppleIdentityStore {
    private let item: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: Bundle.main.bundleIdentifier ?? "AppLeitura",
        kSecAttrAccount as String: "apple.user"
    ]

    func read() throws -> String? {
        var query = item
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data,
              let value = String(data: data, encoding: .utf8), !value.isEmpty else {
            throw CocoaError(.fileReadUnknown)
        }
        return value
    }

    func write(_ user: String?) throws {
        guard let user else {
            let status = SecItemDelete(item as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw CocoaError(.fileWriteUnknown) }
            return
        }
        let attributes: [String: Any] = [
            kSecValueData as String: Data(user.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let status = SecItemUpdate(item as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            let newItem = item.merging(attributes) { _, new in new }
            guard SecItemAdd(newItem as CFDictionary, nil) == errSecSuccess else { throw CocoaError(.fileWriteUnknown) }
        } else if status != errSecSuccess { throw CocoaError(.fileWriteUnknown) }
    }
}

@Observable final class AppleSession {
    enum State { case welcome, guest, authenticated, offline }
    private(set) var state: State
    private(set) var error: String?
    private let defaults: UserDefaults
    private let read: () throws -> String?
    private let write: (String?) throws -> Void
    private let check: (String) async throws -> ASAuthorizationAppleIDProvider.CredentialState
    private var revision = 0
    private static let mode = "apple.session.mode"

    init(defaults: UserDefaults = .standard,
         read: @escaping () throws -> String? = AppleIdentityStore().read,
         write: @escaping (String?) throws -> Void = AppleIdentityStore().write,
         check: @escaping (String) async throws -> ASAuthorizationAppleIDProvider.CredentialState = {
             try await ASAuthorizationAppleIDProvider().credentialState(forUserID: $0)
         }) {
        self.defaults = defaults
        self.read = read
        self.write = write
        self.check = check
        switch defaults.string(forKey: Self.mode) {
        case "guest": state = .guest
        case "apple": state = .offline
        default: state = .welcome
        }
    }

    func continueLocally() {
        revision += 1
        defaults.set("guest", forKey: Self.mode)
        error = nil
        state = .guest
    }

    func finish(_ result: Result<ASAuthorization, Error>) {
        switch result {
        case .success(let authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential else {
                error = "Não foi possível confirmar sua Conta Apple."
                return
            }
            accept(credential.user)
        case .failure(let failure):
            error = (failure as? ASAuthorizationError)?.code == .canceled ? nil :
                "Não foi possível entrar com a Apple. Verifique a Conta Apple nos Ajustes e tente novamente."
        }
    }

    func accept(_ user: String) {
        guard !user.isEmpty else { error = "Identificação inválida."; return }
        do {
            try write(user)
            revision += 1
            defaults.set("apple", forKey: Self.mode)
            error = nil
            state = .authenticated
        } catch { self.error = "Não foi possível guardar a sessão no dispositivo." }
    }

    func refresh() async {
        guard state == .authenticated || state == .offline else { return }
        revision += 1
        let current = revision
        do {
            guard let user = try read() else { signOut(); return }
            let status = try await check(user)
            guard current == revision, !Task.isCancelled else { return }
            if status == .authorized {
                error = nil
                state = .authenticated
            } else { signOut() }
        } catch {
            guard current == revision, !Task.isCancelled else { return }
            state = .offline
            self.error = "Não foi possível verificar sua conta. A leitura local continua disponível."
        }
    }

    func signOut() {
        revision += 1
        defaults.removeObject(forKey: Self.mode)
        state = .welcome
        error = nil
        do { try write(nil) }
        catch { self.error = "Sessão encerrada. Não foi possível limpar o identificador no dispositivo." }
    }
}
