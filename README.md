# Mutls – mTLS-Browser für iOS

iOS-Browser mit **eigenem Speicher für Client-Zertifikate (mTLS)** – unabhängig von den systemweiten Profilen.

- **Client-Zertifikate** importieren (.p12/.pfx) – aus der Dateien-App, über „Öffnen in…“/AirDrop oder direkt als Download im Browser
- Der private Schlüssel liegt im **App-eigenen Schlüsselbund**, `WhenUnlockedThisDeviceOnly` (kein iCloud-Sync, keine Übertragung per Backup)
- Fordert ein Server ein Zertifikat an, filtert die App nach den **vom Server akzeptierten CAs**, fragt **einmal** und **merkt sich die Wahl pro Host** (in den Einstellungen änder- und löschbar)
- **Eigene Server-CAs** (interne PKI): gelten zusätzlich zu den System-CAs, nur in dieser App
- **App-Sperre** mit Face ID/Code; solange die App gesperrt ist, wird kein Schlüssel verwendet. Im App-Umschalter wird der Inhalt abgedeckt
- Browser: Tabs, Lesezeichen, Verlauf (90 Tage), Downloads (mit mTLS), Teilen
- **iPhone und iPad.** Auf dem iPad gibt es eine Leiste oben im Safari-Stil mit Tab-Leiste, Querformat, Split View und Stage Manager sowie Tastaturkürzel: ⌘T, ⌘W, ⌘L, ⌘R, ⌘[ / ⌘], ⌃Tab. Halte ⌘ gedrückt, um die Übersicht zu sehen.
- Deutsch und Englisch, ab iOS 17
- **Gratis mit Pro-Einmalkauf** (kein Abo), Pro **7 Tage kostenlos testbar**: Die Gratis-Version nutzt ein Client-Zertifikat und eine eigene CA, Pro hebt die Grenzen auf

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

**Screenshots:** Ein UI-Test (`Tests/UI/ScreenshotTests.swift`) erstellt auf iPhone- und iPad-Simulator Screenshots der Hauptansichten. Die CI lädt sie als Artefakt `screenshots` hoch und schreibt sie zusätzlich verkleinert als Base64 zwischen `=====BEGIN-SCREENSHOT` und `=====END-SCREENSHOT` ins Log.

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

## Pro-Kauf und Testphase (In-App-Käufe)

- **Pro:** Typ **Nicht verbrauchbar** (Non-Consumable), Produkt-ID `<Bundle-ID>.pro` (`PRO_PRODUCT_ID` in `Config/Base.xcconfig`, in der Info.plist als `MTLSProProductID`).
- **Testphase:** zweiter Nicht-verbrauchbarer Kauf zum Preis **0**, Produkt-ID `<Bundle-ID>.trial7` (`TRIAL_PRODUCT_ID`). Apple schreibt den Namen „7-Day Trial“ vor (deutsch „7 Tage testen“, Richtlinie 3.1.1). Die 7 Tage zählen ab dem Kaufdatum der Transaktion. Damit hängt der Test an der Apple-ID und startet nach einer Neuinstallation nicht neu. Vor dem Start nennt die Bezahlseite Dauer, Folgen und Preis. Nach dem Start fragt die App, ob sie Mitteilungen senden darf, und erinnert dann einen Tag vor Testende.
- **Ohne Pro** (nie gekauft, Test abgelaufen oder erstattet) gilt:
  - Hinzufügen ist auf ein Client-Zertifikat und eine eigene CA begrenzt.
  - Verwendet werden nur **ein** Zertifikat und **eine** CA: standardmäßig die ältesten, sonst die in der Detailansicht gewählten.
  - Die übrigen bleiben gespeichert und sind als „Gesperrt“ markiert. Sie werden nicht angeboten oder zum Vertrauen genutzt und sind nach dem Kauf sofort wieder aktiv.
