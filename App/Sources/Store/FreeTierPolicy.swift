import Foundation

/// Things the free version limits. Pro (bought or in the trial) removes every limit.
enum ProLimit: String, Identifiable, CaseIterable {
    case clientCertificates
    case trustAnchors

    var id: String { rawValue }

    /// How many items the free version may hold and use.
    var freeAllowance: Int { 1 }
}

/// Pure rules, kept separate from StoreKit and the keychain so they can be unit-tested.
enum FreeTierPolicy {
    static let trialDays = 7

    static func allowsAdding(_ limit: ProLimit, existing: Int, isPro: Bool) -> Bool {
        isPro || existing < limit.freeAllowance
    }

    // MARK: Trial

    static func trialEnd(startedAt start: Date) -> Date {
        start.addingTimeInterval(TimeInterval(trialDays * 24 * 60 * 60))
    }

    static func isTrialActive(startedAt start: Date?, now: Date = Date()) -> Bool {
        guard let start else { return false }
        return now >= start.addingTimeInterval(-300) && now < trialEnd(startedAt: start)
    }

    /// Whole days left, rounded up ("1 day left" on the last day); 0 when over.
    static func trialDaysLeft(startedAt start: Date?, now: Date = Date()) -> Int {
        guard let start, isTrialActive(startedAt: start, now: now) else { return 0 }
        let seconds = trialEnd(startedAt: start).timeIntervalSince(now)
        return max(1, Int((seconds / 86_400).rounded(.up)))
    }

    /// When to remind the user: one day before the end, or nil if that moment has passed.
    static func reminderDate(startedAt start: Date, now: Date = Date()) -> Date? {
        let date = trialEnd(startedAt: start).addingTimeInterval(-86_400)
        return date > now ? date : nil
    }

    // MARK: Locking

    /// Without Pro only one item of a kind is used: the one the user picked, otherwise the oldest.
    /// The others stay stored (locked) and become usable again with Pro.
    static func freeChoice(_ items: [(id: String, importedAt: Date)], preferred: String?) -> String? {
        if let preferred, items.contains(where: { $0.id == preferred }) {
            return preferred
        }
        return items.min { ($0.importedAt, $0.id) < ($1.importedAt, $1.id) }?.id
    }
}
