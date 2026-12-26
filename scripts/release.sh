#!/usr/bin/env bash
# One command to build store-ready release files.
#
#   scripts/release.sh android   Signed Play bundle (.aab) in Android/app/build/outputs/bundle/release/
#   scripts/release.sh ios       Archive and upload to App Store Connect (TestFlight). Mac only.
#
# Bump the version first (see MAINTENANCE.md). Nothing here submits for review or
# releases to users: that stays a manual step in Play Console / App Store Connect.
#
# Needs, kept out of git:
#   Android: Android/keystore.properties and the upload keystore it points to.
#   iOS:     an App Store Connect API key. Defaults match the Mac setup:
#            ~/.appstoreconnect/private_keys/AuthKey_<ID>.p8 and ~/.appstoreconnect/key_info.env
#            (that file sets ASC_KEY_ID and ASC_ISSUER_ID).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"

android() {
  [ -f "$ROOT/Android/keystore.properties" ] || { echo "Missing Android/keystore.properties (see README)." >&2; exit 1; }
  (cd "$ROOT/Android" && ./gradlew --no-daemon clean testDebugUnitTest bundleRelease)
  ls -l "$ROOT"/Android/app/build/outputs/bundle/release/*.aab
  echo "Upload this .aab to Play (internal testing first)."
}

ios() {
  [ "$(uname)" = Darwin ] || { echo "iOS releases need a Mac." >&2; exit 1; }
  local env="${ASC_KEY_ENV:-$HOME/.appstoreconnect/key_info.env}"
  # shellcheck disable=SC1090
  [ -f "$env" ] && source "$env"
  : "${ASC_KEY_ID:?Set ASC_KEY_ID (or put it in $env)}"
  : "${ASC_ISSUER_ID:?Set ASC_ISSUER_ID (or put it in $env)}"
  local key="${ASC_KEY_PATH:-$HOME/.appstoreconnect/private_keys/AuthKey_${ASC_KEY_ID}.p8}"
  [ -f "$key" ] || { echo "Missing API key file $key" >&2; exit 1; }
  [ -f "$ROOT/iOS/SecureCardWallet/GoogleService-Info.plist" ] || { echo "Missing iOS/SecureCardWallet/GoogleService-Info.plist (see README)." >&2; exit 1; }

  "$ROOT/scripts/test.sh" ios-unit

  cd "$ROOT/iOS"
  xcodegen generate --quiet
  local out="$ROOT/build/ios-release"
  rm -rf "$out" && mkdir -p "$out"
  local auth=(-allowProvisioningUpdates
              -authenticationKeyPath "$key"
              -authenticationKeyID "$ASC_KEY_ID"
              -authenticationKeyIssuerID "$ASC_ISSUER_ID")
  xcodebuild archive \
    -project SecureCardWallet.xcodeproj -scheme SecureCardWallet \
    -configuration Release -destination 'generic/platform=iOS' \
    -archivePath "$out/SecureCardWallet.xcarchive" "${auth[@]}"
  # ExportOptions.plist has destination=upload, so this sends the build to App Store Connect.
  xcodebuild -exportArchive \
    -archivePath "$out/SecureCardWallet.xcarchive" \
    -exportOptionsPlist ExportOptions.plist \
    -exportPath "$out/export" "${auth[@]}"
  echo "Uploaded. It shows in TestFlight after Apple finishes processing (usually 5 to 30 minutes)."
}

case "${1:-}" in
  android) android ;;
  ios)     ios ;;
  *) echo "Usage: $0 android|ios" >&2; exit 2 ;;
esac
