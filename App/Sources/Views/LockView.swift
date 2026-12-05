import SwiftUI

/// Lock screen (when locked) or privacy cover (app switcher).
struct LockView: View {
    @Environment(AppLock.self) private var appLock

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.regularMaterial)
                .ignoresSafeArea()
            VStack(spacing: 20) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 64))
                    .foregroundStyle(.tint)
                Text(verbatim: "Mutls")
                    .font(.title2.bold())
                if appLock.isLocked {
                    Text("Locked to protect your client certificates.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                    Button {
                        Task { await appLock.authenticate() }
                    } label: {
                        Label("Unlock with \(appLock.biometryName)", systemImage: "faceid")
                            .frame(maxWidth: 280)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(appLock.isAuthenticating)
                    if let error = appLock.lastError {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                }
            }
            .padding(32)
        }
    }
}
