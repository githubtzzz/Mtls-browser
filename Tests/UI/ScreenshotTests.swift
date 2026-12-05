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

    func testMainScreens() {
        let address = app.descendants(matching: .any).matching(identifier: "addressField").firstMatch
        let found = address.waitForExistence(timeout: 15)
        snapshot("01-start")
        guard found else {
            XCTFail("address field not found:\n\(app.debugDescription)")
            return
        }

        // Certificates sheet via the "…" menu
        app.buttons["Mehr"].firstMatch.tap()
        let certificates = app.buttons["Zertifikate"].firstMatch
        if certificates.waitForExistence(timeout: 5) {
            certificates.tap()
            sleep(1)
            snapshot("02-certificates")
            app.buttons["Fertig"].firstMatch.tap()
        }

        // Load a page
        address.tap()
        address.typeText("example.com\n")
        sleep(5)
        snapshot("03-page")

        // Second tab, then tab overview
        app.buttons["Mehr"].firstMatch.tap()
        let newTab = app.buttons["Neuer Tab"].firstMatch
        if newTab.waitForExistence(timeout: 5) {
            newTab.tap()
            sleep(1)
            snapshot("04-new-tab")
        }
        app.buttons["Tabs"].firstMatch.tap()
        sleep(1)
        snapshot("05-tabs")
        app.buttons["Fertig"].firstMatch.tap()

        app.buttons["Mehr"].firstMatch.tap()
        let settings = app.buttons["Einstellungen"].firstMatch
        if settings.waitForExistence(timeout: 5) {
            settings.tap()
            sleep(1)
            snapshot("06-settings")
        }
    }

    func testLandscapeOnIPad() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("iPad only") }
        XCUIDevice.shared.orientation = .landscapeLeft
        let found = app.descendants(matching: .any).matching(identifier: "addressField").firstMatch.waitForExistence(timeout: 15)
        sleep(1)
        snapshot("07-landscape")
        XCTAssertTrue(found, "address field not found:\n\(app.debugDescription)")
        XCUIDevice.shared.orientation = .portrait
    }
}
