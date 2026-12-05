import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(BrowserSettings.self) private var settings
    @Environment(AppLock.self) private var appLock
    @Environment(BrowserModel.self) private var browser
    @Environment(CertificateStore.self) private var store
    @Environment(AuthenticationHandler.self) private var auth
    @Environment(PurchaseManager.self) private var purchases

    @State private var confirmClearData = false
    @State private var showPaywall = false
    @State private var confirmClearHistory = false
    @State private var info: String?

    var body: some View {
        @Bindable var settings = settings
        @Bindable var appLock = appLock

        NavigationStack {
            Form {
                Section {
                    if purchases.isPurchased {
                        Label("Pro is active", systemImage: "checkmark.seal.fill")
                    } else {
                        if purchases.isTrialActive, let end = purchases.trialEndDate {
                            LabeledContent("Pro trial until", value: end.formatted(date: .abbreviated, time: .shortened))
                        } else if purchases.trialHasEnded {
                            Text("Your Pro trial has ended.").foregroundStyle(.secondary)
                        }
                        Button {
                            showPaywall = true
                        } label: {
                            LabeledContent(purchases.canStartTrial ? LocalizedStringKey("Try Pro Free for 7 Days") : LocalizedStringKey("Upgrade to Pro"),
                                           value: purchases.canStartTrial ? "" : (purchases.product?.displayPrice ?? ""))
                        }
                        LabeledContent("Client certificates", value: "\(store.softwareIdentities.count) / \(ProLimit.clientCertificates.freeAllowance)")
                        LabeledContent("Custom CAs", value: "\(store.trustAnchors.count) / \(ProLimit.trustAnchors.freeAllowance)")
                    }
                    Button("Restore Purchases") {
                        Task { info = await purchases.restore() }
                    }
                } header: {
                    Text("Pro")
                } footer: {
                    Text("One-time purchase. No subscription.")
                }

                ProFeaturesSection(showPaywall: $showPaywall, info: $info)

                Section("Browser") {
                    Picker("Search engine", selection: $settings.searchEngine) {
                        ForEach(SearchEngine.allCases) { engine in
                            Text(verbatim: engine.displayName).tag(engine)
                        }
                    }
                    Toggle("Restore tabs on launch", isOn: $settings.restoreTabs)
                }

                Section {
                    Toggle("Lock with \(appLock.biometryName)", isOn: $appLock.isEnabled)
                } header: {
                    Text("Security")
                } footer: {
                    Text("When enabled, the app asks for \(appLock.biometryName) on launch and when returning from the background. Client certificates are only used while the app is unlocked.")
                }

                Section {
                    NavigationLink {
                        HostBindingsView()
                    } label: {
                        LabeledContent("Remembered certificate choices", value: "\(store.bindings.count)")
                    }
                    Button("Forget certificate choices for this session") {
                        auth.resetAllSessions()
                        info = String(localized: "Session choices were reset. Already open connections may keep their certificate until they are closed; restart the app to be sure.")
                    }
                } header: {
                    Text("Client Certificates")
                }

                Section("Privacy") {
                    Button("Clear History", role: .destructive) { confirmClearHistory = true }
                    Button("Clear Cookies and Website Data", role: .destructive) { confirmClearData = true }
                }

                Section("About") {
                    LabeledContent("Version", value: appVersion)
                }
            }
            .navigationTitle("Settings")
            .sheet(isPresented: $showPaywall) {
                PaywallView(reason: nil) { showPaywall = false }
                    .environment(purchases)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .confirmationDialog("Clear the entire history?", isPresented: $confirmClearHistory, titleVisibility: .visible) {
                Button("Clear History", role: .destructive) { browser.clearHistory() }
            }
            .confirmationDialog("Remove all cookies, caches and website data?", isPresented: $confirmClearData,
                                titleVisibility: .visible) {
                Button("Clear Website Data", role: .destructive) {
                    Task {
                        await browser.clearWebsiteData()
                        info = String(localized: "Website data was removed.")
                    }
                }
            }
            .alert(info ?? "", isPresented: Binding(get: { info != nil }, set: { if !$0 { info = nil } })) {
                Button("OK") { info = nil }
            }
        }
    }

    private var appVersion: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(version) (\(build))"
    }
}

struct HostBindingsView: View {
    @Environment(CertificateStore.self) private var store
    @Environment(AuthenticationHandler.self) private var auth
    @State private var confirmRemoveAll = false

    private var hosts: [String] { store.bindings.keys.sorted() }

    var body: some View {
        List {
            if hosts.isEmpty {
                ContentUnavailableView("No remembered choices", systemImage: "person.badge.key",
                                       description: Text("When you choose a certificate for a site and keep “Remember for this site” enabled, it appears here."))
            }
            ForEach(hosts, id: \.self) { host in
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: host).font(.headline)
                    if let identity = store.boundIdentity(forHost: host) {
                        Text(verbatim: identity.displayName).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            .onDelete { offsets in
                for host in offsets.map({ hosts[$0] }) {
                    store.removeBinding(host: host)
                    auth.resetSession(forHost: host)
                }
            }
        }
        .navigationTitle("Remembered Choices")
        .toolbar {
            if !hosts.isEmpty {
                Button("Remove All", role: .destructive) { confirmRemoveAll = true }
            }
        }
        .confirmationDialog("Forget all remembered certificate choices?", isPresented: $confirmRemoveAll,
                            titleVisibility: .visible) {
            Button("Remove All", role: .destructive) {
                store.removeAllBindings()
                auth.resetAllSessions()
            }
        }
    }
}
