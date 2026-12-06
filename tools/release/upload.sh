#!/bin/zsh
# Archive Mutls and upload it to App Store Connect (TestFlight).
#
# Required environment (never commit these values):
#   TEAM_ID         Apple Developer Team ID
#   ASC_KEY_ID      App Store Connect API key ID
#   ASC_ISSUER_ID   App Store Connect API issuer ID
#   ASC_KEY_PATH    path to AuthKey_<ASC_KEY_ID>.p8
#                   (default: ~/.appstoreconnect/private_keys/AuthKey_$ASC_KEY_ID.p8)
# Optional:
#   SIGNING         "manual" (default) or "automatic"
#   PROFILE_NAME    App Store provisioning profile for manual signing (default: "Mutls App Store")
#   BUILD_NUMBER    CFBundleVersion (default: date +%Y%m%d%H%M)
#
# Why manual signing by default: with an API key, Xcode's automatic export signing asks for
# cloud-managed distribution certificates, which API keys may not access (403). Manual export
# uses a local "Apple Distribution" certificate and the profile named above (see README).
set -euo pipefail

cd "$(dirname "$0")/../.."

: "${TEAM_ID:?TEAM_ID is not set}"
: "${ASC_KEY_ID:?ASC_KEY_ID is not set}"
: "${ASC_ISSUER_ID:?ASC_ISSUER_ID is not set}"
ASC_KEY_PATH="${ASC_KEY_PATH:-$HOME/.appstoreconnect/private_keys/AuthKey_$ASC_KEY_ID.p8}"
[[ -f "$ASC_KEY_PATH" ]] || { echo "API key not found: $ASC_KEY_PATH" >&2; exit 1; }
SIGNING="${SIGNING:-manual}"
PROFILE_NAME="${PROFILE_NAME:-Mutls App Store}"
BUILD_NUMBER="${BUILD_NUMBER:-$(date +%Y%m%d%H%M)}"
BUNDLE_ID="$(sed -nE 's/^PRODUCT_BUNDLE_IDENTIFIER *= *([^ ]+).*/\1/p' Config/Base.xcconfig)"

AUTH=(-allowProvisioningUpdates
      -authenticationKeyPath "$ASC_KEY_PATH"
      -authenticationKeyID "$ASC_KEY_ID"
      -authenticationKeyIssuerID "$ASC_ISSUER_ID")

mkdir -p build
ARCHIVE=build/Mutls.xcarchive
EXPORT_OPTIONS=build/ExportOptions.plist   # build/ is gitignored (contains the Team ID)

echo "==> Generating project"
xcodegen generate --quiet

echo "==> Archiving build $BUILD_NUMBER ($BUNDLE_ID)"
rm -rf "$ARCHIVE" build/export
xcodebuild -project MTLSBrowser.xcodeproj -scheme MTLSBrowser -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$ARCHIVE" archive \
  "${AUTH[@]}" DEVELOPMENT_TEAM="$TEAM_ID" CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
  | grep -E "error:|warning: .*sign|\*\* ARCHIVE" || true
[[ -d "$ARCHIVE" ]] || { echo "Archive failed" >&2; exit 1; }

echo "==> Writing $EXPORT_OPTIONS ($SIGNING signing)"
cat > "$EXPORT_OPTIONS" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key><string>app-store-connect</string>
	<key>destination</key><string>upload</string>
	<key>signingStyle</key><string>$SIGNING</string>
	<key>teamID</key><string>$TEAM_ID</string>
	<key>uploadSymbols</key><true/>
PLIST
if [[ "$SIGNING" == manual ]]; then
  cat >> "$EXPORT_OPTIONS" <<PLIST
	<key>signingCertificate</key><string>Apple Distribution</string>
	<key>provisioningProfiles</key>
	<dict><key>$BUNDLE_ID</key><string>$PROFILE_NAME</string></dict>
PLIST
fi
printf '</dict>\n</plist>\n' >> "$EXPORT_OPTIONS"

echo "==> Exporting and uploading"
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$EXPORT_OPTIONS" \
  -exportPath build/export "${AUTH[@]}" \
  | grep -E "error|warning|Upload|\*\* EXPORT"

echo "==> Uploaded build $BUILD_NUMBER. Processing in App Store Connect takes about 5-30 minutes."
