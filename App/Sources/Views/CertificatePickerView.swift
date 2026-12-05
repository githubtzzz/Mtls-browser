import SwiftUI

/// Shown when a server asks for a client certificate and no choice is remembered yet.
struct CertificatePickerView: View {
    let request: CertificateRequest
    let onDecision: (CertificateDecision) -> Void

    @State private var selection: String?
    @State private var remember = true
    @State private var showOthers = false

    init(request: CertificateRequest, onDecision: @escaping (CertificateDecision) -> Void) {
        self.request = request
        self.onDecision = onDecision
        _selection = State(initialValue: request.matching.first?.id)
        _showOthers = State(initialValue: request.matching.isEmpty)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("**\(request.hostKey)** requests a client certificate.")
                }
                if !request.matching.isEmpty {
                    Section("Suitable certificates") {
                        ForEach(request.matching) { row(for: $0) }
                    }
                }
                if !request.others.isEmpty {
                    Section {
                        DisclosureGroup(isExpanded: $showOthers) {
                            ForEach(request.others) { row(for: $0) }
                        } label: {
                            Text("Other certificates (\(request.others.count))")
                        }
                    } footer: {
                        Text("These were not issued by a CA the server asked for and will probably be rejected.")
                    }
                }
                Section {
                    Toggle("Remember for this site", isOn: $remember)
                }
            }
            .navigationTitle("Client Certificate")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { onDecision(.cancel) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Use") {
                        if let selection { onDecision(.use(fingerprint: selection, remember: remember)) }
                    }
                    .disabled(selection == nil)
                }
                ToolbarItem(placement: .bottomBar) {
                    Button("Continue without certificate") { onDecision(.noCertificate) }
                }
            }
        }
    }

    private func row(for identity: ClientIdentity) -> some View {
        Button {
            selection = identity.id
        } label: {
            HStack {
                IdentityRow(identity: identity)
                Spacer()
                if selection == identity.id {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
