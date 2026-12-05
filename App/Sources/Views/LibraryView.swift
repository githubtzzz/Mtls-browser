import SwiftData
import SwiftUI

/// Bookmarks and history.
struct LibraryView: View {
    enum Mode: Hashable { case bookmarks, history }

    @Environment(\.dismiss) private var dismiss
    @State private var mode: Mode = .bookmarks

    var body: some View {
        NavigationStack {
            Group {
                switch mode {
                case .bookmarks: BookmarksList()
                case .history: HistoryList()
                }
            }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("Library", selection: $mode) {
                        Text("Bookmarks").tag(Mode.bookmarks)
                        Text("History").tag(Mode.history)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 240)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct BookmarksList: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(BrowserModel.self) private var browser
    @Query(sort: \Bookmark.createdAt, order: .reverse) private var bookmarks: [Bookmark]

    var body: some View {
        List {
            if bookmarks.isEmpty {
                ContentUnavailableView("No Bookmarks", systemImage: "bookmark",
                                       description: Text("Add bookmarks via the … menu."))
            }
            ForEach(bookmarks) { bookmark in
                PageRow(title: bookmark.title, urlString: bookmark.urlString) {
                    if let url = bookmark.url { browser.open(url) }
                    dismiss()
                }
            }
            .onDelete { offsets in
                offsets.map { bookmarks[$0] }.forEach { context.delete($0) }
                try? context.save()
            }
        }
    }
}

private struct HistoryList: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(BrowserModel.self) private var browser
    @Query(sort: \HistoryEntry.visitedAt, order: .reverse) private var entries: [HistoryEntry]
    @State private var search = ""
    @State private var confirmClear = false

    private var filtered: [HistoryEntry] {
        guard !search.isEmpty else { return entries }
        return entries.filter {
            $0.title.localizedCaseInsensitiveContains(search) || $0.urlString.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        List {
            if entries.isEmpty {
                ContentUnavailableView("No History", systemImage: "clock")
            }
            ForEach(filtered) { entry in
                PageRow(title: entry.title, urlString: entry.urlString,
                        detail: entry.visitedAt.formatted(date: .abbreviated, time: .shortened)) {
                    if let url = entry.url { browser.open(url) }
                    dismiss()
                }
            }
            .onDelete { offsets in
                offsets.map { filtered[$0] }.forEach { context.delete($0) }
                try? context.save()
            }
            if !entries.isEmpty {
                Section {
                    Button("Clear History", role: .destructive) { confirmClear = true }
                }
            }
        }
        .searchable(text: $search)
        .confirmationDialog("Clear the entire history?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear History", role: .destructive) { browser.clearHistory() }
        }
    }
}

private struct PageRow: View {
    let title: String
    let urlString: String
    var detail: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title.isEmpty ? urlString : title)
                    .lineLimit(1)
                    .foregroundStyle(.primary)
                Text(verbatim: urlString)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let detail {
                    Text(verbatim: detail)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }
}
