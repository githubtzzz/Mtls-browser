import SwiftUI

struct PaywallView: View {
    /// Why the paywall is shown; nil when opened from Settings.
    let reason: ProLimit?
    let onClose: () -> Void

    @Environment(PurchaseManager.self) private var purchases
    @State private var alert: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    header
                    if purchases.isPurchased {
                        Label("Pro is active. Thank you!", systemImage: "checkmark.seal.fill")
                            .font(.headline)
                            .foregroundStyle(.green)
                    } else {
                        trialStatus
                        features
                        if purchases.canStartTrial {
                            trialButton
                        }
                        buyButton
                        Button("Restore Purchases") {
                            Task { alert = await purchases.restore() }
                        }
                        .disabled(purchases.isPurchasing)
                        footer
                    }
                }
                .padding(24)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(purchases.isPro ? LocalizedStringKey("Done") : LocalizedStringKey("Not Now")) { onClose() }
                }
            }
            .task { await purchases.loadProducts() }
            .alert(alert ?? "", isPresented: Binding(get: { alert != nil }, set: { if !$0 { alert = nil } })) {
                Button("OK") { alert = nil }
            }
        }
    }

    private var header: some View {
        VStack(spacing: 10) {
            Image(systemName: "key.horizontal.fill")
                .font(.system(size: 44))
                .foregroundStyle(.tint)
            Text("Unlock Pro")
                .font(.largeTitle.bold())
            switch reason {
            case .clientCertificates:
                Text("The free version holds one client certificate. Pro removes the limit.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            case .trustAnchors:
                Text("The free version holds one custom CA. Pro removes the limit.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            case nil:
                Text("For everyone who works with more than one certificate.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var features: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Unlimited client certificates", systemImage: "person.badge.key")
            Label("Unlimited custom CAs", systemImage: "checkmark.seal")
            Label("Site rules with wildcards like *.example.com", systemImage: "list.bullet.rectangle")
            Label("Profiles with separate cookies and certificates", systemImage: "person.2")
            Label("iCloud sync, optionally including keys", systemImage: "icloud")
            Label("Reminders before certificates expire", systemImage: "bell")
            Label("YubiKey and other PIV smart cards", systemImage: "key.horizontal")
            Label("Future Pro features included at no extra cost", systemImage: "sparkles")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder
    private var trialStatus: some View {
        if purchases.isTrialActive {
            Label(trialDaysText, systemImage: "hourglass")
                .font(.headline)
        } else if purchases.trialHasEnded {
            Text("Your trial has ended. Without Pro, one client certificate and one custom CA are used; the others stay stored and are unlocked again with Pro.")
                .font(.callout)
                .multilineTextAlignment(.center)
        }
    }

    private var trialDaysText: String {
        let days = purchases.trialDaysLeft
        return days == 1
            ? String(localized: "Pro trial: 1 day left")
            : String(localized: "Pro trial: \(days) days left")
    }

    private var trialButton: some View {
        VStack(spacing: 8) {
            Button {
                Task { await run { await purchases.startTrial() } }
            } label: {
                Text("Try Pro Free for 7 Days")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .disabled(purchases.isPurchasing)
            Text(trialDisclosure)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    private var trialDisclosure: String {
        let price = purchases.product?.displayPrice ?? "–"
        return String(localized: "Free for 7 days, no automatic charge. After the trial, Pro features end unless you buy Pro once for \(price). Additional certificates and CAs are kept but locked.")
    }

    @ViewBuilder
    private var buyButton: some View {
        if let product = purchases.product {
            if purchases.canStartTrial {
                Button("Buy for \(product.displayPrice)") {
                    Task { await run { await purchases.purchase() } }
                }
                .disabled(purchases.isPurchasing)
            } else {
                Button {
                    Task { await run { await purchases.purchase() } }
                } label: {
                    Group {
                        if purchases.isPurchasing {
                            ProgressView()
                        } else {
                            Text("Buy for \(product.displayPrice)")
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .disabled(purchases.isPurchasing)
            }
        } else if purchases.productUnavailable {
            VStack(spacing: 8) {
                Text("The App Store is not reachable right now. Please try again later.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                Button("Try Again") {
                    Task { await purchases.loadProducts() }
                }
            }
        } else {
            ProgressView()
        }
    }

    private var footer: some View {
        VStack(spacing: 4) {
            Text("One-time purchase. No subscription.")
            if purchases.product?.isFamilyShareable == true {
                Text("Can be shared via Family Sharing.")
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
    }

    private func run(_ action: () async -> PurchaseManager.PurchaseOutcome) async {
        switch await action() {
        case .purchased, .cancelled:
            break
        case .pending:
            alert = String(localized: "The purchase is waiting for approval. Pro unlocks automatically once it is approved.")
        case .failed(let message):
            alert = message
        }
    }
}
