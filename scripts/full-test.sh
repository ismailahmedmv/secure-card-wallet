#!/usr/bin/env bash
# The full test before a release (RELEASE-CHECKS.md). It uses the app like a person would, with made-up cards and a
# stand-in for the internet, so it never reaches the live service. GitHub runs all of it: Actions, Tests, Run workflow, "full".
#
#   scripts/full-test.sh screens         every screen, button and setting, random taps, and a wallet of 2,000 items
#   scripts/full-test.sh pictures        pictures of every screen in every style, checked for cut-off or crowded text
#   scripts/full-test.sh one-test <name>  only these of the two above, after a fix: '*SpeedTest' '*WholeAppTest.randomTaps'
#   scripts/full-test.sh server          two devices and two people, with the real server rules on a local emulator
#   scripts/full-test.sh android         the real Android app on a running emulator: every screen, turning, accessibility, random taps
#   scripts/full-test.sh android-update  the live Android version, filled with cards, then updated to this one
#   scripts/full-test.sh windows-update  the Windows version people have now, filled with cards, then opened by this one (on Windows)
#   scripts/full-test.sh ios-pictures    pictures of every iPhone screen in every style ("ipad-pictures" for the iPad).
#                                        "-light" or "-dark" at the end does only Glass Light or Glass Dark
#   scripts/full-test.sh ios             every iPhone button and setting, locking and random taps
#   scripts/full-test.sh ios-update      the iPhone version people have now, filled with cards, then updated to this one
#   scripts/full-test.sh ios-server      two iPhones and another person, with the real server rules on a local emulator
#   scripts/full-test.sh checks          SwiftLint and Android Lint
#   scripts/full-test.sh show <folder> [group]  compares pictures with the ones already looked at (scripts/pictures-seen.json),
#                                        and prints the new and changed ones as text, for a computer that can only read the log
#
# Needs: JDK 21 (screens, pictures, server, ios-server), Node (server, ios-server), JDK 17 and a running Android
# emulator (android...), a Mac with Xcode and XcodeGen (ios..., ipad...).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP=com.picad.securecardwallet
OLD_ANDROID="${OLD_ANDROID:-5278fe2d51c4404159a4bd06d2fc86b73bd828a4}"   # what the Play Store has now. Change it after each release.
OLD_IOS="${OLD_IOS:-2109e6f697d9f95f103ae3cc183fd1c443b0e0e2}"   # what testers have now (1.1.0 build 4). Change it after each release.
OLD_WINDOWS="${OLD_WINDOWS:-e8c0755ea2928dec68a80af5357406a9860129e2}"   # the newest signed copy. Change it after each one that is given out.
RESULTS="$ROOT/build/full-test"
mkdir -p "$RESULTS"

desktop() { (cd "$ROOT/Windows" && ./gradlew --no-daemon --console=plain test -PfullTest "$@"); }

# Runs tests on the emulator. "am instrument" reports a failure only in its text.
on_phone() {
  adb shell am instrument -w -r -e class "$1" "$APP.test/androidx.test.runner.AndroidJUnitRunner" | tee "$RESULTS/instrument.txt" \
    | grep -E '^(INSTRUMENTATION_STATUS: (test|stack)=|INSTRUMENTATION_STATUS_CODE: -|OK|FAILURES|Tests run|Process crashed|INSTRUMENTATION_FAILED|There w|ERROR |[0-9]+\) |java\.|kotlin\.|androidx\.|	at com\.picad)' | uniq | tail -150 || true
  grep -q '^OK (' "$RESULTS/instrument.txt" && return 0
  # A test whose app stopped has no stack of its own. Say what Android knows about it.
  grep -E '^INSTRUMENTATION_(RESULT|CODE|FAILED|ABORTED)' "$RESULTS/instrument.txt" | head -5 || true
  adb logcat -d -s RandomTaps:E | tail -60 || true
  adb logcat -d -b crash | tail -40 || true
  adb logcat -d -b events | grep -E 'am_(crash|anr|kill|proc_died|low_memory)|wm_(finish|destroy|new_intent|relaunch)[a-z_]*' | grep -E "$APP|low_memory" | tail -25 || true
  return 1
}
build_android() { (cd "$ROOT/Android" && ./gradlew --no-daemon --console=plain -q assembleDebug assembleDebugAndroidTest); }
new_apk() { echo "$ROOT/Android/app/build/outputs/apk/debug/app-debug.apk"; }
new_tests() { echo "$ROOT/Android/app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk"; }

