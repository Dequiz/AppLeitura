import Foundation
import Observation
import StoreKit

@Observable final class Membership {
    static let plans = ["leitura.plus.monthly", "leitura.plus.yearly"]
    private(set) var products: [Product] = []
    private(set) var premium = false
    private(set) var checked = false
    private(set) var busy = false
    private(set) var message: String?
    private var observing = false

    static func grantsAccess(_ id: String, revoked: Date?, upgraded: Bool) -> Bool {
        plans.contains(id) && revoked == nil && !upgraded
    }

    func observe() async {
        guard !observing else { return }
        observing = true
        defer { observing = false }
        for await update in Transaction.updates {
            guard case .verified(let transaction) = update, Self.plans.contains(transaction.productID) else { continue }
            await refresh()
            await transaction.finish()
        }
    }

    func refresh() async {
        var active = false
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result else { continue }
            guard Self.grantsAccess(transaction.productID, revoked: transaction.revocationDate,
                                    upgraded: transaction.isUpgraded) else { continue }
            if let status = await transaction.subscriptionStatus,
               case .verified(let latest) = status.transaction,
               latest.originalID == transaction.originalID {
                guard status.state == .subscribed || status.state == .inGracePeriod else { continue }
            } else if let expiration = transaction.expirationDate, expiration <= .now {
                continue
            }
            active = true
        }
        premium = active
        checked = true
    }

    func load() async {
        guard !busy else { return }
        message = nil
        do {
            products = try await Product.products(for: Self.plans)
                .filter { $0.type == .autoRenewable }.sorted { $0.price < $1.price }
            if products.isEmpty { message = "Planos indisponíveis na loja. Tente novamente mais tarde." }
        } catch { message = error.localizedDescription }
    }

    func purchase(_ product: Product) async {
        guard !busy, Self.plans.contains(product.id) else { return }
        busy = true
        defer { busy = false }
        message = nil
        do {
            switch try await product.purchase() {
            case .success(.verified(let transaction)):
                await refresh()
                await transaction.finish()
            case .success(.unverified): message = "Não foi possível verificar a compra."
            case .pending: message = "Aguardando aprovação da compra."
            case .userCancelled: break
            @unknown default: message = "Compra indisponível."
            }
        } catch { message = error.localizedDescription }
    }

    func restore() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            try await AppStore.sync()
            await refresh()
            message = premium ? "Assinatura restaurada." : "Nenhuma assinatura ativa encontrada."
        } catch { message = error.localizedDescription }
    }
}
