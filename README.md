# mTLS Browser (iOS)

iOS-Browser mit **eigenem Speicher für Client-Zertifikate (mTLS)** – unabhängig von den systemweiten Profilen.

- **Client-Zertifikate** importieren (.p12/.pfx) – aus der Dateien-App, über „Öffnen in…“/AirDrop oder direkt als Download im Browser
- Der private Schlüssel liegt im **App-eigenen Schlüsselbund**, `WhenUnlockedThisDeviceOnly` (kein iCloud-Sync, keine Übertragung per Backup)
- Fordert ein Server ein Zertifikat an, filtert die App nach den **vom Server akzeptierten CAs**, fragt **einmal** und **merkt sich die Wahl pro Host** (in den Einstellungen änder- und löschbar)
- **Eigene Server-CAs** (interne PKI): gelten zusätzlich zu den System-CAs, nur in dieser App
- **App-Sperre** mit Face ID/Code; solange die App gesperrt ist, wird kein Schlüssel verwendet. Im App-Umschalter wird der Inhalt abgedeckt
- Browser: Tabs, Lesezeichen, Verlauf (90 Tage), Downloads (mit mTLS), Teilen
- **iPhone und iPad.** Auf dem iPad gibt es eine Leiste oben im Safari-Stil mit Tab-Leiste, Querformat, Split View und Stage Manager sowie Tastaturkürzel: ⌘T, ⌘W, ⌘L, ⌘R, ⌘[ / ⌘], ⌃Tab. Halte ⌘ gedrückt, um die Übersicht zu sehen.
- Deutsch und Englisch, ab iOS 17
- **Gratis mit Pro-Einmalkauf** (kein Abo): Die Gratis-Version verwaltet ein Client-Zertifikat und eine eigene CA, Pro hebt die Grenzen auf

## Projekt aufsetzen (Mac)

```bash
brew install xcodegen
cp Config/Local.xcconfig.example Config/Local.xcconfig   # DEVELOPMENT_TEAM eintragen
xcodegen generate
open MTLSBrowser.xcodeproj
```

- `Config/Local.xcconfig` ist per `.gitignore` ausgeschlossen. Dort stehen Team-ID und optional eine eigene Bundle-ID.
- App-Name, Bundle-ID und Version stehen in `Config/Base.xcconfig`.
- Das `.xcodeproj` wird **nicht** eingecheckt. Nach dem Hinzufügen neuer Dateien `xcodegen generate` erneut ausführen.

## Testen

**Unit-Tests:** In Xcode mit ⌘U oder automatisch per GitHub Actions bei jedem Push (`.github/workflows/ci.yml`).
Die Test-Zertifikate liegen in `Tests/Fixtures` und werden von `tools/make-test-certs.sh` erzeugt.

**Screenshots:** Ein UI-Test (`Tests/UI/ScreenshotTests.swift`) erstellt auf iPhone- und iPad-Simulator Screenshots der Hauptansichten. Die CI lädt sie als Artefakt `screenshots` hoch.

**Übersetzungen:** `python3 tools/l10n/gen_catalog.py` liest alle UI-Texte aus dem Code und erzeugt `Localizable.xcstrings`. Die deutschen Texte stehen im Skript. Alternativ lassen sie sich direkt im String Catalog in Xcode pflegen.

**Ende-zu-Ende mit eigenem mTLS-Server** (Mac und iPhone im selben WLAN):

```bash
tools/make-test-certs.sh tools/out "localhost,$(hostname),$(ipconfig getifaddr en0)"
python3 tools/mtls-test-server.py --dir tools/out --port 8443
```

1. `tools/out/ca.pem` und `tools/out/client.p12` (Passwort `test`) per AirDrop aufs iPhone schicken und in der App öffnen.
   Alternativ den Server mit `--optional` starten und beide Dateien unter `https://<mac>:8443/files/` im Browser laden. Dann zuerst `ca.pem` importieren.
2. `https://<mac-ip>:8443/` öffnen: Die Zertifikatsauswahl erscheint, danach zeigt die Seite den Subject des gesendeten Zertifikats.
3. `chain-client.p12` testet ein Zertifikat einer Zwischen-CA: Die App muss die Zwischen-CA mitsenden.

