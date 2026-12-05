import Foundation
import Observation

@MainActor
@Observable
final class BrowserSettings {
    private enum Keys {
        static let searchEngine = "searchEngine"
        static let restoreTabs = "restoreTabs"
    }

    var searchEngine: SearchEngine {
        didSet {
            UserDefaults.standard.set(searchEngine.rawValue, forKey: Keys.searchEngine)
            onChange?()
        }
    }

    var restoreTabs: Bool {
        didSet {
            UserDefaults.standard.set(restoreTabs, forKey: Keys.restoreTabs)
            onChange?()
        }
    }

    /// Called after a change (used by iCloud sync).
    @ObservationIgnored var onChange: (() -> Void)?

    init() {
        let defaults = UserDefaults.standard
        defaults.register(defaults: [Keys.restoreTabs: true])
        searchEngine = SearchEngine(rawValue: defaults.string(forKey: Keys.searchEngine) ?? "") ?? .duckDuckGo
        restoreTabs = defaults.bool(forKey: Keys.restoreTabs)
    }
}
