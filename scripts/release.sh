#!/usr/bin/env bash
# One command to build store-ready release files.
#
#   scripts/release.sh android   Signed Play bundle (.aab) in Android/app/build/outputs/bundle/release/
#   scripts/release.sh ios       Archive and upload to App Store Connect (TestFlight). Mac only.
#
# The TestFlight workflow on GitHub uses these two instead, so that the step that has the Apple key runs no other code:
#   scripts/release.sh ios-archive   Release archive for iPhone and iPad, without any Apple key.
#   scripts/release.sh ios-upload    Sign that archive with Apple's cloud certificate, check it and upload it.
#
# The Google Play testing workflow does the same in two steps, then uploads with scripts/play-upload.py:
#   scripts/release.sh android-bundle   Debug app and release bundle, without the upload key.
#   scripts/release.sh android-sign     Sign that bundle with the upload key.
#
# Start a whole release on GitHub: tests, signing, and uploads to our own testers (see RELEASE-CHECKS.md, "How to release"):
#   scripts/release.sh start 1.2.0 [all|android|apple|windows]
#   FULL_TEST=true scripts/release.sh start 1.2.0   the same, then the full test. For a version that should go to the stores
#   scripts/release.sh full-test test-android-1.2.0-38000 "android windows"   only the full test, of a build that testers have
#   scripts/release.sh dry-run 1.2.0 [all|android|apple|windows]   the same, without uploading anything
#
# APP_VERSION and BUILD_NUMBER set what people see, for example 1.2.0 (1). The Release workflow counts the builds of each
# version. VERSION_CODE is Google Play's own number. Without it: the minutes since 1 December 2026, which is higher than
# every earlier one. Nothing here submits for review or releases to users.
#
# Needs, kept out of git:
#   Android: Android/keystore.properties and the upload keystore it points to.
#   iOS:     an App Store Connect API key. Defaults match the Mac setup:
#            ~/.appstoreconnect/private_keys/AuthKey_<ID>.p8 and ~/.appstoreconnect/key_info.env
#            (that file sets ASC_KEY_ID and ASC_ISSUER_ID).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"

start() {   # start <true|false for a dry run> <version> [platforms]
  gh api -X POST repos/ismailahmedmv/secure-card-wallet/actions/workflows/release.yml/dispatches \
    -f ref=main -f "inputs[version]=${2:?Which version? For example 1.2.0}" -f "inputs[platforms]=${3:-all}" -f "inputs[dry_run]=$1" -f "inputs[full_test]=${FULL_TEST:-false}"
  echo "Started. Follow it at https://github.com/ismailahmedmv/secure-card-wallet/actions/workflows/release.yml"
}

full_test() {   # full_test <tag> <platforms>
  gh api -X POST repos/ismailahmedmv/secure-card-wallet/actions/workflows/release-test.yml/dispatches \
    -f "ref=${1:?Which build? Its tag, for example test-android-1.2.0-38000}" -f "inputs[platforms]=${2:-android apple windows}"
  echo "Started. Follow it at https://github.com/ismailahmedmv/secure-card-wallet/actions/workflows/release-test.yml"
}

number_for_google() {
  export VERSION_CODE="${VERSION_CODE:-$(python3 -I "$ROOT/scripts/release-steps.py" version-code)}"
}

# same <what> <found> <wanted>: stops unless they are the same. Nothing wanted is always fine.
same() {
  [ -z "$3" ] || [ "$2" = "$3" ] || { echo "The $1 in the app is '$2' instead of '$3'." >&2; exit 1; }
  echo "$1: $2"
}

