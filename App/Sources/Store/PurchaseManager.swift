import Foundation
import Observation
import StoreKit

/// Handles the one-time "Pro" purchase and the free 7-day trial.
///
/// Both are non-consumable products: Pro (paid) and "7-Day Trial" (free, App Store
/// guideline 3.1.1). The trial's start is the transaction's purchase date, so it is tied
/// to the Apple Account and does not restart after reinstalling the app.
@MainActor
@Observable
final class PurchaseManager {
    enum PurchaseOutcome: Equatable {
        case purchased
        case cancelled
        case pending
        case failed(String)
    }

    /// Pro was bought.
    private(set) var isPurchased: Bool
    /// When the free trial was started, if ever.
    private(set) var trialStartedAt: Date?
    /// Bought or in the trial. Everything that gates features looks at this.
    private(set) var isPro: Bool = false

    private(set) var product: Product?
    private(set) var trialProduct: Product?
    private(set) var isLoadingProducts = false
    private(set) var isPurchasing = false
    private(set) var productUnavailable = false

    let productID: String
    let trialProductID: String

    /// Called whenever `isPro` changes (used to lock/unlock certificates).
    @ObservationIgnored var onProChange: ((Bool) -> Void)?
    /// Reminder before the trial ends; nil in tests.
    @ObservationIgnored var reminder: TrialReminder?

    @ObservationIgnored private var updatesTask: Task<Void, Never>?
    @ObservationIgnored private var expiryTask: Task<Void, Never>?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let forced: Bool
    private static let purchasedKey = "proUnlocked"
    private static let trialKey = "proTrialStartedAt"

    nonisolated static var defaultProductID: String {
        infoValue("MTLSProProductID") ?? (Bundle.main.bundleIdentifier ?? "de.example.mtlsbrowser") + ".pro"
    }

    nonisolated static var defaultTrialProductID: String {
        infoValue("MTLSTrialProductID") ?? (Bundle.main.bundleIdentifier ?? "de.example.mtlsbrowser") + ".trial7"
    }

    nonisolated private static func infoValue(_ key: String) -> String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String, !value.isEmpty else { return nil }
        return value
    }

    /// - Parameter forcedPro: fixed state without StoreKit (UI tests, previews).
    init(productID: String = PurchaseManager.defaultProductID,
         trialProductID: String = PurchaseManager.defaultTrialProductID,
         defaults: UserDefaults = .standard,
         forcedPro: Bool? = nil,
         autoStart: Bool = true) {
        self.productID = productID
        self.trialProductID = trialProductID
        self.defaults = defaults
        forced = forcedPro != nil
        if let forcedPro {
            isPurchased = forcedPro
            trialStartedAt = nil
        } else {
            // Cached values avoid a flash of "free" UI on launch; StoreKit is the source of truth.
            isPurchased = defaults.bool(forKey: Self.purchasedKey)
            trialStartedAt = defaults.object(forKey: Self.trialKey) as? Date
        }
        updateState()
        if !forced, autoStart {
            start()
        }
    }

    // MARK: State

    var isTrialActive: Bool {
        !isPurchased && FreeTierPolicy.isTrialActive(startedAt: trialStartedAt)
    }

    /// The trial can be started once per Apple Account.
    var canStartTrial: Bool {
        !isPurchased && trialStartedAt == nil && trialProduct != nil
    }

    var trialHasEnded: Bool {
        !isPurchased && trialStartedAt != nil && !isTrialActive
    }

    var trialDaysLeft: Int {
        FreeTierPolicy.trialDaysLeft(startedAt: trialStartedAt)
    }

    var trialEndDate: Date? {
        trialStartedAt.map(FreeTierPolicy.trialEnd(startedAt:))
    }

    func allowsAdding(_ limit: ProLimit, existing: Int) -> Bool {
        FreeTierPolicy.allowsAdding(limit, existing: existing, isPro: isPro)
    }

    /// Re-evaluates the trial (call when the app becomes active).
    func updateState() {
        let value = isPurchased || FreeTierPolicy.isTrialActive(startedAt: trialStartedAt)
        if value != isPro {
            isPro = value
        }
        onProChange?(value)
        scheduleTrialExpiry()
    }

    private func scheduleTrialExpiry() {
        expiryTask?.cancel()
        guard isTrialActive, let end = trialEndDate else { return }
        let delay = max(1, end.timeIntervalSinceNow + 1)
        expiryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.updateState()
        }
    }

    // MARK: StoreKit

    func start() {
        guard !forced, updatesTask == nil else { return }
        updatesTask = Task { [weak self] in
            for await update in Transaction.updates {
                await self?.handle(update)
            }
        }
        Task {
            await refreshEntitlements()
            await loadProducts()
        }
    }

    func loadProducts() async {
        guard !forced, product == nil || trialProduct == nil, !isLoadingProducts else { return }
        isLoadingProducts = true
        defer { isLoadingProducts = false }
        do {
            let products = try await Product.products(for: [productID, trialProductID])
            product = products.first { $0.id == productID }
            trialProduct = products.first { $0.id == trialProductID }
            productUnavailable = product == nil
        } catch {
            productUnavailable = true
        }
    }

    func refreshEntitlements() async {
        guard !forced else { return }
        var purchased = false
        var trialStart: Date?
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result, transaction.revocationDate == nil else { continue }
            if transaction.productID == productID {
                purchased = true
            } else if transaction.productID == trialProductID {
                trialStart = transaction.originalPurchaseDate
            }
        }
        isPurchased = purchased
        trialStartedAt = trialStart
        defaults.set(purchased, forKey: Self.purchasedKey)
        defaults.set(trialStart, forKey: Self.trialKey)
        updateState()
        await reminder?.update(trialStartedAt: trialStartedAt, isTrialActive: isTrialActive)
    }

    func purchase() async -> PurchaseOutcome {
        await buy { $0.product }
    }

    func startTrial() async -> PurchaseOutcome {
        let outcome = await buy { $0.trialProduct }
        if outcome == .purchased, let reminder {
            await reminder.requestPermission()
            await reminder.update(trialStartedAt: trialStartedAt, isTrialActive: isTrialActive)
        }
        return outcome
    }

    private func buy(_ pick: (PurchaseManager) -> Product?) async -> PurchaseOutcome {
        if pick(self) == nil {
            productUnavailable = false
            await loadProducts()
        }
        guard let product = pick(self) else {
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
        return isPurchased
            ? String(localized: "Pro was restored.")
            : String(localized: "No Pro purchase was found for this Apple Account.")
    }

    private func handle(_ update: VerificationResult<Transaction>) async {
        if case .verified(let transaction) = update {
            await transaction.finish()
        }
        await refreshEntitlements()
    }
}
