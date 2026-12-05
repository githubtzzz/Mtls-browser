import SwiftUI

struct TabsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(BrowserModel.self) private var browser
    @State private var confirmCloseAll = false

    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 16)]

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(browser.tabs) { tab in
                        TabCard(tab: tab, isSelected: tab.id == browser.selectedTab?.id) {
                            browser.select(tab)
                            dismiss()
                        } close: {
                            browser.close(tab)
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("Tabs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close All", role: .destructive) { confirmCloseAll = true }
                }
                ToolbarItem(placement: .principal) {
                    Button {
                        browser.newTab()
                        dismiss()
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel(Text("New Tab"))
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .confirmationDialog("Close all tabs?", isPresented: $confirmCloseAll, titleVisibility: .visible) {
                Button("Close All Tabs", role: .destructive) {
                    browser.closeAllTabs()
                    dismiss()
                }
            }
        }
    }
}

private struct TabCard: View {
    let tab: BrowserTab
    let isSelected: Bool
    let select: () -> Void
    let close: () -> Void

    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top) {
                    Text(tab.displayTitle)
                        .font(.subheadline.bold())
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 4)
                    Button(action: close) {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Close Tab"))
                }
                Spacer(minLength: 0)
                ProfileBadge(profileID: tab.profileID)
                Text(verbatim: tab.url?.host ?? "")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(12)
            .frame(height: 110)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .stroke(isSelected ? Color.accentColor : .clear, lineWidth: 2)
            }
        }
        .buttonStyle(.plain)
    }
}