android() {
  [ -f "$ROOT/Android/keystore.properties" ] || { echo "Missing Android/keystore.properties (see README)." >&2; exit 1; }
  number_for_google
  (cd "$ROOT/Android" && ./gradlew --no-daemon clean testDebugUnitTest bundleRelease)
  ls -l "$ROOT"/Android/app/build/outputs/bundle/release/*.aab
  echo "Upload this .aab to Play (internal testing first)."
}

android_bundle() {
  [ ! -f "$ROOT/Android/keystore.properties" ] || { echo "This makes an unsigned bundle. Use 'android' where the upload key is." >&2; exit 1; }
  number_for_google
  (cd "$ROOT/Android" && ./gradlew --no-daemon assembleDebug bundleRelease)
  local manifest
  manifest="$(find "$ROOT/Android/app/build/intermediates/merged_manifests/release" -name AndroidManifest.xml | head -1)"
  same version "$(sed -n 's/.*android:versionName="\([^"]*\)".*/\1/p' "$manifest")" "${APP_VERSION:-}"
  same "Google Play number" "$(sed -n 's/.*android:versionCode="\([^"]*\)".*/\1/p' "$manifest")" "$VERSION_CODE"
  local out="$ROOT/build/android-release"
  rm -rf "$out" && mkdir -p "$out"
  cp "$ROOT/Android/app/build/outputs/bundle/release/app-release.aab" "$out/"
  ls -l "$out/app-release.aab"
}

# Needs ANDROID_KEYSTORE_BASE64, ANDROID_KEYSTORE_PASSWORD, ANDROID_KEY_ALIAS and ANDROID_KEY_PASSWORD.
android_sign() {
  local name bundle="$ROOT/build/android-release/app-release.aab"
  for name in ANDROID_KEYSTORE_BASE64 ANDROID_KEYSTORE_PASSWORD ANDROID_KEY_ALIAS ANDROID_KEY_PASSWORD; do
    [ -n "${!name:-}" ] || { echo "$name is empty. Add it to the play-testing environment (see MAINTENANCE.md)." >&2; exit 1; }
  done
  key_dir="$(mktemp -d)"   # not local: the trap runs after this function has ended
  trap 'rm -rf "$key_dir"' EXIT
  (umask 077 && printf '%s' "$ANDROID_KEYSTORE_BASE64" | base64 --decode > "$key_dir/upload.jks")
  unset ANDROID_KEYSTORE_BASE64
  # The passwords are read from the environment, so they don't show in the list of running programs.
  jarsigner -keystore "$key_dir/upload.jks" -storepass:env ANDROID_KEYSTORE_PASSWORD -keypass:env ANDROID_KEY_PASSWORD \
    "$bundle" "$ANDROID_KEY_ALIAS" > /dev/null \
    || { echo "Couldn't sign. Check the key file, its password, the alias and the key password." >&2; exit 1; }
  # jarsigner -verify also passes unsigned files, so look for its answer.
  jarsigner -verify "$bundle" | grep '^jar verified' > /dev/null || { echo "The bundle isn't signed properly." >&2; exit 1; }
  echo "Signed."
}

ios() {
  [ "$(uname)" = Darwin ] || { echo "iOS releases need a Mac." >&2; exit 1; }
  # Within a version, Apple only takes a higher number than the last one, so a wrong one can't be taken back.
  : "${APP_VERSION:?Set APP_VERSION, for example 1.2.0}"
  : "${BUILD_NUMBER:?Set BUILD_NUMBER: one more than the last build of this version in TestFlight, or 1}"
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
    -archivePath "$out/SecureCardWallet.xcarchive" \
    MARKETING_VERSION="$APP_VERSION" CURRENT_PROJECT_VERSION="$BUILD_NUMBER" "${auth[@]}"
  # ExportOptions.plist has destination=upload, so this sends the build to App Store Connect.
  xcodebuild -exportArchive \
    -archivePath "$out/SecureCardWallet.xcarchive" \
    -exportOptionsPlist ExportOptions.plist \
    -exportPath "$out/export" "${auth[@]}"
  echo "Uploaded. It shows in TestFlight after Apple finishes processing (usually 5 to 30 minutes)."
}

# Writes the Firebase config if it isn't there. Both values are public: they are in this repository and in every copy of the app.
firebase_config() {
  local plist="$ROOT/iOS/SecureCardWallet/GoogleService-Info.plist" api client
  [ -f "$plist" ] && return
  api="$(sed -n 's/^const val FIREBASE_API_KEY = "\(.*\)"$/\1/p' "$ROOT/shared/src/com/picad/securecardwallet/Account.kt")"
  client="$(plutil -extract GIDClientID raw "$ROOT/iOS/SecureCardWallet/Info.plist")"
  [ -n "$api" ] && [ -n "$client" ] || { echo "Couldn't find the public Firebase values." >&2; exit 1; }
  plutil -create xml1 "$plist"
  plutil -insert API_KEY -string "$api" "$plist"
  plutil -insert CLIENT_ID -string "$client" "$plist"
}

ios_archive() {
  [ "$(uname)" = Darwin ] || { echo "iOS releases need a Mac." >&2; exit 1; }
  firebase_config
  cd "$ROOT/iOS"
  xcodegen generate --quiet
  if [ -f Package.resolved ]; then
    local packages=SecureCardWallet.xcodeproj/project.xcworkspace/xcshareddata/swiftpm
    mkdir -p "$packages" && cp Package.resolved "$packages/"
  fi
  local out="$ROOT/build/ios-release"
  rm -rf "$out" && mkdir -p "$out"
  # Signing here would make a new development certificate on every new machine, and Apple limits how many there can be.
  xcodebuild archive \
    -project SecureCardWallet.xcodeproj -scheme SecureCardWallet \
    -configuration Release -destination 'generic/platform=iOS' \
    -archivePath "$out/SecureCardWallet.xcarchive" \
    ${APP_VERSION:+MARKETING_VERSION="$APP_VERSION"} ${BUILD_NUMBER:+CURRENT_PROJECT_VERSION="$BUILD_NUMBER"} \
    CODE_SIGNING_ALLOWED=NO \
    | tee "$out/archive.log" | grep -E '(error:|\*\* ARCHIVE)'
  # A placeholder signature carries the app's permissions (iCloud, Sign in with Apple, NFC) to the real signing.
  local app="$out/SecureCardWallet.xcarchive/Products/Applications/SecureCardWallet.app" framework
  for framework in "$app"/Frameworks/*; do
    [ -e "$framework" ] && codesign --force --sign - "$framework"
  done
  codesign --force --sign - --entitlements SecureCardWallet/SecureCardWallet.entitlements --generate-entitlement-der "$app"
  codesign --verify --deep --strict "$app"
  local key
  same version "$(plutil -extract CFBundleShortVersionString raw "$app/Info.plist")" "${APP_VERSION:-}"
  same "build number" "$(plutil -extract CFBundleVersion raw "$app/Info.plist")" "${BUILD_NUMBER:-}"
  for key in DTSDKName MinimumOSVersion; do
    echo "$key: $(plutil -extract "$key" raw "$app/Info.plist")"
  done
  tar -czf "$out/SecureCardWallet.xcarchive.tar.gz" -C "$out" SecureCardWallet.xcarchive
}

# Needs ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_P8 (the text of the .p8 file). The key must have the Admin role.
ios_upload() {
  [ "$(uname)" = Darwin ] || { echo "iOS releases need a Mac." >&2; exit 1; }
  local name out="$ROOT/build/ios-release"
  for name in ASC_KEY_ID ASC_ISSUER_ID ASC_KEY_P8; do
    [ -n "${!name:-}" ] || { echo "$name is empty. Add it to the testflight environment (see MAINTENANCE.md)." >&2; exit 1; }
  done
  [ -d "$out/SecureCardWallet.xcarchive" ] || tar -xzf "$out/SecureCardWallet.xcarchive.tar.gz" -C "$out"

  key_dir="$(mktemp -d)"   # not local: the trap runs after this function has ended
  trap 'rm -rf "$key_dir"' EXIT
  local key="$key_dir/AuthKey_$ASC_KEY_ID.p8"
  (umask 077 && printf '%s\n' "$ASC_KEY_P8" > "$key")
  unset ASC_KEY_P8

  # Export only, so the signed app can be checked before anything is sent.
  cp "$ROOT/iOS/ExportOptions.plist" "$out/ExportOptions.plist"
  plutil -replace destination -string export "$out/ExportOptions.plist"
  rm -rf "$out/export"
  xcodebuild -exportArchive \
    -archivePath "$out/SecureCardWallet.xcarchive" \
    -exportOptionsPlist "$out/ExportOptions.plist" \
    -exportPath "$out/export" \
    -allowProvisioningUpdates \
    -authenticationKeyPath "$key" \
    -authenticationKeyID "$ASC_KEY_ID" \
    -authenticationKeyIssuerID "$ASC_ISSUER_ID"

  local ipa="$out/export/SecureCardWallet.ipa" permission
  rm -rf "$out/check" && mkdir "$out/check"
  unzip -q "$ipa" -d "$out/check"
  codesign --verify --deep --strict "$out/check/Payload/SecureCardWallet.app"
  codesign -d --entitlements - --xml "$out/check/Payload/SecureCardWallet.app" > "$out/check/signed.plist" 2>/dev/null
  for permission in com.apple.developer.applesignin com.apple.developer.icloud-container-identifiers \
                    com.apple.developer.ubiquity-container-identifiers com.apple.developer.icloud-services \
                    com.apple.developer.nfc.readersession.formats; do
    grep -q "<key>$permission</key>" "$out/check/signed.plist" || { echo "The signed app lost $permission. Nothing was uploaded." >&2; exit 1; }
  done

  local build
  build="$(plutil -extract CFBundleVersion raw "$out/check/Payload/SecureCardWallet.app/Info.plist")"
  if [ "${DRY_RUN:-}" = true ]; then
    echo "Dry run: build $build is signed and checked. Nothing was uploaded."
    return
  fi
  if ! API_PRIVATE_KEYS_DIR="$key_dir" xcrun altool --upload-app -f "$ipa" --platform ios \
    --api-key "$ASC_KEY_ID" --api-issuer "$ASC_ISSUER_ID" 2>&1 | tee "$out/upload.log"; then
    # Started again after an upload that did arrive: Apple says that its newest build is this one. It can't be another
    # commit's build, because the workflow keeps each number for one commit before it uploads.
    grep -qE "previously uploaded version: [^0-9]*$build([^0-9.]|\$)" "$out/upload.log" || exit 1
    echo "Apple already has build $build."
  fi
  [ -z "${GITHUB_OUTPUT:-}" ] || echo "uploaded=true" >> "$GITHUB_OUTPUT"
  echo "Uploaded. It shows in TestFlight after Apple finishes processing (usually 5 to 30 minutes)."
}

case "${1:-}" in
  android)     android ;;
  android-bundle) android_bundle ;;
  android-sign) android_sign ;;
  ios)         ios ;;
  ios-archive) ios_archive ;;
  ios-upload)  ios_upload ;;
  start)       start false "${@:2}" ;;
  dry-run)     start true "${@:2}" ;;
  full-test)   full_test "${@:2}" ;;
  *) echo "Usage: $0 start|dry-run|full-test|android|android-bundle|android-sign|ios|ios-archive|ios-upload" >&2; exit 2 ;;
esac
