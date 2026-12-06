import Foundation
import UIKit

enum Platform {
    /// Running on a Mac: as "Designed for iPad" app on Apple silicon, or via Mac Catalyst.
    static var isMac: Bool {
        ProcessInfo.processInfo.isiOSAppOnMac || ProcessInfo.processInfo.isMacCatalystApp
    }
}

@MainActor
enum FileExporter {
    /// Lets the user save a copy of a file anywhere (Files app on iOS, Finder on the Mac).
    static func saveCopy(of url: URL) {
        guard let presenter = DialogPresenter.topViewController() else { return }
        let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
        presenter.present(picker, animated: true)
    }
}
