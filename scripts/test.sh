#!/usr/bin/env bash
# One command to test the whole app, the same way CI does.
#
#   scripts/test.sh            Android everywhere, plus iOS when run on a Mac
#   scripts/test.sh android    Android unit tests only
#   scripts/test.sh ios        iOS unit + UI tests (Mac only)
#   scripts/test.sh ios-unit   iOS unit tests only
#   scripts/test.sh ios-ui     iOS UI tests only
#
# Needs: JDK 17 for Android; Xcode + XcodeGen (brew install xcodegen) for iOS.
# No secrets are needed. Live Firebase tests stay off unless TEST_RUNNER_SCW_LIVE=1.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
what="${1:-all}"

android() {
  echo "==> Android unit tests"
  (cd "$ROOT/Android" && ./gradlew --no-daemon testDebugUnitTest)
}

ios_project() {
  cd "$ROOT/iOS"
  xcodegen generate --quiet
  # Use the committed package versions, if there are any, so builds repeat exactly.
  if [ -f Package.resolved ]; then
    dest=SecureCardWallet.xcodeproj/project.xcworkspace/xcshareddata/swiftpm
    mkdir -p "$dest" && cp Package.resolved "$dest/Package.resolved"
  fi
}

ios_simulator() {
  # Newest iPhone simulator on this machine, so a new Xcode needs no edit here.
  xcrun simctl list devices available -j | python3 -c '
import json, sys
d = json.load(sys.stdin)["devices"]
ios = sorted((k for k in d if "iOS" in k), key=lambda k: [int(x) for x in k.split("iOS-")[-1].split("-")])
for rt in reversed(ios):
    for dev in d[rt]:
        if dev["name"].startswith("iPhone"):
            print(dev["udid"]); sys.exit()
sys.exit("No iPhone simulator found. Install one in Xcode > Settings > Components.")
'
}

ios() {
  local only=()
  case "${1:-}" in
    unit) only=(-only-testing:SecureCardWalletTests) ;;
    ui)   only=(-only-testing:SecureCardWalletUITests) ;;
  esac
  [ "$(uname)" = Darwin ] || { echo "iOS tests need a Mac; skipping."; return 0; }
  echo "==> iOS tests ${1:-all}"
  ios_project
  local udid; udid="$(ios_simulator)"
  local results="${RESULTS_DIR:-$ROOT/build/test-results}"
  mkdir -p "$results"
  local bundle="$results/ios-${1:-all}.xcresult"
  rm -rf "$bundle"
  set -o pipefail
  xcodebuild test \
    -project SecureCardWallet.xcodeproj \
    -scheme SecureCardWallet \
    -destination "id=$udid" \
    ${only[@]+"${only[@]}"} \
    -resultBundlePath "$bundle" \
    DEVELOPMENT_TEAM= CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- \
    | tee "$results/xcodebuild-${1:-all}.log" | grep -E '(Test Case .*(passed|failed)|error:|\*\* TEST)'
  # First run after a Google Sign-In bump: save the exact package versions so they can be committed.
  local resolved=SecureCardWallet.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
  if [ ! -f Package.resolved ] && [ -f "$resolved" ]; then
    cp "$resolved" Package.resolved
    echo "Saved iOS/Package.resolved. Commit it to lock the iOS package versions."
  fi
}

case "$what" in
  android)  android ;;
  ios)      ios ;;
  ios-unit) ios unit ;;
  ios-ui)   ios ui ;;
  all)      android; ios ;;
  *) echo "Usage: $0 [all|android|ios|ios-unit|ios-ui]" >&2; exit 2 ;;
esac
echo "==> All requested tests passed"