- **Lokal testen ohne App Store Connect:** Das Schema nutzt beim Ausführen `Config/Products.storekit`. Unter Debug → StoreKit → Manage Transactions lassen sich Käufe löschen oder erstatten. Ändert sich die Bundle-ID, müssen die `productID`s in `Products.storekit` mitgeändert werden.
- Die Unit-Tests prüfen Kauf, Erstattung, Test-Start, Testdauer und das Sperren mit `SKTestSession`.
- In UI-Tests spricht die App nicht mit StoreKit; mit dem Startargument `-uiTestingPro` erscheint sie als Pro.
- **App Store Connect:**
  - Beide In-App-Käufe mit denselben IDs anlegen: Pro z. B. für 14,99 € mit Familienfreigabe, den Test für 0 €.
  - Einen Screenshot der Bezahlseite für die Prüfung hochladen.
  - Beide Käufe zusammen mit der ersten App-Version einreichen.

## Pro-Funktionen

| Funktion | Kurz erklärt | Code |
|---|---|---|
| **Regeln pro Website** | Muster wie `intranet.firma.de`, `*.firma.de` oder `git.firma.de:8443` mit festem Zertifikat oder „kein Zertifikat“. Die genaueste Regel gewinnt: genauer Host vor Platzhalter, längerer vor kürzerem Platzhalter, mit Port vor ohne. `*.firma.de` gilt für alle Subdomains, aber nicht für `firma.de` selbst. | `Pro/SiteRulePattern.swift`, `Pro/SiteConfigStore.swift` |
| **Profile** | Jedes Profil hat einen eigenen `WKWebsiteDataStore(forIdentifier:)`, also eigene Cookies und Logins und getrennte TLS-Verbindungen. Optional gibt es ein festes Zertifikat pro Profil. Öffnen über „…“ → „Neuer Tab in Profil“. | `BrowserModel.swift`, `Views/ProViews.swift` |
| **iCloud-Sync** | Synchronisiert Einstellungen, Regeln, Profile, gemerkte Zuordnungen und Zertifikatsnamen über iCloud Key-Value Storage. Der neueste Stand gewinnt; beim Einschalten werden beide Seiten zusammengeführt. Cookies werden nicht synchronisiert. | `Pro/SyncService.swift`, `Pro/SyncSnapshot.swift` |
| **Schlüssel über iCloud-Schlüsselbund** | Pro Zertifikat einschaltbar: Die Identität wird mit `kSecAttrSynchronizable` und `WhenUnlocked` neu gespeichert, also Ende-zu-Ende-verschlüsselt von Apple. Ohne diesen Schalter verlässt kein Schlüssel das Gerät. | `IdentityKeychain.setSynchronized` |
| **YubiKey / PIV-Smartcards** | Identitäten, die eine Smartcard-Erweiterung (z. B. Yubico Authenticator) über CryptoTokenKit bereitstellt, erscheinen unter „Hardware-Schlüssel“. Gelesen wird über die Schlüsselbund-Gruppe `com.apple.token`. Der private Schlüssel bleibt auf dem Token, signiert wird dort (USB-C/Lightning oder NFC). Hardware-Identitäten zählen nicht zur Gratis-Grenze, sind aber nur mit Pro nutzbar. | `Security/TokenKeychain.swift`, `Views/ProViews.swift` |
| **Ablauf-Erinnerung** | Lokale Mitteilung 14 Tage vor Ablauf um 9 Uhr (bzw. 1 Tag vorher, falls das schon vorbei ist). | `Pro/ExpiryNotifier.swift` |

Reihenfolge bei einer Zertifikatsanfrage: Profil-Zertifikat → genaueste Regel → gemerkte Zuordnung → Nachfrage. Ohne Pro greifen nur die gemerkten Zuordnungen und die Nachfrage. Profiltabs öffnen dann im Standardprofil.

**MDM (Managed App Configuration):**
- `DisableICloudSync` (Bool) schaltet die iCloud-Synchronisierung ab.
- `DisableKeySync` (Bool) blendet den Schlüssel-Sync aus.

**Für Gerätebuilds:** Das Projekt enthält die iCloud-Berechtigung (Key-Value Storage). Mit automatischer Signierung legt Xcode die Fähigkeit selbst an. Sonst im Developer-Portal „iCloud“ für die App-ID aktivieren.

## Mac (Apple Silicon)

- Die iOS-App läuft ohne Umbau als **„Designed for iPad“-App** auf Macs mit Apple-Chip. In Xcode das Ziel „My Mac (Designed for iPad)“ wählen.
- Im Mac App Store erscheint sie, solange in App Store Connect unter „Preise und Verfügbarkeit“ die Verfügbarkeit auf Apple-Silicon-Macs eingeschaltet ist.
- Der Pro-Kauf gilt automatisch auch auf dem Mac.
- Mac-spezifisch über `Platform.isMac`:
  - Download-Hinweis mit „Kopie sichern“ (Finder statt Dateien-App),
  - YubiKey-Texte ohne NFC und mit dem Hinweis auf die eingebaute PIV-Unterstützung von macOS.
