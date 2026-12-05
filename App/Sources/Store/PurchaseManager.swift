import Foundation
import Observation
import StoreKit

/// Handles the one-time "Pro" in-app purchase (non-consumable, no subscription).
@MainActor
@Observable
final class PurchaseManager {
    enum PurchaseOutcome: Equatable {
        case purchased
        case cancelled
        case pending
        case failed(String)
    }

    private(set) var isPro: Bool
    private(set) var product: Product?
    private(set) var isLoadingProduct = false
    private(set) var isPurchasing = false
    private(set) var productUnavailable = false

    let productID: String

    @ObservationIgnored private var updatesTask: Task<Void, Never>?
    @ObservationIgnored private let defaults: UserDefaults
    private static let cacheKey = "proUnlocked"

    /// Product ID from Info.plist (`MTLSProProductID`, set via `PRO_PRODUCT_ID` in the xcconfig).
    static var defaultProductID: String {
        if let id = Bundle.main.object(forInfoDictionaryKey: "MTLSProProductID") as? String, !id.isEmpty {
            return id
        }
        return (Bundle.main.bundleIdentifier ?? "de.example.mtlsbrowser") + ".pro"
    }

    /// - Parameter forcedPro: fixed state without StoreKit (UI tests, previews).
    init(productID: String = PurchaseManager.defaultProductID,
         defaults: UserDefaults = .standard,
         forcedPro: Bool? = nil,
         autoStart: Bool = true) {
        self.productID = productID
        self.defaults = defaults
        // The cached value avoids a flash of "free" UI on launch; StoreKit is the source of truth.
        isPro = forcedPro ?? defaults.bool(forKey: Self.cacheKey)
        if forcedPro == nil, autoStart {
            start()
        }
    }

    func allowsAdding(_ limit: ProLimit, existing: Int) -> Bool {
        FreeTierPolicy.allowsAdding(limit, existing: existing, isPro: isPro)
    }

    func start() {
        guard updatesTask == nil else { return }
        updatesTask = Task { [weak self] in
            for await update in Transaction.updates {
                await self?.handle(update)
            }
        }
        Task {
            await refreshEntitlements()
            await loadProduct()
        }
    }

    func loadProduct() async {
        guard product == nil, !isLoadingProduct else { return }
        isLoadingProduct = true
        defer { isLoadingProduct = false }
        do {
            product = try await Product.products(for: [productID]).first
            productUnavailable = product == nil
        } catch {
            productUnavailable = true
        }
    }

    func refreshEntitlements() async {
        var unlocked = false
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result,
               transaction.productID == productID,
               transaction.revocationDate == nil {
                unlocked = true
            }
        }
        setPro(unlocked)
    }

    func purchase() async -> PurchaseOutcome {
        if product == nil {
            productUnavailable = false
            await loadProduct()
        }
        guard let product else {
            return .failed(String(localized: "The App Store is not reachable right now. Please try again later."))
        }
        isPurchasing = true
        defer { isPurchasing = false }
        do {
            switch try await product.purchase() {
            case .success(.verified(let transaction)):
                await transaction.finish()
                await refreshEntitlements()
                return isPro ? .purchased : .failed(String(localized: "The purchase could not be verified."))
            case .success(.unverified):
                return .failed(String(localized: "The purchase could not be verified."))
            case .pending:
                return .pending
            case .userCancelled:
                return .cancelled
            @unknown default:
                return .cancelled
            }
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    /// Asks the App Store for past purchases. Returns a message for the user.
    func restore() async -> String {
        do {
            try await AppStore.sync()
        } catch StoreKitError.userCancelled {
            return String(localized: "Restoring was cancelled.")
        } catch {
            return error.localizedDescription
        }
        await refreshEntitlements()
        return isPro
            ? String(localized: "Pro was restored.")
            : String(localized: "No Pro purchase was found for this Apple Account.")
    }

    private func handle(_ update: VerificationResult<Transaction>) async {
        if case .verified(let transaction) = update {
            await transaction.finish()
        }
        await refreshEntitlements()
    }

    private func setPro(_ value: Bool) {
        if isPro != value { isPro = value }
        defaults.set(value, forKey: Self.cacheKey)
    }
}