android() {
  local failed=0 t
  adb uninstall $APP >/dev/null 2>&1 || true
  adb install -r "$(new_apk)" >/dev/null; adb install -r "$(new_tests)" >/dev/null
  # Android 13 and newer ask before an app may show the card reminder. No test can tap on that question, so the answer is given here.
  adb shell pm grant $APP android.permission.POST_NOTIFICATIONS 2>/dev/null || true
  # Each in its own process, so that one failure can't spoil the next.
  local only="${ONLY:-}"; only="${only#android:}"
  for t in ${only:-everyScreenButtonAndSetting wrongPinsHaveToWait turningThePhoneKeepsYourWork aQuickReturnNeedsNoPin screensPassTheAccessibilityChecks randomTaps}; do
    echo "==> $t"; on_phone "$APP.AppTest#$t" || { failed=1; echo "FAILED: $t"; }
  done
  [ -z "$only" ] || return $failed
  echo "==> very large text"
  adb shell settings put system font_scale 2.0
  on_phone "$APP.AppTest#everyScreenButtonAndSetting" || { failed=1; echo "FAILED: very large text"; }
  adb shell settings put system font_scale 1.0
  rm -rf "$RESULTS/android-pictures"; adb pull "/sdcard/Android/data/$APP/files/pictures" "$RESULTS/android-pictures" >/dev/null || true
  cat "$RESULTS/android-pictures/accessibility.txt" 2>/dev/null || true
  # Android's own random taps, on the first screen and the lock screen. They also press the phone's buttons.
  adb logcat -c || true
  adb shell monkey -p $APP -s 20261227 --throttle 30 --pct-syskeys 0 --pct-appswitch 0 3000 | tail -3
  if adb logcat -d -b crash | grep -A15 "Process: $APP"; then failed=1; echo "FAILED: crashed"; fi
  return $failed
}

android_update() {
  local old; old="$(mktemp -d)"
  git -C "$ROOT" worktree add --detach "$old" "$OLD_ANDROID" >/dev/null
  mkdir -p "$old/Android/app/src/androidTest/java/fill"; cp "$ROOT/Android/update-test/FillOldVersion.kt" "$old/Android/app/src/androidTest/java/fill/"
  cat >> "$old/Android/app/build.gradle.kts" <<'GRADLE'
android { defaultConfig { testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner" } }
dependencies { androidTestImplementation("androidx.test:runner:1.6.2"); androidTestImplementation("junit:junit:4.13.2") }
GRADLE
  (cd "$old/Android" && ./gradlew --no-daemon --console=plain -q assembleDebug assembleDebugAndroidTest)
  adb uninstall $APP >/dev/null 2>&1 || true
  adb install -r "$old/Android/app/build/outputs/apk/debug/app-debug.apk" >/dev/null; adb install -r "$old/Android/app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk" >/dev/null
  echo "==> fill the old version"; on_phone "$APP.FillOldVersion"
  adb install -r "$(new_apk)" >/dev/null; adb install -r "$(new_tests)" >/dev/null   # -r keeps the data, like an update from the store
  git -C "$ROOT" worktree remove --force "$old"
  echo "==> open the new version"; on_phone "$APP.AfterUpdateTest"
}

windows_update() {
  local old; old="$(mktemp -d)/old"
  SCW_UPDATE_FOLDER="$(mktemp -d)/Secure Card Wallet"; export SCW_UPDATE_FOLDER
  git -C "$ROOT" worktree add --detach "$old" "$OLD_WINDOWS" >/dev/null
  cp "$ROOT/Windows/update-test/FillOldVersion.kt" "$old/Windows/src/test/kotlin/com/picad/securecardwallet/"
  echo "==> fill the old version"; (cd "$old/Windows" && ./gradlew --no-daemon --console=plain test --tests '*FillOldVersion')
  echo "==> open the new version"; desktop --tests '*AfterUpdateTest'
  git -C "$ROOT" worktree remove --force "$old" || true
}

server() {
  local tools=firebase-tools@15.40.0   # the newest that runs on Java 21
  (cd "$ROOT/firebase" && npx --yes $tools emulators:exec --only firestore,auth --project demo-scw \
    "python3 rules_test.py && cd ../Windows && ./gradlew --no-daemon --console=plain test -PfullTest --tests '*TwoDevicesTest'")
}

# on_apple <iPhone|iPad> <folder with the project> <tests>...   Settings for the tests start with TEST_RUNNER_.
on_apple() {
  local device="$1" project="$2"; shift 2
  local only=() t; for t in "$@"; do only+=("-only-testing:$t"); done
  local log="$RESULTS/apple-${1//\//-}.log"
  (cd "$project/iOS" && xcodegen generate --quiet
    if [ -f Package.resolved ]; then mkdir -p SecureCardWallet.xcodeproj/project.xcworkspace/xcshareddata/swiftpm; cp Package.resolved SecureCardWallet.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/; fi
    # The iPad mini has the least room for text, and is the quickest one to draw on GitHub's slow Macs.
    simulator="$({ [ "$device" != iPad ] || "$ROOT/scripts/test.sh" simulator "iPad mini"; } 2>/dev/null || true)"
    [ -n "$simulator" ] || simulator="$("$ROOT/scripts/test.sh" simulator "$device")"
    build=(-project SecureCardWallet.xcodeproj -scheme SecureCardWallet -destination "id=$simulator" -derivedDataPath "$RESULTS/derived-$(basename "$project")" DEVELOPMENT_TEAM= CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=-)
    for _ in 1 2 3; do xcodebuild -resolvePackageDependencies "${build[@]}" && break; sleep 60; done   # a download can fail once
    xcodebuild build-for-testing "${build[@]}" && "$ROOT/scripts/test.sh" settle "$simulator" &&
    xcodebuild test-without-building "${build[@]}" "${only[@]}" -parallel-testing-enabled NO \
      -test-timeouts-enabled YES -default-test-execution-time-allowance 7200 -maximum-test-execution-time-allowance 7200 ${AGAIN:-}) 2>&1 | tee "$log" \
    | { grep --line-buffered -E "^Simulator is ready|^The Mac is still busy|Test Case.*(passed|failed|skipped)|^AUDIT SERIOUS" || true; } || { grep -E "error:|Test Case.*(passed|failed|skipped)|^AUDIT|Testing failed" "$log" | grep -vE "^AUDIT note.*(Contrast|Dynamic Type)" | sort -u | sed -n 1,300p; tail -30 "$log"; return 1; }
  grep -E "Test Case.*(passed|failed|skipped)|^AUDIT" "$log" | sort -u
  ! grep -q "Test Case.*skipped" "$log"
}
ui() { printf 'SecureCardWalletUITests/FullTest/%s\n' "$@"; }

apple_pictures() {
  export TEST_RUNNER_SCW_FULL_TEST=1 TEST_RUNNER_SCW_PICTURES="$RESULTS/$1-pictures"
  local tests=() mode
  for mode in Light Dark; do
    case "$2" in *-light) [ $mode = Light ] || continue ;; *-dark) [ $mode = Dark ] || continue ;; esac
    tests+=("testGlass$mode" "testGlass${mode}Large")
  done
  # A second try, because the simulator sometimes can't close the app on a busy computer. A real fault fails twice.
  # shellcheck disable=SC2046
  AGAIN="-retry-tests-on-failure -test-iterations 2" on_apple "$1" "$ROOT" $(ui "${tests[@]}")
  if grep -h "^AUDIT SERIOUS" "$RESULTS"/apple-*.log | sort -u | grep .; then echo "FAILED: text is cut off, or VoiceOver can't name something"; return 1; fi
}
ios() {
  export TEST_RUNNER_SCW_FULL_TEST=1 TEST_RUNNER_SCW_PICTURES="$RESULTS/iPhone-pictures"
  # shellcheck disable=SC2046
  AGAIN="-retry-tests-on-failure -test-iterations 2" on_apple iPhone "$ROOT" $(ui ${1:-testCards testCardTurns testNotesAndSearch testSettings testLocksWithASheetOpen testAQuickReturnNeedsNoPIN testRandomTaps})
}
ios_update() {
  local old; old="$(mktemp -d)/old"
  git -C "$ROOT" worktree add --detach "$old" "$OLD_IOS" >/dev/null
  cp "$ROOT/iOS/update-test/FillOldVersion.swift" "$old/iOS/SecureCardWalletTests/"
  echo "==> fill the old version"; on_apple iPhone "$old" SecureCardWalletTests/FillOldVersion
  echo "==> open the new version"; TEST_RUNNER_SCW_AFTER_UPDATE=1 on_apple iPhone "$ROOT" SecureCardWalletTests/AfterUpdateTests
  git -C "$ROOT" worktree remove --force "$old"
}
ios_server() {
  (cd "$ROOT/firebase" && npx --yes firebase-tools@15.40.0 emulators:exec --only firestore --project demo-scw "../scripts/full-test.sh ios-with-server")
}

