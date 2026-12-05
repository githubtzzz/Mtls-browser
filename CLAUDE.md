# CLAUDE.md

**Mutls** (Bundle-ID `app.mutls.ios`): iOS-Browser (iPhone und iPad, ab iOS 17) mit eigenem Speicher für mTLS-Client-Zertifikate. SwiftUI, WKWebView, SwiftData, StoreKit 2. Die README (deutsch) beschreibt Funktionen, Einrichtung und Architektur. Diese Datei sammelt, was man beim Arbeiten am Code wissen muss.

## Bauen und Testen

- Das Xcode-Projekt wird mit **XcodeGen** aus `project.yml` erzeugt: `xcodegen generate`. `*.xcodeproj`, `App/Info.plist` und `App/MTLSBrowser.entitlements` sind generiert und gitignored. Änderungen an Info.plist, Berechtigungen oder Schema gehören in `project.yml`.
- Gemeinsame Build-Einstellungen stehen in `Config/Base.xcconfig`. Persönliches wie die Team-ID gehört in `Config/Local.xcconfig` (gitignored). Niemals eine Team-ID committen.
- Tests: Schema `MTLSBrowser`, Ziele `MTLSBrowserTests` (Unit) und `MTLSBrowserUITests` (Screenshots).
- **Ohne Mac (Linux-Container) ist die GitHub-Action der Compiler.** `.github/workflows/ci.yml` baut auf `macos-15` (iPhone 17 Pro und iPad Pro 13" Simulator), führt Unit- und UI-Tests aus und schreibt Screenshots als Base64 ins Log.
  - Lauf finden: `gh api "repos/<owner>/<repo>/actions/runs?branch=<branch>&per_page=1"`
  - Log: `gh api repos/<owner>/<repo>/actions/jobs/<job-id>/logs`
  - Darin nach `error:`, `Result:` und `FAILED:` suchen. Screenshots stehen zwischen `=====BEGIN-SCREENSHOT <name>` und `=====END-SCREENSHOT`.
  - Ein neuer Push bricht den laufenden Lauf ab (`concurrency`). Erst pushen, wenn man das Ergebnis des laufenden Laufs nicht mehr braucht.
  - Artefakt-Downloads sind aus der Sandbox gesperrt (blob.core.windows.net), daher der Umweg über das Log.
- Vor dem Push sorgfältig gegenlesen. Ein Compilerfehler kostet einen CI-Lauf von etwa 10 Minuten.

## Swift-Konventionen

- Swift 5 Sprachmodus, `SWIFT_STRICT_CONCURRENCY = minimal`.
- Langlebige Dienste sind `@MainActor @Observable final class` und werden in `App/AppEnvironment.swift` verdrahtet. Per `.environment(...)` kommen sie in `MTLSBrowserApp`. Ein neuer Dienst braucht beide Stellen.
- Statische Werte, die als Default-Argument eines `@MainActor`-Initialisierers dienen, müssen `nonisolated static` sein (sonst Compilerfehler).
- Reine Logik bekommt einen eigenen `enum`/`struct` ohne UIKit, StoreKit oder Keychain, damit sie testbar bleibt. Beispiele: `FreeTierPolicy`, `SiteRulePattern`, `SiteRuleResolver`, `SyncSnapshot.merged`, `ExpiryReminderPolicy`.
- Rückrufe zwischen Diensten laufen über `@ObservationIgnored var onChange: (() -> Void)?` und werden in `AppEnvironment` mit `[weak …]` gesetzt.
- WebKit-Delegates nutzen die Completion-Handler-Varianten, nicht die `async`-Varianten. KVO auf WKWebView läuft über `MainActor.assumeIsolated`.
- Texte in Ternären als `LocalizedStringKey(...)` schreiben. Sonst werden sie als `String` nicht übersetzt.

## Sicherheit (nicht aufweichen)

- Private Schlüssel liegen im App-Schlüsselbund mit `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`.
  - Einzige Ausnahme ist der ausdrückliche, pro Zertifikat einschaltbare iCloud-Schlüsselbund-Sync (`IdentityKeychain.setSynchronized`). Den kann MDM mit `DisableKeySync` sperren.
  - Keychain-Abfragen auf Identitäten, Zertifikate oder Schlüssel brauchen `kSecAttrSynchronizable: kSecAttrSynchronizableAny`, sonst fehlen die synchronisierten Einträge.
- Hardware-Identitäten (YubiKey/PIV) kommen nur lesend über `TokenKeychain` (Gruppe `com.apple.token`, `ClientIdentity.tokenID`). Sie werden nicht gespeichert, umbenannt, gelöscht oder synchronisiert. In `keychain-access-groups` (`project.yml`) muss die eigene App-Gruppe an erster Stelle bleiben.
- `URLCredential` immer mit `persistence: .none`. Die Entscheidung trifft `AuthenticationHandler` bei jeder Verbindung.
- Reihenfolge bei Client-Zertifikat-Anfragen (`AuthenticationHandler.handleClientCertificate`):
  1. Profil-Zertifikat
  2. genaueste Site-Regel (beide nur mit Pro)
  3. gemerkte Host-Zuordnung
  4. Sitzungsentscheidung
  5. Nachfrage

  Gesperrte Identitäten (Gratis-Version) werden nie angeboten: `store.usableIdentity…` verwenden, nicht `identity(withFingerprint:)`.
- Eigene CAs gelten nur in dieser App zusätzlich zu den System-CAs (`SecTrustSetAnchorCertificatesOnly(false)`).
- Keine Schlüssel, Passwörter oder Zertifikatsinhalte loggen.

## Pro und Gratis

- Pro ist ein nicht verbrauchbarer In-App-Kauf (`<Bundle-ID>.pro`), kein Abo.
- Die Testphase ist ein zweiter Kauf für 0 € (`<Bundle-ID>.trial7`, Name „7-Day Trial“), 7 Tage ab Kaufdatum. Die IDs stehen in `Config/Base.xcconfig` und `Config/Products.storekit`.
- `PurchaseManager.isPro` ist wahr bei Kauf oder aktivem Test. Änderungen verteilt `onProChange` in `AppEnvironment` an:
  - `CertificateStore.isUnlimited`: Sperre auf 1 Zertifikat und 1 CA; Hardware-Schlüssel sind ohne Pro gesperrt und zählen nicht zur Grenze (`softwareIdentities`),
  - `SiteConfigStore.isActive`: Regeln und Profile,
  - `SyncService.isPro`.
- Neue Pro-Funktionen prüfen eines dieser Flags. In der Oberfläche zeigen sie `ProBadge` und öffnen ohne Pro die Bezahlseite (`showPaywall` bzw. `importer.paywall`).
- Ohne Pro wird nichts gelöscht, nur gesperrt.

## Lokalisierung

- Englisch ist Quellsprache, Deutsch kommt aus `tools/l10n/gen_catalog.py` (Wörterbuch `DE`). Nach UI-Textänderungen `python3 tools/l10n/gen_catalog.py` ausführen. Das Skript meldet `MISSING:` und `UNUSED:`, fehlende Übersetzungen ins Wörterbuch eintragen.
- Int-Interpolationen werden zu `%lld`, alles andere zu `%@`. Neue Int-Ausdrücke müssen in `INT_EXPR` in `tools/l10n/extract.py` eingetragen werden, sonst passt der Schlüssel nicht.
- `Text(verbatim:)` für Daten, die nicht übersetzt werden (Hostnamen, Zertifikatsnamen).

## Tests

- Unit-Tests nutzen In-Memory-SwiftData (`PersistenceSchema.makeContainer(inMemory: true)`) und eigene `UserDefaults(suiteName:)`.
- Keychain-Tests löschen vorher und nachher alle Identitäten und überspringen sich bei `errSecMissingEntitlement`.
- StoreKit-Tests laufen mit `SKTestSession(configurationFileNamed: "Products")`. Die Datei ist als Ressource im Test-Target.
- Testzertifikate: `Tests/Fixtures`, Passwort `test`, erzeugt mit `tools/make-test-certs.sh`.
- UI-Tests starten mit `-uiTesting -AppleLanguages (de)`: In-Memory-Daten, keine App-Sperre, kein StoreKit. `-uiTestingPro` simuliert Pro.
  - Elemente werden über deutsche Labels gefunden.
  - Unter iOS 26 per Koordinate tippen (`tap(_:)`/`tapCenter(_:)` in `ScreenshotTests`). Ein normales `tap()` scheitert dort an Menüs.
  - Das Adressfeld ist `app.textFields.firstMatch`.
- Screenshots nicht ins Repo committen.

## Git

- Entwicklung auf dem zugewiesenen Feature-Branch. Commit-Nachrichten auf Englisch, Doku und UI-Texte zweisprachig wie oben.
