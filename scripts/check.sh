#!/usr/bin/env bash
# Release checks for Secure Card Wallet (see RELEASE-CHECKS.md). Free tools only.
# GitHub runs the secrets and libraries checks by itself on every change (.github/workflows/security.yml).
#
#   scripts/check.sh            all checks
#   scripts/check.sh secrets    gitleaks secret scan
#   scripts/check.sh libraries  known holes in the libraries the apps ship with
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
  # GitHub's logs are public, so there it only says that it found something. Run it on a computer to see where.
  local show=--verbose; [ -z "${GITHUB_ACTIONS:-}" ] || show=--no-color
  # This branch's whole history, its files as they are now (a merge can add text that the history scan skips), then
  # changes not committed yet. (Not a plain folder scan: a computer that signs releases holds ignored secret files on
  # purpose, such as keystore.properties.)
  gitleaks git --no-banner --redact $show --config "$ROOT/.gitleaks.toml" --log-opts="--full-history HEAD" "$ROOT" || fail=1
  local files; files="$(mktemp -d)"
  git -C "$ROOT" archive HEAD | tar -x -C "$files"
  gitleaks dir --no-banner --redact $show --config "$ROOT/.gitleaks.toml" "$files" || fail=1
  rm -rf "$files"
  gitleaks git --no-banner --redact $show --pre-commit --config "$ROOT/.gitleaks.toml" "$ROOT" || fail=1
}

libraries() {
  step "Known holes in libraries (osv.dev)"
  python3 "$ROOT/scripts/library-scan.py" test && python3 "$ROOT/scripts/library-scan.py" || fail=1
}

hook() {
  # One-time: block any commit that contains a secret.
  printf '#!/bin/sh\nexec gitleaks git --no-banner --redact --pre-commit --staged --config "$(git rev-parse --show-toplevel)/.gitleaks.toml"\n' > "$ROOT/.git/hooks/pre-commit"
  chmod +x "$ROOT/.git/hooks/pre-commit"; echo "Installed the gitleaks pre-commit hook."
}

# On a machine without SwiftLint but with Docker (GitHub's Linux ones), its own image, pinned to one version.
command -v swiftlint >/dev/null || ! command -v docker >/dev/null || swiftlint() { docker run --rm -v "$ROOT:$ROOT" -w "$PWD" ghcr.io/realm/swiftlint:0.60.0 swiftlint "$@"; }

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
  libraries) libraries ;;
  lint) lint ;;
  a11y) a11y ;;
  hook) hook; exit 0 ;;
  all) secrets; libraries; lint; a11y ;;
  *) echo "usage: $0 [all|secrets|libraries|lint|a11y|hook]"; exit 2 ;;
esac

if [ "$fail" -ne 0 ]; then echo; echo "CHECKS FAILED"; exit 1; fi
echo; echo "All checks passed."
