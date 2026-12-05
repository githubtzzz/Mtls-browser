import Foundation
import Observation

/// Pro: syncs settings, site rules, profiles, remembered choices and certificate names
/// through iCloud key-value storage. Last writer wins for the whole snapshot; the first
/// sync on a device merges both sides.
@MainActor
@Observable
final class SyncService {
    private(set) var isEnabled: Bool
    private(set) var lastSyncedAt: Date?
    private(set) var lastError: String?

    /// Pro (bought or trial). Sync pauses without it.
    var isPro = false {
        didSet { if isPro && !oldValue { activate() } }
    }

    var isManagedOff: Bool { ManagedConfiguration.iCloudSyncDisabled }
    var isICloudAvailable: Bool { kvs != nil && FileManager.default.ubiquityIdentityToken != nil }

    @ObservationIgnored private let settings: BrowserSettings
    @ObservationIgnored private let siteConfig: SiteConfigStore
    @ObservationIgnored private let store: CertificateStore
    @ObservationIgnored private let kvs: NSUbiquitousKeyValueStore?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let deviceID: String
    @ObservationIgnored private var isApplying = false
    @ObservationIgnored private var pushTask: Task<Void, Never>?
    @ObservationIgnored private var observerTask: Task<Void, Never>?
    /// Called with profile IDs removed by a remote change, so their website data can go too.
    @ObservationIgnored var onProfilesRemoved: (([UUID]) -> Void)?

    static let snapshotKey = "snapshot-v1"
    private static let enabledKey = "iCloudSyncEnabled"
    private static let deviceKey = "syncDeviceID"
    private static let appliedKey = "syncLastApplied"
    private static let syncedAtKey = "syncLastSyncedAt"

    /// - Parameter kvs: nil disables iCloud (UI tests).
    init(settings: BrowserSettings, siteConfig: SiteConfigStore, store: CertificateStore,
         kvs: NSUbiquitousKeyValueStore? = .default, defaults: UserDefaults = .standard) {
        self.settings = settings
        self.siteConfig = siteConfig
        self.store = store
        self.kvs = kvs
        self.defaults = defaults
        if let id = defaults.string(forKey: Self.deviceKey) {
            deviceID = id
        } else {
            deviceID = UUID().uuidString
            defaults.set(deviceID, forKey: Self.deviceKey)
        }
        isEnabled = defaults.bool(forKey: Self.enabledKey)
        lastSyncedAt = defaults.object(forKey: Self.syncedAtKey) as? Date
    }

    private var isRunning: Bool { isEnabled && isPro && !isManagedOff && kvs != nil }

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        defaults.set(enabled, forKey: Self.enabledKey)
        if enabled {
            defaults.removeObject(forKey: Self.appliedKey)
            activate(firstSync: true)
        } else {
            observerTask?.cancel()
            observerTask = nil
        }
    }

    /// Starts observing iCloud and syncs once.
    func activate(firstSync: Bool = false) {
        guard isRunning, let kvs else { return }
        if observerTask == nil {
            observerTask = Task { [weak self] in
                let changes = NotificationCenter.default.notifications(
                    named: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: kvs)
                for await _ in changes {
                    self?.pull()
                }
            }
        }
        kvs.synchronize()
        let remote = readRemote()
        if firstSync || defaults.object(forKey: Self.appliedKey) == nil, let remote {
            let merged = SyncSnapshot.merged(local: makeSnapshot(), remote: remote)
            apply(merged)
            push(merged)
        } else if remote != nil {
            pull()
        } else {
            push(makeSnapshot())
        }
    }

    /// Call after any local change to synced data.
    func localDidChange() {
        guard isRunning, !isApplying else { return }
        pushTask?.cancel()
        pushTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, let self else { return }
            self.push(self.makeSnapshot())
        }
    }

    func syncNow() {
        guard isRunning else { return }
        kvs?.synchronize()
        pull()
        push(makeSnapshot())
    }

    // MARK: - Internals

    func makeSnapshot(now: Date = Date()) -> SyncSnapshot {
        SyncSnapshot(updatedAt: now,
                     deviceID: deviceID,
                     searchEngine: settings.searchEngine.rawValue,
                     restoreTabs: settings.restoreTabs,
                     rules: siteConfig.syncRules,
                     profiles: siteConfig.syncProfiles,
                     bindings: store.bindings,
                     identityNames: Dictionary(store.identities.map { ($0.id, $0.displayName) },
                                               uniquingKeysWith: { first, _ in first }))
    }

    private func readRemote() -> SyncSnapshot? {
        guard let data = kvs?.data(forKey: Self.snapshotKey) else { return nil }
        do {
            return try JSONDecoder().decode(SyncSnapshot.self, from: data)
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    private func pull() {
        guard isRunning, let remote = readRemote() else { return }
        let lastApplied = defaults.object(forKey: Self.appliedKey) as? Date
        guard SyncSnapshot.shouldApply(remote: remote, deviceID: deviceID, lastApplied: lastApplied) else { return }
        apply(remote)
        defaults.set(remote.updatedAt, forKey: Self.appliedKey)
        markSynced()
    }

    private func push(_ snapshot: SyncSnapshot) {
        guard isRunning, let kvs else { return }
        do {
            var snapshot = snapshot
            snapshot.deviceID = deviceID
            snapshot.updatedAt = Date()
            kvs.set(try JSONEncoder().encode(snapshot), forKey: Self.snapshotKey)
            kvs.synchronize()
            defaults.set(snapshot.updatedAt, forKey: Self.appliedKey)
            lastError = nil
            markSynced()
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func apply(_ snapshot: SyncSnapshot) {
        isApplying = true
        defer { isApplying = false }
        if let raw = snapshot.searchEngine, let engine = SearchEngine(rawValue: raw), engine != settings.searchEngine {
            settings.searchEngine = engine
        }
        if let restore = snapshot.restoreTabs, restore != settings.restoreTabs {
            settings.restoreTabs = restore
        }
        let removed = siteConfig.applySynced(rules: snapshot.rules, profiles: snapshot.profiles)
        if !removed.isEmpty { onProfilesRemoved?(removed) }
        store.applySynced(bindings: snapshot.bindings, names: snapshot.identityNames)
    }

    private func markSynced() {
        lastSyncedAt = Date()
        defaults.set(lastSyncedAt, forKey: Self.syncedAtKey)
    }
}
