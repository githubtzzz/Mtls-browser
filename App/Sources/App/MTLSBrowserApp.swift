import SwiftUI

@main
struct MTLSBrowserApp: App {
    @State private var environment = AppEnvironment(
        uiTesting: ProcessInfo.processInfo.arguments.contains("-uiTesting")
    )

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(environment.store)
                .environment(environment.appLock)
                .environment(environment.prompts)
                .environment(environment.authHandler)
                .environment(environment.downloads)
                .environment(environment.settings)
                .environment(environment.browser)
                .environment(environment.importer)
                .environment(environment.purchases)
                .environment(environment.siteConfig)
                .environment(environment.sync)
                .environment(environment.expiry)
                .modelContainer(environment.container)
        }
        .commands {
            BrowserCommands(browser: environment.browser)
        }
    }
}
