import SwiftUI

/// Keyboard shortcuts for hardware keyboards (iPad). Hold ⌘ to see them.
struct BrowserCommands: Commands {
    let browser: BrowserModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Tab") { browser.newTabFromKeyboard() }
                .keyboardShortcut("t")
            Button("Close Tab") { browser.closeSelectedTab() }
                .keyboardShortcut("w")
        }
        CommandMenu("Navigate") {
            Button("Open Location") { browser.focusAddressBar() }
                .keyboardShortcut("l")
            Button("Reload") { browser.selectedTab?.reload() }
                .keyboardShortcut("r")
            Button("Stop") { browser.selectedTab?.stopLoading() }
                .keyboardShortcut(".")
            Divider()
            Button("Back") { browser.selectedTab?.goBack() }
                .keyboardShortcut("[")
            Button("Forward") { browser.selectedTab?.goForward() }
                .keyboardShortcut("]")
            Divider()
            Button("Next Tab") { browser.selectAdjacentTab(offset: 1) }
                .keyboardShortcut(.tab, modifiers: .control)
            Button("Previous Tab") { browser.selectAdjacentTab(offset: -1) }
                .keyboardShortcut(.tab, modifiers: [.control, .shift])
        }
    }
}
