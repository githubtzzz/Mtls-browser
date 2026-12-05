import Foundation
import Observation
import SwiftData

struct SiteRuleItem: Identifiable, Equatable {
    let id: UUID
    let pattern: SiteRulePattern
    /// nil = no certificate.
    let identityFingerprint: String?
    let createdAt: Date

    var action: SiteRuleAction {
        identityFingerprint.map { .use(fingerprint: $0) } ?? .noCertificate
    }
}

struct ProfileItem: Identifiable, Equatable, Hashable {
    let id: UUID
    let name: String
    /// Certificate used for every site in this profile (overrides rules).
    let identityFingerprint: String?
    let createdAt: Date
}

/// Pro configuration: site rules and browser profiles (SwiftData).
@MainActor
@Observable
final class SiteConfigStore {
    private(set) var rules: [SiteRuleItem] = []
    private(set) var profiles: [ProfileItem] = []
    private(set) var lastError: String?

    /// Pro (bought or in trial). Rules and profile certificates only apply while active.
    var isActive = true

    /// Called after every local change (used by iCloud sync).
    @ObservationIgnored var onChange: (() -> Void)?

    @ObservationIgnored private let context: ModelContext

    init(context: ModelContext) {
        self.context = context
        reload()
    }

    func reload() {
        do {
            let ruleRecords = try context.fetch(FetchDescriptor<SiteRule>(sortBy: [SortDescriptor(\.createdAt)]))
            rules = ruleRecords.compactMap { record in
                guard case .success(let pattern) = SiteRulePattern.parse(record.pattern) else { return nil }
                return SiteRuleItem(id: record.id, pattern: pattern,
                                    identityFingerprint: record.identityFingerprint, createdAt: record.createdAt)
            }
            .sorted { $0.pattern.normalized < $1.pattern.normalized }
            let profileRecords = try context.fetch(FetchDescriptor<BrowserProfile>(sortBy: [SortDescriptor(\.createdAt)]))
            profiles = profileRecords.map {
                ProfileItem(id: $0.id, name: $0.name, identityFingerprint: $0.identityFingerprint, createdAt: $0.createdAt)
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    // MARK: - Resolution

    /// What to do for a host, or nil if neither the profile nor a rule decides (or Pro is not active).
    func resolve(hostKey: String, profileID: UUID?) -> SiteRuleAction? {
        guard isActive else { return nil }
        if let profileID, let fingerprint = profile(withID: profileID)?.identityFingerprint {
            return .use(fingerprint: fingerprint)
        }
        return SiteRuleResolver.resolve(hostKey: hostKey,
                                        rules: rules.map { SiteRuleResolver.Candidate(pattern: $0.pattern, action: $0.action) })
    }

    func matchingRule(forHostKey hostKey: String) -> SiteRuleItem? {
        rules.filter { $0.pattern.matches(hostKey: hostKey) }.max { $0.pattern.specificity < $1.pattern.specificity }
    }

    // MARK: - Rules

    /// Adds or updates a rule. A second rule with the same pattern replaces the first.
    func saveRule(id: UUID?, pattern: SiteRulePattern, identityFingerprint: String?) {
        perform {
            let text = pattern.normalized
            let all = try self.context.fetch(FetchDescriptor<SiteRule>())
            for duplicate in all where duplicate.pattern == text && duplicate.id != id {
                self.context.delete(duplicate)
            }
            if let id, let existing = all.first(where: { $0.id == id }) {
                existing.pattern = text
                existing.identityFingerprint = identityFingerprint
            } else {
                self.context.insert(SiteRule(pattern: text, identityFingerprint: identityFingerprint))
            }
        }
    }

    func deleteRule(id: UUID) {
        perform {
            try self.context.delete(model: SiteRule.self, where: #Predicate { $0.id == id })
        }
    }

    // MARK: - Profiles

    func profile(withID id: UUID) -> ProfileItem? {
        profiles.first { $0.id == id }
    }

    @discardableResult
    func addProfile(name: String, identityFingerprint: String?) -> ProfileItem? {
        let record = BrowserProfile(name: Self.cleanName(name), identityFingerprint: identityFingerprint)
        perform { self.context.insert(record) }
        return profile(withID: record.id)
    }

    func updateProfile(id: UUID, name: String, identityFingerprint: String?) {
        perform {
            guard let record = try self.profileRecord(id) else { return }
            record.name = Self.cleanName(name)
            record.identityFingerprint = identityFingerprint
        }
    }

    /// Only removes the metadata; the caller removes the website data store (`BrowserModel.deleteProfile`).
    func deleteProfile(id: UUID) {
        perform {
            try self.context.delete(model: BrowserProfile.self, where: #Predicate { $0.id == id })
        }
    }

    private func profileRecord(_ id: UUID) throws -> BrowserProfile? {
        var descriptor = FetchDescriptor<BrowserProfile>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    private static func cleanName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? String(localized: "Profile") : trimmed
    }

    // MARK: - Sync

    var syncRules: [SyncSnapshot.Rule] {
        rules.map { .init(id: $0.id, pattern: $0.pattern.normalized, identityFingerprint: $0.identityFingerprint,
                          createdAt: $0.createdAt) }
    }

    var syncProfiles: [SyncSnapshot.Profile] {
        profiles.map { .init(id: $0.id, name: $0.name, identityFingerprint: $0.identityFingerprint,
                             createdAt: $0.createdAt) }
    }

    /// Replaces rules and profiles with synced ones. Returns IDs of profiles that were removed.
    @discardableResult
    func applySynced(rules newRules: [SyncSnapshot.Rule], profiles newProfiles: [SyncSnapshot.Profile]) -> [UUID] {
        var removedProfiles: [UUID] = []
        perform(notify: false) {
            try self.context.delete(model: SiteRule.self)
            for rule in newRules {
                self.context.insert(SiteRule(id: rule.id, pattern: rule.pattern,
                                             identityFingerprint: rule.identityFingerprint, createdAt: rule.createdAt))
            }
            let existing = try self.context.fetch(FetchDescriptor<BrowserProfile>())
            let wanted = Dictionary(newProfiles.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for record in existing {
                if let synced = wanted[record.id] {
                    record.name = synced.name
                    record.identityFingerprint = synced.identityFingerprint
                } else {
                    removedProfiles.append(record.id)
                    self.context.delete(record)
                }
            }
            let existingIDs = Set(existing.map(\.id))
            for profile in newProfiles where !existingIDs.contains(profile.id) {
                self.context.insert(BrowserProfile(id: profile.id, name: profile.name,
                                                   identityFingerprint: profile.identityFingerprint,
                                                   createdAt: profile.createdAt))
            }
        }
        return removedProfiles
    }

    private func perform(notify: Bool = true, _ work: () throws -> Void) {
        lastError = nil
        do {
            try work()
            try context.save()
        } catch {
            lastError = error.localizedDescription
        }
        reload()
        if notify { onChange?() }
    }
}
