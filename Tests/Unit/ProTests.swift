import StoreKitTest
import XCTest
@testable import MTLSBrowser

final class FreeTierPolicyTests: XCTestCase {
    func testFreeVersionAllowsOneOfEach() {
        for limit in ProLimit.allCases {
            XCTAssertTrue(FreeTierPolicy.allowsAdding(limit, existing: 0, isPro: false))
            XCTAssertFalse(FreeTierPolicy.allowsAdding(limit, existing: 1, isPro: false))
            XCTAssertFalse(FreeTierPolicy.allowsAdding(limit, existing: 5, isPro: false))
        }
    }

    func testProHasNoLimit() {
        for limit in ProLimit.allCases {
            XCTAssertTrue(FreeTierPolicy.allowsAdding(limit, existing: 1, isPro: true))
            XCTAssertTrue(FreeTierPolicy.allowsAdding(limit, existing: 500, isPro: true))
        }
    }
}

@MainActor
final class PurchaseManagerTests: XCTestCase {
    private static let productID = "de.example.mtlsbrowser.pro"

    func testForcedStateDoesNotNeedStoreKit() {
        let defaults = UserDefaults(suiteName: "pro-\(UUID().uuidString)")!
        XCTAssertTrue(PurchaseManager(productID: Self.productID, defaults: defaults, forcedPro: true).isPro)
        let free = PurchaseManager(productID: Self.productID, defaults: defaults, forcedPro: false)
        XCTAssertFalse(free.isPro)
        XCTAssertTrue(free.allowsAdding(.clientCertificates, existing: 0))
        XCTAssertFalse(free.allowsAdding(.clientCertificates, existing: 1))
    }

    func testPurchaseAndRefundWithLocalStoreKit() async throws {
        let session: SKTestSession
        do {
            session = try SKTestSession(configurationFileNamed: "Products")
        } catch {
            throw XCTSkip("StoreKit test session unavailable: \(error)")
        }
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()

        let defaults = UserDefaults(suiteName: "pro-\(UUID().uuidString)")!
        let manager = PurchaseManager(productID: Self.productID, defaults: defaults, autoStart: false)
        await manager.refreshEntitlements()
        XCTAssertFalse(manager.isPro)

        await manager.loadProduct()
        let product = try XCTUnwrap(manager.product, "Product from Products.storekit not found")
        XCTAssertEqual(product.type, .nonConsumable)

        let outcome = await manager.purchase()
        XCTAssertEqual(outcome, .purchased)
        XCTAssertTrue(manager.isPro)
        XCTAssertTrue(defaults.bool(forKey: "proUnlocked"))

        // A refund revokes the entitlement.
        let transaction = try XCTUnwrap(session.allTransactions().first)
        try session.refundTransaction(identifier: transaction.identifier)
        await manager.refreshEntitlements()
        XCTAssertFalse(manager.isPro)
        session.clearTransactions()
    }
}
