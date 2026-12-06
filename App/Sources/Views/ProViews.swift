import SwiftUI

/// Pro section in Settings: rules, profiles, iCloud sync, expiry reminders.
struct ProFeaturesSection: View {
    @Environment(PurchaseManager.self) private var purchases
    @Environment(SiteConfigStore.self) private var siteConfig
    @Environment(SyncService.self) private var sync
    @Environment(ExpiryNotifier.self) private var expiry
    @Binding var showPaywall: Bool
    @Binding var info: String?

    var body: some View {
        Section {
            proRow {
                SiteRulesView()
            } label: {
                LabeledContent("Site Rules", value: "\(siteConfig.rules.count)")
            }
            proRow {
                ProfilesView()
            } label: {
                LabeledContent("Profiles", value: "\(siteConfig.profiles.count)")
            }
            proRow {
                SyncSettingsView()
            } label: {
                LabeledContent("iCloud Sync", value: sync.isEnabled ? String(localized: "On") : String(localized: "Off"))
            }
            if purchases.isPro {
                Toggle("Remind Before Certificates Expire", isOn: Binding(
                    get: { expiry.isEnabled },
                    set: { newValue in
                        Task {
                            let allowed = await expiry.setEnabled(newValue)
                            if !allowed {
                                info = String(localized: "Notifications are turned off for this app. You can allow them in the Settings app.")
                            }
                        }
                    }))
            } else {
                Button { showPaywall = true } label: {
                    proLabel(Text("Remind Before Certificates Expire"))
                }
            }
        } header: {
            Text("Pro Features")
        } footer: {
            Text("Site rules pick a certificate for matching sites, also with wildcards like *.example.com. Profiles keep cookies and logins separate.")
        }
    }

    @ViewBuilder
    private func proRow<Destination: View, RowLabel: View>(@ViewBuilder destination: () -> Destination,
                                                             @ViewBuilder label: () -> RowLabel) -> some View {
        if purchases.isPro {
            NavigationLink(destination: destination, label: label)
        } else {
            Button { showPaywall = true } label: { proLabel(label()) }
        }
    }

    private func proLabel<Content: View>(_ content: Content) -> some View {
        HStack {
            content.foregroundStyle(.primary)
            ProBadge()
        }
    }
}

struct ProBadge: View {
    var body: some View {
        Text("Pro")
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.accentColor.opacity(0.15), in: Capsule())
            .foregroundStyle(Color.accentColor)
    }
}

// MARK: - Site rules

struct SiteRulesView: View {
    @Environment(SiteConfigStore.self) private var siteConfig
    @Environment(CertificateStore.self) private var store
    @State private var editing: SiteRuleEditor.Target?

    var body: some View {
        List {
            if siteConfig.rules.isEmpty {
                ContentUnavailableView("No Site Rules", systemImage: "list.bullet.rectangle",
                                       description: Text("Add a rule to always use a certain certificate for a site or a whole domain, e.g. *.example.com."))
            }
            ForEach(siteConfig.rules) { rule in
                Button { editing = .rule(rule) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: rule.pattern.normalized)
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Text(certificateName(rule.identityFingerprint))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .onDelete { offsets in
                offsets.map { siteConfig.rules[$0].id }.forEach(siteConfig.deleteRule(id:))
            }
        }
        .navigationTitle("Site Rules")
        .toolbar {
            Button { editing = .new } label: { Label("Add Rule", systemImage: "plus") }
        }
        .sheet(item: $editing) { target in
            SiteRuleEditor(target: target)
        }
    }

    private func certificateName(_ fingerprint: String?) -> String {
        guard let fingerprint else { return String(localized: "No certificate") }
        guard let identity = store.identity(withFingerprint: fingerprint) else {
            return String(localized: "Certificate not found")
        }
        return identity.displayName
    }
}

struct SiteRuleEditor: View {
    enum Target: Identifiable {
        case new
        case rule(SiteRuleItem)

        var id: String {
            switch self {
            case .new: return "new"
            case .rule(let rule): return rule.id.uuidString
            }
        }
    }

    /// Picker value: a fingerprint, or "" for "no certificate".
    private static let noCertificate = ""