part="${1:-}"
case "${part#apple:}" in
  screens)  desktop --tests '*WholeAppTest' --tests '*SpeedTest' ;;
  pictures) desktop --tests '*PictureTest' ;;
  one-test) shift; [ "$*" != checks ] || exec "$0" checks; [ $# -gt 0 ] || { echo 'Name a test, such as "*SpeedTest"'; exit 2; }; a=(); for t in "$@"; do a+=(--tests "$t"); done; desktop "${a[@]}" ;;
  server)   server ;;
  windows-update) windows_update ;;
  android-build) build_android ;;
  android)  android ;;
  android-update) android_update ;;
  ios-pictures*)  apple_pictures iPhone "$part" ;;
  ipad-pictures*) apple_pictures iPad "$part" ;;
  ios)      ios ;;
  ios-test*) ios "${part#*ios-}" ;;   # one of them, after a fix
  ios-update) ios_update ;;
  ios-server) ios_server ;;
  ios-with-server) TEST_RUNNER_SCW_EMULATOR="$FIRESTORE_EMULATOR_HOST" on_apple iPhone "$ROOT" SecureCardWalletTests/TwoDevicesTests ;;
  checks)   "$ROOT/scripts/check.sh" lint ;;
  show)     shift; python3 "$ROOT/scripts/show-pictures.py" "$@" ;;
  *) sed -n '2,23p' "$0"; exit 2 ;;
esac
