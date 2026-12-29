#!/usr/bin/env bash
# One command to test the whole app, the same way CI does.
#
#   scripts/test.sh            Android everywhere, plus iOS when run on a Mac
#   scripts/test.sh android    Android unit tests only
#   scripts/test.sh ios        iPhone unit + UI tests (Mac only)
#   scripts/test.sh ios-unit   iPhone unit tests only
#   scripts/test.sh ios-ui     iPhone UI tests only
#   scripts/test.sh ipad       iPad unit + layout tests (also ipad-unit, ipad-layout)
#   scripts/test.sh simulator iPhone   print the id of the simulator the tests use
#   scripts/test.sh settle <id>        start that simulator and wait until it is ready
#   scripts/test.sh mac        compile the app for Apple silicon Macs ("Designed for iPad")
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
  # Newest simulator of that kind ("iPhone" or "iPad") that this Xcode can use, so a new Xcode needs no edit here.
  # Skips systems made for a single model, such as iOS 27.1 for iPhone Duo, and systems newer than Xcode's SDK.
  xcrun simctl list devices available -j | python3 -c '
import json, re, sys
d = json.load(sys.stdin)["devices"]
version = lambda s: [int(x) for x in re.split("[.-]", s)][:2]
found = {k: re.search(r"\.iOS-(\d+(?:-\d+)*)$", k) for k in d}
found = {k: version(m.group(1)) for k, m in found.items() if m}
general = lambda k: all(any(dev["name"].startswith(kind) for dev in d[k]) for kind in ("iPhone", "iPad"))
ios = sorted((k for k in found if found[k] <= version(sys.argv[2]) and general(k)), key=found.get)
for rt in reversed(ios):
    for dev in d[rt]:
        if dev["name"].startswith(sys.argv[1]):
            print("Simulator:", dev["name"], rt.split(".")[-1], file=sys.stderr)
            print(dev["udid"]); sys.exit()
sys.exit("No " + sys.argv[1] + " simulator found. Install one in Xcode > Settings > Components.")
' "$1" "$(xcrun --sdk iphonesimulator --show-sdk-version)"
}

# Starts a simulator and waits until its first start is over. GitHub's Macs are overloaded for minutes after it,
# and a test that opens the app then can fail because the app takes more than a minute to start.
settle() {
  xcrun simctl bootstatus "$1" -b > /dev/null
  local limit=$((8 * $(sysctl -n hw.ncpu))) load _
  for _ in $(seq 100); do   # 25 minutes at most
    load="$(sysctl -n vm.loadavg | awk '{ print int($2) }')"
    [ "$load" -ge "$limit" ] || break
    sleep 15
  done
  if [ "$load" -lt "$limit" ]; then echo "Simulator is ready (load $load)."; return; fi
  echo "The Mac is still busy (load $load), so tests may fail because the app starts too slowly. Busiest programs:"
  ps -Aro %cpu=,comm= | sed -n 1,8p
}

# What each failed UI test did, with the time of every step.
failed_steps() {
  echo "==> Steps of the failed tests"
  awk '/^Test Case .* started/ { steps = "" } { steps = steps $0 "\n" } /^Test Case .* failed/ { printf "%s", steps }' "$1" | grep -E "^(Test Case| +t = )" | tail -150 || true
  # The reason, when tests couldn't start or the test app was restarted.
  grep -E -A3 "^(Testing failed|Failing tests):|Restarting after|exceeded execution time|: error: " "$1" | cut -c1-500 | head -40 || true
}

# ios_tests <iPhone|iPad> <unit|ui|layout|unit-layout|all>
ios_tests() {
  local device="$1" suite="$2" only=()
  case "$suite" in
    unit)   only=(-only-testing:SecureCardWalletTests) ;;
    ui)     only=(-only-testing:SecureCardWalletUITests) ;;
    layout) only=(-only-testing:SecureCardWalletUITests/AdaptiveLayoutTests) ;;
    # In one go, because a second build beside a running simulator is very slow on GitHub's Macs.
    unit-layout) only=(-only-testing:SecureCardWalletTests -only-testing:SecureCardWalletUITests/AdaptiveLayoutTests) ;;
  esac
  [ "$(uname)" = Darwin ] || { echo "iOS tests need a Mac; skipping."; return 0; }
  echo "==> $device tests: $suite"
  ios_project
  local udid; udid="$(ios_simulator "$device")"
  local results="${RESULTS_DIR:-$ROOT/build/test-results}"
  mkdir -p "$results"
  local bundle="$results/$device-$suite.xcresult"
  rm -rf "$bundle"
  set -o pipefail
  local build=(-project SecureCardWallet.xcodeproj -scheme SecureCardWallet -destination "id=$udid"
               DEVELOPMENT_TEAM= CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=-)
  xcodebuild build-for-testing "${build[@]}" \
    | tee "$results/xcodebuild-$device-$suite-build.log" | grep --line-buffered -E '(error:|\*\* TEST BUILD)'
  settle "$udid"
  xcodebuild test-without-building "${build[@]}" \
    ${only[@]+"${only[@]}"} \
    -resultBundlePath "$bundle" \
    | tee "$results/xcodebuild-$device-$suite.log" | grep --line-buffered -E '(Test Case .*(passed|failed)|error:|\*\* TEST)' \
    || { failed_steps "$results/xcodebuild-$device-$suite.log"; return 1; }
  # First run after a Google Sign-In bump: save the exact package versions so they can be committed.
  local resolved=SecureCardWallet.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
  if [ ! -f Package.resolved ] && [ -f "$resolved" ]; then
    cp "$resolved" Package.resolved
    echo "Saved iOS/Package.resolved. Commit it to lock the iOS package versions."
  fi
}

mac_build() {
  # The iPhone and iPad app runs on Apple silicon Macs as is. Signing is off, so this only proves that it compiles.
  # It builds the Release version, because the tests only compile the Debug one.
  [ "$(uname)" = Darwin ] || { echo "The Mac build needs a Mac; skipping."; return 0; }
  echo "==> Mac (Designed for iPad) build"
  ios_project
  local results="${RESULTS_DIR:-$ROOT/build/test-results}"
  mkdir -p "$results"
  xcodebuild build \
    -project SecureCardWallet.xcodeproj \
    -scheme SecureCardWallet \
    -configuration Release \
    -destination 'platform=macOS,arch=arm64,variant=Designed for iPad' \
    CODE_SIGNING_ALLOWED=NO \
    | tee "$results/xcodebuild-mac.log" | grep -E '(error:|\*\* BUILD)'
}

case "$what" in
  android)     android ;;
  ios)         ios_tests iPhone all ;;
  ios-unit)    ios_tests iPhone unit ;;
  ios-ui)      ios_tests iPhone ui ;;
  ipad)        ios_tests iPad unit-layout ;;
  ipad-unit)   ios_tests iPad unit ;;
  ipad-layout) ios_tests iPad layout ;;
  mac)         mac_build ;;
  simulator)   ios_simulator "${2:-iPhone}"; exit ;;
  settle)      settle "$2"; exit ;;
  all)         android; ios_tests iPhone all; ios_tests iPad unit-layout; mac_build ;;
  *) echo "Usage: $0 [all|android|ios|ios-unit|ios-ui|ipad|ipad-unit|ipad-layout|mac]" >&2; exit 2 ;;
esac
echo "==> All requested tests passed"
