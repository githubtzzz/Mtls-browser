import Foundation

/// Settings an organisation can push via MDM (Managed App Configuration).
enum ManagedConfiguration {
    private static var values: [String: Any] {
        UserDefaults.standard.dictionary(forKey: "com.apple.configuration.managed") ?? [:]
    }

    /// `DisableICloudSync` (Bool): no iCloud sync of settings, rules and profiles.
    static var iCloudSyncDisabled: Bool { values["DisableICloudSync"] as? Bool ?? false }

    /// `DisableKeySync` (Bool): private keys never leave the device.
    static var keySyncDisabled: Bool { values["DisableKeySync"] as? Bool ?? false }
}
