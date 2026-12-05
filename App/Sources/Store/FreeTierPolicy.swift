import Foundation

/// Things the free version limits. Pro removes every limit.
enum ProLimit: String, Identifiable, CaseIterable {
    case clientCertificates
    case trustAnchors

    var id: String { rawValue }

    /// How many items the free version may hold.
    var freeAllowance: Int { 1 }
}

/// Pure rules, kept separate from StoreKit so they can be unit-tested.
/// Items above the limit (e.g. after a refund) keep working; only adding is blocked.
enum FreeTierPolicy {
    static func allowsAdding(_ limit: ProLimit, existing: Int, isPro: Bool) -> Bool {
        isPro || existing < limit.freeAllowance
    }
}