## Architektur

| Bereich | Dateien |
|---|---|
| Zertifikats-Parsing (DER/X.509, nur Anzeige) | `App/Sources/Security/DER.swift`, `X509Certificate.swift` |
| Schlüsselbund, PKCS#12-Import | `IdentityKeychain.swift`, `PKCS12Importer.swift` |
| Speicher (Schlüsselbund + SwiftData-Metadaten, Host-Zuordnungen, CAs) | `CertificateStore.swift`, `Persistence/Models.swift` |
| TLS-Challenges (Client-Zertifikat, Server-Vertrauen) | `AuthenticationHandler.swift`, `CertificatePromptCenter.swift` |
| App-Sperre | `AppLock.swift` |
| Pro-Kauf (StoreKit 2), Gratis-Grenzen | `Store/PurchaseManager.swift`, `Store/FreeTierPolicy.swift`, `Views/PaywallView.swift` |
| Browser (WKWebView pro Tab, Downloads) | `Browser/*` |
| Oberfläche (SwiftUI) | `Views/*` |

WebKit fragt für jede neue TLS-Verbindung (Hauptseite, Sub-Resources, XHR, Downloads) über `webView(_:respondTo:)` bzw. `download(_:didReceive:)` nach. Der `AuthenticationHandler` antwortet mit einer `URLCredential(identity:certificates:persistence: .none)`. Gleichzeitige Anfragen für denselben Host werden zu **einer** Abfrage zusammengefasst.

## Pro-Kauf (In-App-Kauf)

- Ein einziges Produkt vom Typ **Nicht verbrauchbar** (Non-Consumable), Produkt-ID `<Bundle-ID>.pro` (Einstellung `PRO_PRODUCT_ID` in `Config/Base.xcconfig`, landet als `MTLSProProductID` in der Info.plist).
- Die Gratis-Grenzen greifen nur beim **Hinzufügen**. Was bereits importiert ist, funktioniert weiter, auch nach einer Erstattung.
- **Lokal testen ohne App Store Connect:** Das Schema nutzt beim Ausführen `Config/Products.storekit`. Käufe laufen dann gegen Xcodes lokalen StoreKit-Test (Debug → StoreKit → Manage Transactions zum Erstatten oder Zurücksetzen). Ändert sich die Bundle-ID, muss die `productID` in `Products.storekit` mitgeändert werden.
- Die Unit-Tests prüfen Kauf und Erstattung mit `SKTestSession`.
- In UI-Tests spricht die App nicht mit StoreKit; mit dem Startargument `-uiTestingPro` erscheint sie als Pro.
- **App Store Connect:** In-App-Kauf mit derselben ID anlegen (Preis z. B. 14,99 €, Familienfreigabe an), Screenshot der Bezahlseite für die Prüfung hochladen und den Kauf zusammen mit der ersten App-Version einreichen. Für Tests auf dem Gerät per TestFlight genügt ein Sandbox-Account.

## Bekannte Einschränkungen

- **TLS-Verbindungen werden wiederverwendet.** Nach „Anderes Zertifikat wählen“ kann eine bereits offene Verbindung noch das alte Zertifikat nutzen, bis sie geschlossen wird. Im Zweifel die App neu starten.
- Der Python-Testserver schickt keine CA-Liste mit. In der Auswahl erscheinen dann alle Zertifikate als „passend“.
- HTTP-Basic-Auth hat noch keinen eigenen Dialog.
- **YubiKey/PIV** ist für eine spätere Version geplant: über CryptoTokenKit bzw. die Token-Schlüsselbund-Gruppe. Der Matcher arbeitet bereits auf `SecIdentity` und ist damit vorbereitet.

## App Store (später)

- Privacy Manifest (`PrivacyInfo.xcprivacy`) für die UserDefaults-Nutzung ergänzen
- Datenschutzerklärung und App-Datenschutzangaben (es werden keine Daten erhoben)
- Export-Compliance: Die App nutzt nur die Kryptografie des Systems, daher `ITSAppUsesNonExemptEncryption = NO` (bereits gesetzt)
- App-Icon fehlt noch (`App/Resources/Assets.xcassets/AppIcon.appiconset`)
