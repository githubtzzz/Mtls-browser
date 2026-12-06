import SwiftUI

struct DownloadsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(DownloadManager.self) private var downloads
    @Environment(ImportCoordinator.self) private var importer

    var body: some View {
        NavigationStack {
            List {
                if downloads.items.isEmpty {
                    ContentUnavailableView("No Downloads", systemImage: "arrow.down.circle")
                }
                ForEach(downloads.items) { item in
                    DownloadRow(item: item)
                        .swipeActions {
                            Button(role: .destructive) {
                                downloads.remove(item)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                }
                Section {
                } footer: {
                    if Platform.isMac {
                        Text("To keep a download, use “Save a Copy” and choose a folder in the Finder.")
                    } else {
                        Text("Downloaded files are also available in the Files app under “On My iPhone/iPad” → “Mutls” → “Downloads”.")
                    }
                }
            }
            .navigationTitle("Downloads")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

private struct DownloadRow: View {
    @Environment(DownloadManager.self) private var downloads
    @Environment(ImportCoordinator.self) private var importer
    let item: DownloadItem

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: item.filename).lineLimit(1).truncationMode(.middle)
                switch item.state {
                case .running:
                    ProgressView(value: item.progress)
                case .finished:
                    if let size = fileSize {
                        Text(verbatim: size).font(.caption).foregroundStyle(.secondary)
                    }
                case .failed(let message):
                    Text(verbatim: message).font(.caption).foregroundStyle(.red)
                }
            }
            Spacer()
            if item.state == .running {
                Button { downloads.cancel(item) } label: { Image(systemName: "stop.circle") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(Text("Cancel"))
            } else if let url = item.fileURL, item.state == .finished {
                if item.isImportable {
                    Button("Import") { importer.handle(url: url) }
                        .buttonStyle(.bordered)
                }
                Button { FileExporter.saveCopy(of: url) } label: { Image(systemName: "square.and.arrow.down") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(Text("Save a Copy"))
                ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }
                    .buttonStyle(.borderless)
            }
        }
    }

    private var icon: String {
        if item.isImportable { return "person.badge.key" }
        switch item.state {
        case .running: return "arrow.down.circle"
        case .finished: return "doc"
        case .failed: return "exclamationmark.circle"
        }
    }

    private var fileSize: String? {
        guard let url = item.fileURL,
              let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else { return nil }
        return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }
}