    let target: Target
    @Environment(\.dismiss) private var dismiss
    @Environment(SiteConfigStore.self) private var siteConfig
    @Environment(CertificateStore.self) private var store
    @State private var patternText = ""
    @State private var selection = SiteRuleEditor.noCertificate

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("intranet.example.com or *.example.com", text: $patternText)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Site")
                } footer: {
                    switch parsed {
                    case .success(let pattern):
                        Text(explanation(for: pattern))
                    case .failure(let error):
                        if !patternText.isEmpty {
                            Text(message(for: error)).foregroundStyle(.red)
                        }
                    }
                }
                Section("Certificate") {
                    Picker("Certificate", selection: $selection) {
                        Text("No certificate").tag(Self.noCertificate)
                        ForEach(store.identities) { identity in
                            Text(verbatim: identity.displayName).tag(identity.id)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
            }
            .navigationTitle(isNew ? "New Rule" : "Edit Rule")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(!isValid)
                }
            }
            .onAppear(perform: load)
        }
    }

    private var isNew: Bool {
        if case .new = target { return true }
        return false
    }

    private var parsed: Result<SiteRulePattern, SiteRulePattern.ParseError> {
        SiteRulePattern.parse(patternText)
    }

    private var isValid: Bool {
        if case .success = parsed { return true }
        return false
    }

    private func load() {
        guard case .rule(let rule) = target else {
            selection = store.identities.first?.id ?? Self.noCertificate
            return
        }
        patternText = rule.pattern.normalized
        selection = rule.identityFingerprint ?? Self.noCertificate
    }

    private func save() {
        guard case .success(let pattern) = parsed else { return }
        var ruleID: UUID?
        if case .rule(let rule) = target { ruleID = rule.id }
        siteConfig.saveRule(id: ruleID, pattern: pattern,
                            identityFingerprint: selection == Self.noCertificate ? nil : selection)
        dismiss()
    }

    private func explanation(for pattern: SiteRulePattern) -> String {
        let port = pattern.port.map { String(localized: "on port \($0)") } ?? String(localized: "on any port")
        if pattern.isWildcard {
            return String(localized: "Applies to all subdomains of \(pattern.host) (not \(pattern.host) itself), \(port).")
        }
        return String(localized: "Applies to \(pattern.host), \(port).")
    }

    private func message(for error: SiteRulePattern.ParseError) -> String {
        switch error {
        case .empty: return String(localized: "Enter a host name.")
        case .invalidCharacters: return String(localized: "Only letters, digits, dots and hyphens are allowed.")
        case .wildcardPosition: return String(localized: "A wildcard is only allowed at the start, as in *.example.com.")
        case .invalidPort: return String(localized: "The port must be a number between 1 and 65535.")
        }
    }
}

// MARK: - Profiles

struct ProfilesView: View {
    @Environment(SiteConfigStore.self) private var siteConfig
    @Environment(CertificateStore.self) private var store
    @State private var editing: ProfileEditor.Target?

    var body: some View {
        List {
            if siteConfig.profiles.isEmpty {
                ContentUnavailableView("No Profiles", systemImage: "person.2",
                                       description: Text("Each profile has its own cookies, logins and website data. Use one per customer, role or account, each with its own certificate."))
            }
            ForEach(siteConfig.profiles) { profile in
                Button { editing = .profile(profile) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Label(profile.name, systemImage: "person.crop.square")
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Text(certificateName(profile.identityFingerprint))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Profiles")
        .toolbar {
            Button { editing = .new } label: { Label("Add Profile", systemImage: "plus") }
        }
        .sheet(item: $editing) { target in
            ProfileEditor(target: target)
        }
    }

    private func certificateName(_ fingerprint: String?) -> String {
        guard let fingerprint else { return String(localized: "Certificate: site rules or ask") }
        return store.identity(withFingerprint: fingerprint)?.displayName ?? String(localized: "Certificate not found")
    }
}

struct ProfileEditor: View {
    enum Target: Identifiable {
        case new
        case profile(ProfileItem)

        var id: String {
            switch self {
            case .new: return "new"
            case .profile(let profile): return profile.id.uuidString
            }
        }
    }

    private static let noFixedCertificate = ""

    let target: Target
    @Environment(\.dismiss) private var dismiss
    @Environment(SiteConfigStore.self) private var siteConfig
    @Environment(CertificateStore.self) private var store
    @Environment(BrowserModel.self) private var browser
    @State private var name = ""
    @State private var selection = ProfileEditor.noFixedCertificate
    @State private var confirmDelete = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("e.g. Customer A", text: $name)
                }
                Section {
                    Picker("Certificate", selection: $selection) {
                        Text("Use site rules or ask").tag(Self.noFixedCertificate)
                        ForEach(store.identities) { identity in
                            Text(verbatim: identity.displayName).tag(identity.id)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text("Certificate")
                } footer: {
                    Text("A fixed certificate is used for every site opened in this profile.")
                }
                if case .profile(let profile) = target {
                    Section {
                        Button("Open New Tab in This Profile") {
                            browser.newTab(profileID: profile.id)
                            dismiss()
                        }
                        Button("Delete Profile", role: .destructive) { confirmDelete = true }
                    } footer: {
                        Text("Deleting a profile closes its tabs and removes its cookies and website data.")
                    }
                }
            }
            .navigationTitle(isNew ? "New Profile" : "Edit Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                }
            }
            .confirmationDialog("Delete this profile with its cookies and website data?",
                                isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete Profile", role: .destructive) {
                    if case .profile(let profile) = target {
                        Task { await browser.deleteProfile(profile.id) }
                    }
                    dismiss()
                }
            }
            .onAppear(perform: load)
        }
    }

    private var isNew: Bool {
        if case .new = target { return true }
        return false
    }

    private func load() {
        guard case .profile(let profile) = target else { return }
        name = profile.name
        selection = profile.identityFingerprint ?? Self.noFixedCertificate
    }