- Ungeprüft: Ob macOS-Smartcards (PIV) für eine iPad-App auf dem Mac über `com.apple.token` sichtbar sind.
- Intel-Macs werden nicht unterstützt. Dafür wäre Mac Catalyst nötig.

## Bekannte Einschränkungen

- **TLS-Verbindungen werden wiederverwendet.** Nach „Anderes Zertifikat wählen“ kann eine bereits offene Verbindung noch das alte Zertifikat nutzen, bis sie geschlossen wird. Im Zweifel die App neu starten.
- Der Python-Testserver schickt keine CA-Liste mit. In der Auswahl erscheinen dann alle Zertifikate als „passend“.
- HTTP-Basic-Auth hat noch keinen eigenen Dialog.
- **YubiKey/PIV** braucht eine App mit Smartcard-Erweiterung (CryptoTokenKit), z. B. Yubico Authenticator. Mutls liest die Identitäten nur aus der Token-Schlüsselbund-Gruppe. Ohne echten Schlüssel ist das bisher nur mit einer simulierten Identität getestet.

## App Store

- **App Store Connect:** App „Mutls“ (Apple-ID 6843738337), In-App-Käufe `app.mutls.ios.pro` (14,99 €, Familienfreigabe) und `app.mutls.ios.trial7` (0 €), interne TestFlight-Gruppe „Intern“.
- Die Beschreibung eines In-App-Kaufs darf höchstens 55 Zeichen lang sein.

### Build hochladen (TestFlight)

```bash
export TEAM_ID=…  ASC_KEY_ID=…  ASC_ISSUER_ID=…
export ASC_KEY_PATH=~/.appstoreconnect/private_keys/AuthKey_$ASC_KEY_ID.p8   # Standardwert
tools/release/upload.sh
```

- Das Skript erzeugt das Projekt, archiviert mit der Build-Nummer `JJJJMMTTHHMM` (oder `BUILD_NUMBER`) und lädt per API-Schlüssel hoch. `build/ExportOptions.plist` enthält die Team-ID und liegt deshalb im ignorierten Ordner `build/`.
- **Signierung:** Mit einem API-Schlüssel fragt Xcodes automatische Export-Signierung nach Cloud-verwalteten Distributionszertifikaten. Darauf haben API-Schlüssel keinen Zugriff („Cloud signing permission error“, HTTP 403). Deshalb signiert das Skript den Export standardmäßig manuell. Einmalig nötig sind:
  - ein Zertifikat „Apple Distribution“ im Anmelde-Schlüsselbund,
  - das App-Store-Profil „Mutls App Store“ für `app.mutls.ios`, installiert unter `~/Library/MobileDevice/Provisioning Profiles`. Beides lässt sich per API anlegen (`POST /v1/certificates`, `POST /v1/profiles`) oder im Developer-Portal. Das Profil enthält iCloud (Key-Value Storage); nach einer neuen Fähigkeit muss es neu erzeugt werden.
- Andere Profile mit `PROFILE_NAME=…`, automatische Signierung mit `SIGNING=automatic` (nur mit Zugriff auf Cloud-Signierung).
- Die Verarbeitung dauert danach etwa 5–30 Minuten. Interne Tester sehen den Build anschließend in der TestFlight-App.

### Noch offen

- Privacy Manifest liegt in `App/Resources/PrivacyInfo.xcprivacy` (kein Tracking, keine erhobenen Daten; UserDefaults CA92.1, Datei-Zeitstempel C617.1 für die Download-Liste)
- Datenschutzerklärung und App-Datenschutzangaben (es werden keine Daten erhoben)
- Export-Compliance: Die App nutzt nur die Kryptografie des Systems, daher `ITSAppUsesNonExemptEncryption = NO` (bereits gesetzt)
- App-Icon (hell, dunkel, getönt) liegt in `App/Resources/Assets.xcassets/AppIcon.appiconset`; Quelle ist Logo-Konzept A „Zwei Ringe“
