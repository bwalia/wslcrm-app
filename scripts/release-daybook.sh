#!/bin/bash
# Build Daybook for the App Store and, only with UPLOAD=1, send it to TestFlight.
#   ASC_KEY_ID=… ASC_ISSUER_ID=… [UPLOAD=1] scripts/release-daybook.sh
#   ARCHIVE_ONLY=1 scripts/release-daybook.sh    # unsigned build, talks to nobody
# Testers get the integration server (HMRC's sandbox). For real accounts: CONFIGURATION=Release-Daybook-Prod
# WSLCRM_PROD_API_BASE_URL=https://… (docs/DAYBOOK.md says what must be in place first).
# The key file stays in ~/.appstoreconnect/private_keys, never in this repo.
set -euo pipefail
cd "$(dirname "$0")/.."
TEAM="${DEVELOPMENT_TEAM:-PAS2QUVJHC}" ID=uk.co.daybook.app
CONFIG="${CONFIGURATION:-Release-Daybook}"
BUILD="${BUILD_NUMBER:-$(date -u +%Y%m%d%H%M)}"
OUT="$PWD/build/daybook-$BUILD" ARCHIVE="$PWD/build/daybook-$BUILD/Daybook.xcarchive"
APP="$ARCHIVE/Products/Applications/WSLCRM.app"
xcodegen generate --quiet
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:$PATH" # Homebrew's rsync breaks the export
mkdir -p "$OUT"

echo "==> Build $BUILD"
xcodebuild archive -quiet -project WSLCRM.xcodeproj -scheme Daybook -configuration "$CONFIG" \
  -destination 'generic/platform=iOS' -archivePath "$ARCHIVE" -derivedDataPath "${DERIVED_DATA:-build/dd-daybook}" \
  DEVELOPMENT_TEAM="$TEAM" CURRENT_PROJECT_VERSION="$BUILD" CODE_SIGNING_ALLOWED=NO \
  ${WSLCRM_PROD_API_BASE_URL:+WSLCRM_PROD_API_BASE_URL="$WSLCRM_PROD_API_BASE_URL"}

# What must be true of anything testers get.
val() { /usr/libexec/PlistBuddy -c "Print :$1" "$APP/Info.plist"; }
[[ "$(val CFBundleIdentifier)" = "$ID" ]] || { echo "error: wrong app ID" >&2; exit 1; }
[[ "$(val CFBundleDisplayName)" = Daybook ]] || { echo "error: wrong name" >&2; exit 1; }
[[ -f "$APP/videos.json" && -f "$APP/demo-tours.json" ]] || { echo "error: no demos or videos" >&2; exit 1; }
[[ -f "$APP/PrivacyInfo.xcprivacy" ]] || { echo "error: no privacy file" >&2; exit 1; }
echo "Built: $ARCHIVE (server: $(val WSLAPIBaseURL))"
[[ "${ARCHIVE_ONLY:-0}" = 1 ]] && exit 0

: "${ASC_KEY_ID:?set ASC_KEY_ID}" "${ASC_ISSUER_ID:?set ASC_ISSUER_ID}"
KEY="${ASC_KEY_PATH:-$HOME/.appstoreconnect/private_keys/AuthKey_$ASC_KEY_ID.p8}"
[[ -f "$KEY" ]] || { echo "error: no API key at $KEY" >&2; exit 1; }
plist() { printf '<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n<plist version="1.0"><dict>%s</dict></plist>\n' "$1"; }
# The export reads the entitlements from the build's signature, so give it a placeholder one.
plist "<key>application-identifier</key><string>$TEAM.$ID</string><key>com.apple.developer.team-identifier</key><string>$TEAM</string><key>aps-environment</key><string>production</string>" > "$OUT/entitlements.plist"
codesign -f -s - --entitlements "$OUT/entitlements.plist" --generate-entitlement-der "$APP"
plist "<key>method</key><string>app-store-connect</string><key>destination</key><string>export</string><key>signingStyle</key><string>automatic</string><key>teamID</key><string>$TEAM</string><key>uploadSymbols</key><true/><key>manageAppVersionAndBuildNumber</key><false/>" > "$OUT/options.plist"

echo "==> Sign with Apple's cloud certificate"
# This Mac also holds revoked certificates that Xcode may pick. Hide the keychains from this one command.
mkdir -p "$OUT/home/Library/Keychains" "$OUT/home/Library/Preferences"
HOME="$OUT/home" CFFIXED_USER_HOME="$OUT/home" sandbox-exec \
  -p '(version 1)(allow default)(deny file-read* (literal "/Library/Keychains/System.keychain"))' \
  xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$OUT/export" -exportOptionsPlist "$OUT/options.plist" \
  -allowProvisioningUpdates -authenticationKeyPath "$KEY" -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID"
IPA="$(ls "$OUT"/export/*.ipa)"
echo "Signed: $IPA"
[[ "${UPLOAD:-0}" = 1 ]] || { echo "Not uploaded. Set UPLOAD=1 to send it to TestFlight."; exit 0; }

echo "==> Upload"
API_PRIVATE_KEYS_DIR="$(dirname "$KEY")" xcrun altool --upload-app -f "$IPA" -t ios --apiKey "$ASC_KEY_ID" --apiIssuer "$ASC_ISSUER_ID"
