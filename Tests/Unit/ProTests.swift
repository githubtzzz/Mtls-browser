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

    func testTrialLastsSevenDays() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let day: TimeInterval = 86_400
        XCTAssertFalse(FreeTierPolicy.isTrialActive(startedAt: nil, now: start))
        XCTAssertTrue(FreeTierPolicy.isTrialActive(startedAt: start, now: start))
        XCTAssertEqual(FreeTierPolicy.trialDaysLeft(startedAt: start, now: start), 7)
        XCTAssertEqual(FreeTierPolicy.trialDaysLeft(startedAt: start, now: start + 6.5 * day), 1)
        XCTAssertTrue(FreeTierPolicy.isTrialActive(startedAt: start, now: start + 7 * day - 1))
        XCTAssertFalse(FreeTierPolicy.isTrialActive(startedAt: start, now: start + 7 * day))
        XCTAssertEqual(FreeTierPolicy.trialDaysLeft(startedAt: start, now: start + 8 * day), 0)
        // Setting the clock far back does not count as an active trial.
        XCTAssertFalse(FreeTierPolicy.isTrialActive(startedAt: start, now: start - day))
    }

    func testReminderOneDayBeforeTrialEnds() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let day: TimeInterval = 86_400
        XCTAssertEqual(FreeTierPolicy.reminderDate(startedAt: start, now: start), start + 6 * day)
        XCTAssertNil(FreeTierPolicy.reminderDate(startedAt: start, now: start + 6.5 * day))
    }

    func testFreeChoicePrefersUserPickThenOldest() {
        let old = Date(timeIntervalSince1970: 1_000)
        let new = Date(timeIntervalSince1970: 2_000)
        let items = [(id: "b", importedAt: new), (id: "a", importedAt: old)]
        XCTAssertEqual(FreeTierPolicy.freeChoice(items, preferred: nil), "a")
        XCTAssertEqual(FreeTierPolicy.freeChoice(items, preferred: "b"), "b")
        XCTAssertEqual(FreeTierPolicy.freeChoice(items, preferred: "deleted"), "a")
        XCTAssertNil(FreeTierPolicy.freeChoice([], preferred: "b"))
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
    private static let trialID = "de.example.mtlsbrowser.trial7"

    private func makeSession() throws -> SKTestSession {
        let session: SKTestSession
        do {
            session = try SKTestSession(configurationFileNamed: "Products")
        } catch {
            throw XCTSkip("StoreKit test session unavailable: \(error)")
        }
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
        addTeardownBlock { session.clearTransactions() }
        return session
    }

    private func makeManager() -> (PurchaseManager, UserDefaults) {
        let defaults = UserDefaults(suiteName: "pro-\(UUID().uuidString)")!
        let manager = PurchaseManager(productID: Self.productID, trialProductID: Self.trialID,
                                      defaults: defaults, autoStart: false)
        return (manager, defaults)
    }

    func testForcedStateDoesNotNeedStoreKit() {
        let defaults = UserDefaults(suiteName: "pro-\(UUID().uuidString)")!
        XCTAssertTrue(PurchaseManager(productID: Self.productID, defaults: defaults, forcedPro: true).isPro)
        let free = PurchaseManager(productID: Self.productID, defaults: defaults, forcedPro: false)
        XCTAssertFalse(free.isPro)
        XCTAssertTrue(free.allowsAdding(.clientCertificates, existing: 0))
        XCTAssertFalse(free.allowsAdding(.clientCertificates, existing: 1))
    }

    func testPurchaseAndRefundWithLocalStoreKit() async throws {
        let session = try makeSession()
        let (manager, defaults) = makeManager()
        await manager.refreshEntitlements()
        XCTAssertFalse(manager.isPro)

        await manager.loadProducts()
        let product = try XCTUnwrap(manager.product, "Product from Products.storekit not found")
        XCTAssertEqual(product.type, .nonConsumable)
        XCTAssertTrue(manager.canStartTrial)

        let outcome = await manager.purchase()
        XCTAssertEqual(outcome, .purchased)
        XCTAssertTrue(manager.isPurchased)
        XCTAssertTrue(manager.isPro)
        XCTAssertFalse(manager.canStartTrial)
        XCTAssertTrue(defaults.bool(forKey: "proUnlocked"))

        // A refund revokes the entitlement.
        let transaction = try XCTUnwrap(session.allTransactions().first)
        try session.refundTransaction(identifier: transaction.identifier)
        // The refund reaches the entitlements asynchronously.
        for _ in 0..<40 where manager.isPro {
            try await Task.sleep(for: .milliseconds(250))
            await manager.refreshEntitlements()
        }
        XCTAssertFalse(manager.isPro)
    }

    func testTrialUnlocksProOnce() async throws {
        _ = try makeSession()
        let (manager, _) = makeManager()
        var reported: [Bool] = []
        manager.onProChange = { reported.append($0) }
        await manager.loadProducts()
        XCTAssertNotNil(manager.trialProduct, "Trial product from Products.storekit not found")
        XCTAssertEqual(manager.trialProduct?.price, 0)

        let outcome = await manager.startTrial()
        XCTAssertEqual(outcome, .purchased)
        XCTAssertTrue(manager.isPro)
        XCTAssertTrue(manager.isTrialActive)
        XCTAssertFalse(manager.isPurchased)
        XCTAssertFalse(manager.canStartTrial)
        XCTAssertEqual(manager.trialDaysLeft, 7)
        XCTAssertEqual(reported.last, true)
    }
}
