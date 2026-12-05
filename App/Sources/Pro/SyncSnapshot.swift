import Foundation

/// Everything that iCloud sync carries (no private keys: those go through the iCloud Keychain).
struct SyncSnapshot: Codable, Equatable {
    struct Rule: Codable, Equatable {
        var id: UUID
        var pattern: String
        var identityFingerprint: String?
        var createdAt: Date
    }

    struct Profile: Codable, Equatable {
        var id: UUID
        var name: String
        var identityFingerprint: String?
        var createdAt: Date
    }

    var version = 1
    var updatedAt: Date
    var deviceID: String
    var searchEngine: String?
    var restoreTabs: Bool?
    var rules: [Rule]
    var profiles: [Profile]
    /// host key → certificate fingerprint
    var bindings: [String: String]
    /// certificate fingerprint → display name
    var identityNames: [String: String]

    /// Used once, when sync is switched on: keeps everything from both sides, the remote wins conflicts.
    static func merged(local: SyncSnapshot, remote: SyncSnapshot, now: Date = Date()) -> SyncSnapshot {
        var rules = remote.rules
        let remotePatterns = Set(remote.rules.map(\.pattern))
        let remoteRuleIDs = Set(remote.rules.map(\.id))
        rules += local.rules.filter { !remotePatterns.contains($0.pattern) && !remoteRuleIDs.contains($0.id) }

        var profiles = remote.profiles
        let remoteProfileIDs = Set(remote.profiles.map(\.id))
        profiles += local.profiles.filter { !remoteProfileIDs.contains($0.id) }

        return SyncSnapshot(
            updatedAt: now,
            deviceID: local.deviceID,
            searchEngine: remote.searchEngine ?? local.searchEngine,
            restoreTabs: remote.restoreTabs ?? local.restoreTabs,
            rules: rules,
            profiles: profiles,
            bindings: local.bindings.merging(remote.bindings) { _, remote in remote },
            identityNames: local.identityNames.merging(remote.identityNames) { _, remote in remote }
        )
    }

    /// Whether a snapshot read from iCloud should replace the local state.
    static func shouldApply(remote: SyncSnapshot, deviceID: String, lastApplied: Date?) -> Bool {
        guard remote.version == 1, remote.deviceID != deviceID else { return false }
        guard let lastApplied else { return true }
        return remote.updatedAt > lastApplied
    }
}
