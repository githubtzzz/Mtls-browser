import XCTest

/// Walks through the main screens and attaches screenshots (exported by CI)
/// so the layout can be checked on iPhone and iPad.
final class ScreenshotTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments += ["-uiTesting", "-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        app.launch()
    }

    private var device: String {
        UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
    }

    private func snapshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "\(device)-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Taps by coordinate: menus and toolbar items in iOS 26 often refuse the
    /// "scroll to visible" step that a plain `tap()` performs first.
    private func tap(_ label: String) {
        let button = app.buttons[label].firstMatch
        guard button.waitForExistence(timeout: 5) else {
            XCTFail("button \(label) not found")
            return
        }
        tapCenter(button)
    }

    private func tapCenter(_ element: XCUIElement) {
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    func testMainScreens() {
        let address = app.textFields.firstMatch
        let found = address.waitForExistence(timeout: 15)
        snapshot("01-start")
        guard found else {
            XCTFail("address field not found:\n\(app.debugDescription)")
            return
        }

        // Certificates sheet via the "…" menu
        tap("Mehr")
        let certificates = app.buttons["Zertifikate"].firstMatch
        if certificates.waitForExistence(timeout: 5) {
            tapCenter(certificates)
            sleep(1)
            snapshot("02-certificates")
            tap("Fertig")
        }

        // Load a page
        tapCenter(address)
        address.typeText("example.com\n")
        sleep(5)
        snapshot("03-page")

        // Second tab, then tab overview
        tap("Mehr")
        let newTab = app.buttons["Neuer Tab"].firstMatch
        if newTab.waitForExistence(timeout: 5) {
            tapCenter(newTab)
            sleep(1)
            snapshot("04-new-tab")
        }
        tap("Tabs")
        sleep(1)
        snapshot("05-tabs")
        tap("Fertig")

        tap("Mehr")
        let settings = app.buttons["Einstellungen"].firstMatch
        if settings.waitForExistence(timeout: 5) {
            tapCenter(settings)
            sleep(1)
            snapshot("06-settings")
        }
    }

    func testLandscapeOnIPad() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("iPad only") }
        XCUIDevice.shared.orientation = .landscapeLeft
        let found = app.textFields.firstMatch.waitForExistence(timeout: 15)
        sleep(1)
        snapshot("07-landscape")
        XCTAssertTrue(found, "address field not found:\n\(app.debugDescription)")
        XCUIDevice.shared.orientation = .portrait
    }
}
