#!/usr/bin/env bash
# Release checks for Secure Card Wallet, run on the Mac before every major release
# (see RELEASE-CHECKS.md). Free tools only; nothing runs on GitHub Actions.
#
#   scripts/check.sh            all checks
#   scripts/check.sh secrets    gitleaks secret scan
#   scripts/check.sh lint       SwiftLint + Android Lint
#   scripts/check.sh a11y       Apple accessibility audit on the main screens (simulator)
#   scripts/check.sh hook       install a pre-commit hook that blocks commits with secrets
#
# Needs: brew install gitleaks swiftlint xcodegen; JDK 17 for Android.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SIM="${SCW_SIM:-iPhone 17}"
what="${1:-all}"
fail=0

step() { printf '\n== %s ==\n' "$1"; }

secrets() {
  step "Secret scan (gitleaks)"
  # Whole git history, then changes not committed yet. (Not a plain folder scan: the
  # Mac folder holds ignored secret files on purpose, such as keystore.properties.)
  gitleaks git --no-banner --redact --config "$ROOT/.gitleaks.toml" "$ROOT" || fail=1
  gitleaks git --no-banner --redact --pre-commit --config "$ROOT/.gitleaks.toml" "$ROOT" || fail=1
}

hook() {
  # One-time: block any commit that contains a secret.
  printf '#!/bin/sh\nexec gitleaks git --no-banner --redact --pre-commit --staged --config "$(git rev-parse --show-toplevel)/.gitleaks.toml"\n' > "$ROOT/.git/hooks/pre-commit"
  chmod +x "$ROOT/.git/hooks/pre-commit"; echo "Installed the gitleaks pre-commit hook."
}

lint() {
  step "SwiftLint"
  pushd "$ROOT/iOS" >/dev/null
  if [ ! -f .swiftlint-baseline.json ]; then
    echo "First run: saving today's findings as the baseline (commit iOS/.swiftlint-baseline.json)."
    swiftlint lint --quiet --write-baseline .swiftlint-baseline.json || true
  fi
  swiftlint lint --quiet --strict --baseline .swiftlint-baseline.json || fail=1
  popd >/dev/null

  step "Android Lint"
  pushd "$ROOT/Android" >/dev/null
  if [ ! -f app/lint-baseline.xml ]; then
    echo "First run: Lint saves today's findings as app/lint-baseline.xml (commit it) and stops once."
    ./gradlew -q :app:lintRelease || true
  fi
  ./gradlew -q :app:lintRelease || { fail=1; echo "Report: Android/app/build/reports/lint-results-release.html"; }
  popd >/dev/null
}

a11y() {
  step "Accessibility audit (iOS simulator: $SIM)"
  pushd "$ROOT/iOS" >/dev/null
  xcodegen generate --quiet
  TEST_RUNNER_SCW_A11Y_AUDIT=1 xcodebuild test -quiet -project SecureCardWallet.xcodeproj -scheme SecureCardWallet \
    -destination "platform=iOS Simulator,name=$SIM" \
    -only-testing:SecureCardWalletUITests/AccessibilityAuditTests || fail=1
  popd >/dev/null
  echo "Android: open the QA build with Google's Accessibility Scanner app, and read the"
  echo "accessibility section of the Play pre-launch report (RELEASE-CHECKS.md)."
}

case "$what" in
  secrets) secrets ;;
  lint) lint ;;
  a11y) a11y ;;
  hook) hook; exit 0 ;;
  all) secrets; lint; a11y ;;
  *) echo "usage: $0 [all|secrets|lint|a11y|hook]"; exit 2 ;;
esac

if [ "$fail" -ne 0 ]; then echo; echo "CHECKS FAILED"; exit 1; fi
echo; echo "All checks passed."