    private func save() {
        let fingerprint = selection == Self.noFixedCertificate ? nil : selection
        switch target {
        case .new:
            siteConfig.addProfile(name: name, identityFingerprint: fingerprint)
        case .profile(let profile):
            siteConfig.updateProfile(id: profile.id, name: name, identityFingerprint: fingerprint)
        }
        dismiss()
    }
}

/// Small capsule with the profile name (address bar, tab overview).
struct ProfileBadge: View {
    @Environment(SiteConfigStore.self) private var siteConfig
    let profileID: UUID?

    var body: some View {
        if let profileID, let profile = siteConfig.profile(withID: profileID) {
            Text(verbatim: profile.name)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.accentColor.opacity(0.15), in: Capsule())
                .foregroundStyle(Color.accentColor)
                .accessibilityLabel(Text("Profile \(profile.name)"))
        }
    }
}

// MARK: - iCloud sync

struct SyncSettingsView: View {
    @Environment(SyncService.self) private var sync

    var body: some View {
        Form {
            Section {
                Toggle("Sync with iCloud", isOn: Binding(get: { sync.isEnabled }, set: { sync.setEnabled($0) }))
                    .disabled(sync.isManagedOff || (!sync.isICloudAvailable && !sync.isEnabled))
                if let date = sync.lastSyncedAt, sync.isEnabled {
                    LabeledContent("Last synced", value: date.formatted(date: .abbreviated, time: .shortened))
                }
                if let error = sync.lastError {
                    Text(error).foregroundStyle(.red)
                }
            } footer: {
                if sync.isManagedOff {
                    Text("Your organisation has turned off iCloud sync.")
                } else if !sync.isICloudAvailable {
                    Text("Sign in to iCloud in the Settings app to use sync.")
                } else {
                    Text("Syncs settings, site rules, profiles, remembered certificate choices and certificate names between your devices. Cookies and website data stay on each device.")
                }
            }
            Section {
                Label("Private keys are not part of this sync.", systemImage: "key")
            } footer: {
                Text("To use a certificate on another device, import the .p12 file there, or turn on “Sync via iCloud Keychain” in the certificate's details.")
            }
        }
        .navigationTitle("iCloud Sync")
    }
}

/// Per-certificate opt-in to the iCloud Keychain (in the certificate details).
struct KeySyncSection: View {
    @Environment(CertificateStore.self) private var store
    @Environment(PurchaseManager.self) private var purchases
    let identity: ClientIdentity
    @State private var confirmEnable = false

    var body: some View {
        if !ManagedConfiguration.keySyncDisabled && (purchases.isPro || identity.isSynchronized) {
            Section {
                Toggle(isOn: Binding(
                    get: { identity.isSynchronized },
                    set: { newValue in
                        if newValue {
                            confirmEnable = true
                        } else {
                            store.setSynchronized(identity, false)
                        }
                    })) {
                    HStack {
                        Text("Sync via iCloud Keychain")
                        if !purchases.isPro { ProBadge() }
                    }
                }
                .disabled(!purchases.isPro && !identity.isSynchronized)
            } footer: {
                Text("Off: the private key never leaves this device. On: it is stored end-to-end encrypted in your iCloud Keychain and is available on your other devices with this app. Check whether your organisation allows this.")
            }
            .confirmationDialog("Store the private key in your iCloud Keychain?", isPresented: $confirmEnable,
                                titleVisibility: .visible) {
                Button("Sync via iCloud Keychain") { store.setSynchronized(identity, true) }
            } message: {
                Text("The key is end-to-end encrypted by Apple. Anyone who can unlock your Apple Account on a device with this app can use the certificate.")
            }
        }
    }
}

// MARK: - Hardware keys

/// YubiKey / PIV smart card identities, provided by a CryptoTokenKit smart card extension.
struct HardwareKeysSection: View {
    @Environment(CertificateStore.self) private var store
    @Environment(PurchaseManager.self) private var purchases
    @Environment(ImportCoordinator.self) private var importer

    var body: some View {
        Section {
            if store.hardwareIdentities.isEmpty {
                Text("No hardware keys found.")
                    .foregroundStyle(.secondary)
            }
            ForEach(store.hardwareIdentities) { identity in
                NavigationLink {
                    IdentityDetailView(identityID: identity.id)
                } label: {
                    IdentityRow(identity: identity, locked: !store.isUsable(identity))
                }
            }
            Button("Look for Hardware Keys") { store.reload() }
            if !purchases.isPro && !store.hardwareIdentities.isEmpty {
                Button("Unlock Pro") { importer.paywall = .clientCertificates }
            }
        } header: {
            HStack {
                Text("Hardware Keys (YubiKey)")
                if !purchases.isPro { ProBadge() }
            }
        } footer: {
            if Platform.isMac {
                Text("Connect a YubiKey or another PIV smart card. macOS supports PIV smart cards out of the box; their certificates then appear here. The private key never leaves the hardware key.")
            } else {
                Text("Use a YubiKey or another PIV smart card: install an app with a smart card extension, e.g. Yubico Authenticator, and make the key's certificates available to other apps there. They then appear here. The private key never leaves the hardware key.")
            }
        }
    }
}
