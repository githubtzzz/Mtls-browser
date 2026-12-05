import Foundation
import Observation
import WebKit

@MainActor
@Observable
final class DownloadItem: Identifiable {
    enum State: Equatable {
        case running
        case finished
        case failed(String)
    }

    let id = UUID()
    var filename: String
    var progress: Double = 0
    var state: State
    var fileURL: URL?

    @ObservationIgnored var download: WKDownload?
    @ObservationIgnored var observation: NSKeyValueObservation?

    init(filename: String, state: State, fileURL: URL? = nil, download: WKDownload? = nil) {
        self.filename = filename
        self.state = state
        self.fileURL = fileURL
        self.download = download
    }

    var isImportable: Bool {
        guard state == .finished, let fileURL else { return false }
        return ImportFileKind(url: fileURL) != nil
    }
}

/// Handles WKDownloads (incl. their TLS challenges) and lists files in Documents/Downloads,
/// which is visible in the Files app.
@MainActor
@Observable
final class DownloadManager: NSObject {
    private(set) var items: [DownloadItem] = []
    /// Called when a .p12/.pfx/.cer download finished, to offer importing it.
    @ObservationIgnored var onImportableDownload: (@MainActor (URL) -> Void)?
    @ObservationIgnored private let authHandler: AuthenticationHandler
    /// Finds the profile of the tab a download came from.
    @ObservationIgnored var profileForDownload: ((WKDownload) -> UUID?)?

    static var directory: URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documents.appendingPathComponent("Downloads", isDirectory: true)
    }

    init(authHandler: AuthenticationHandler) {
        self.authHandler = authHandler
        super.init()
        loadExistingFiles()
    }

    var activeCount: Int { items.filter { $0.state == .running }.count }

    func track(_ download: WKDownload) {
        download.delegate = self
        let item = DownloadItem(filename: download.originalRequest?.url?.lastPathComponent ?? "download",
                                state: .running, download: download)
        item.observation = download.progress.observe(\.fractionCompleted) { [weak item] progress, _ in
            let value = progress.fractionCompleted
            Task { @MainActor in item?.progress = value }
        }
        items.insert(item, at: 0)
    }

    func cancel(_ item: DownloadItem) {
        item.download?.cancel { _ in }
        item.state = .failed(String(localized: "Cancelled"))
    }

    func remove(_ item: DownloadItem) {
        if item.state == .running { cancel(item) }
        if let fileURL = item.fileURL {
            try? FileManager.default.removeItem(at: fileURL)
        }
        items.removeAll { $0.id == item.id }
    }

    private func item(for download: WKDownload) -> DownloadItem? {
        items.first { $0.download === download }
    }

    private func loadExistingFiles() {
        let directory = Self.directory
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]
        )) ?? []
        let sorted = files.sorted {
            let lhs = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let rhs = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return lhs > rhs
        }
        items = sorted.map { DownloadItem(filename: $0.lastPathComponent, state: .finished, fileURL: $0) }
        items.forEach { $0.progress = 1 }
    }

    nonisolated static func uniqueDestination(for suggestedFilename: String, in directory: URL) -> URL {
        let fileManager = FileManager.default
        let sanitized = suggestedFilename
            .replacingOccurrences(of: "/", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let name = sanitized.isEmpty ? "download" : sanitized
        var candidate = directory.appendingPathComponent(name)
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var counter = 1
        while fileManager.fileExists(atPath: candidate.path) {
            let numbered = ext.isEmpty ? "\(base) (\(counter))" : "\(base) (\(counter)).\(ext)"
            candidate = directory.appendingPathComponent(numbered)
            counter += 1
        }
        return candidate
    }
}

extension DownloadManager: WKDownloadDelegate {
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        let directory = Self.directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = Self.uniqueDestination(for: suggestedFilename, in: directory)
        if let item = item(for: download) {
            item.filename = destination.lastPathComponent
            item.fileURL = destination
        }
        completionHandler(destination)
    }

    func download(_ download: WKDownload, didReceive challenge: URLAuthenticationChallenge,
                  completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        Task { @MainActor in
            let (disposition, credential) = await authHandler.handle(challenge, profileID: profileForDownload?(download))
            completionHandler(disposition, credential)
        }
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let item = item(for: download) else { return }
        item.state = .finished
        item.progress = 1
        item.download = nil
        item.observation = nil
        if item.isImportable, let url = item.fileURL {
            onImportableDownload?(url)
        }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        guard let item = item(for: download) else { return }
        item.state = .failed(error.localizedDescription)
        item.download = nil
        item.observation = nil
    }
}
