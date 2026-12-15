import XCTest
import ReadiumNavigator
import ReadiumShared
import SwiftUI
import UIKit
import StoreKitTest
import StoreKit
@testable import AppLeitura

@MainActor final class ReaderTests: XCTestCase {
    func testRenderedLastPageOfExample() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let store = try LibraryStore(container: LibraryStore.container(memory: true),
                                     defaults: UserDefaults(suiteName: UUID().uuidString)!)
        let reader = EPUBReader()
        let file = try XCTUnwrap(Bundle.main.url(forResource: "Exemplo", withExtension: "epub"))
        let result = try await reader.importBook(from: file, library: [], save: store.update)
        guard case .added(let loaded) = result else { return XCTFail("Importação") }
        defer {
            window.isHidden = true
            window.rootViewController = nil
            try? FileManager.default.removeItem(at: loaded.book.file)
        }
        let row = try XCTUnwrap(store.volume(loaded.book.id))
        let position = #"{"href":"c2.xhtml","type":"application/xhtml+xml","locations":{"progression":0,"position":3,"totalProgression":0.6637}}"#
        let reading = try reader.makeReading(for: loaded, position: position)
        window.rootViewController = UIHostingController(rootView: ReaderScreen(reading: reading, store: store))
        window.makeKeyAndVisible()
        for _ in 0..<350 {
            if row.progress == 1 { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertEqual(row.progress, 1)
        let locator = try Locator(jsonString: XCTUnwrap(row.locator))
        XCTAssertEqual(locator.href.string, "c2.xhtml")
        XCTAssertLessThan(try XCTUnwrap(locator.locations.totalProgression), 1)
        let first = try XCTUnwrap(loaded.publication.readingOrder.first)
        let moved = await reading.navigator.go(to: first, options: .init())
        XCTAssertTrue(moved)
        for _ in 0..<50 {
            if row.progress < 1 { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertLessThan(row.progress, 1)
    }

    func testPlusSimulatedSubscriptions() async throws {
        let session = try SKTestSession(configurationFileNamed: "Leitura")
        session.disableDialogs = true
        session.clearTransactions()
        defer { session.clearTransactions() }
        let membership = Membership()
        for id in Membership.plans {
            let purchase = try await session.buyProduct(identifier: id)
            XCTAssertEqual(purchase.productID, id)
            await membership.refresh()
            XCTAssertTrue(membership.premium, id)
            await purchase.finish()
            try session.disableAutoRenewForTransaction(identifier: UInt(purchase.id))
            try await Task.sleep(for: .seconds(1))
            try session.expireSubscription(productIdentifier: id)
            // A expiração no StoreKitTest é propagada de forma assíncrona.
            for _ in 0..<30 {
                await membership.refresh()
                if !membership.premium { break }
                try await Task.sleep(for: .milliseconds(150))
            }
            let state = await purchase.subscriptionStatus?.state
            XCTAssertFalse(membership.premium, "\(id) \(String(describing: state))")
        }
    }

    func testStoreKitLocalPurchase() async throws {
        let session = try SKTestSession(configurationFileNamed: "Leitura")
        session.resetToDefaultState()
        session.disableDialogs = true
        session.storefront = "BRA"
        session.locale = Locale(identifier: "pt_BR")
        session.clearTransactions()
        defer { session.clearTransactions() }
        let membership = Membership()
        for _ in 0..<3 {
            await membership.load()
            if membership.products.count == 2 { break }
            try await Task.sleep(for: .seconds(1))
        }
        XCTAssertEqual(Set(membership.products.map(\.id)), Set(Membership.plans), membership.message ?? "")
        let monthly = try XCTUnwrap(membership.products.first { $0.id == Membership.plans.first })
        await membership.purchase(monthly)
        XCTAssertTrue(membership.premium)
    }
}
