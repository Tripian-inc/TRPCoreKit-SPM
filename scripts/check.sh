#!/usr/bin/env bash
# Runs the checks a change must pass before a pull request.
#
# Usage: scripts/check.sh [--fast]
#   (no flag)  Builds the Swift package and runs its tests on an iOS Simulator, as CI does.
#   --fast     Compiles the package and its test target without running tests or booting a simulator.
#
# Environment overrides:
#   CHECK_SIMULATOR_UDID       Simulator for the full run. Required unless CI=true, where the first iPhone
#                              on the newest iOS runtime is used.
#   CHECK_DERIVED_DATA_DIR     Defaults to .build/check/DerivedData.
#   CHECK_SOURCE_PACKAGES_DIR  Defaults to .build/check/SourcePackages.
#   CHECK_RESULT_BUNDLE_PATH   Must end in .xcresult; defaults to .build/check/TestResults.xcresult. Replaced on every run.
#   Relative CHECK_* paths resolve against the repo root, not the caller's working directory.
#
# The full xcodebuild log goes to .build/check/logs; stdout gets a short summary. Exits non-zero when a check fails.

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
CHECK_DIR="$REPO_ROOT/.build/check"
LOG_DIR="$CHECK_DIR/logs"
PACKAGE_WORKSPACE="$REPO_ROOT/.swiftpm/xcode/package.xcworkspace"
SCHEME="TRPCoreKit"
DERIVED_DATA_DIR="${CHECK_DERIVED_DATA_DIR:-$CHECK_DIR/DerivedData}"
SOURCE_PACKAGES_DIR="${CHECK_SOURCE_PACKAGES_DIR:-$CHECK_DIR/SourcePackages}"
RESULT_BUNDLE_PATH="${CHECK_RESULT_BUNDLE_PATH:-$CHECK_DIR/TestResults.xcresult}"
SUMMARY_LINE_LIMIT=40

usage() {
  echo "Usage: scripts/check.sh [--fast]" >&2
}

die() {
  echo "check: $*" >&2
  exit 2
}

require_package_workspace() {
  [[ -f "$PACKAGE_WORKSPACE/contents.xcworkspacedata" ]] \
    || die "package workspace not found at $PACKAGE_WORKSPACE"
}

newest_iphone_simulator() {
  xcrun simctl list devices available -j | python3 -c '
import json, sys
devices = json.load(sys.stdin)["devices"]
runtimes = sorted((r for r in devices if "iOS" in r), reverse=True)
print(next(d["udid"] for r in runtimes for d in devices[r] if d["name"].startswith("iPhone")))
'
}

running_on_ci() {
  [[ "${CI:-}" == "true" ]]
}

require_simulator_choice() {
  if [[ -z "${CHECK_SIMULATOR_UDID:-}" ]] && ! running_on_ci; then
    die "Set CHECK_SIMULATOR_UDID to the simulator this run may use."
  fi
}

simulator_udid() {
  if [[ -n "${CHECK_SIMULATOR_UDID:-}" ]]; then
    echo "$CHECK_SIMULATOR_UDID"
  else
    newest_iphone_simulator
  fi
}

reset_result_bundle() {
  [[ "$RESULT_BUNDLE_PATH" == *.xcresult ]] \
    || die "CHECK_RESULT_BUNDLE_PATH must end in .xcresult: $RESULT_BUNDLE_PATH"
  mkdir -p "$(dirname "$RESULT_BUNDLE_PATH")" || die "cannot create $(dirname "$RESULT_BUNDLE_PATH")"
  rm -rf "$RESULT_BUNDLE_PATH"
}

run_xcodebuild() {
  local log_file="$1"
  shift
  xcodebuild \
    -workspace "$PACKAGE_WORKSPACE" \
    -scheme "$SCHEME" \
    -derivedDataPath "$DERIVED_DATA_DIR" \
    -clonedSourcePackagesDirPath "$SOURCE_PACKAGES_DIR" \
    "$@" \
    </dev/null >"$log_file" 2>&1
}

build_for_testing() {
  run_xcodebuild "$1" \
    -destination "generic/platform=iOS Simulator" \
    build-for-testing
}

test_on_simulator() {
  local udid
  udid="$(simulator_udid)" || die "no available iPhone simulator found"
  [[ -n "$udid" ]] || die "no available iPhone simulator found"
  echo "Simulator: $udid"
  reset_result_bundle
  run_xcodebuild "$1" \
    -destination "id=$udid" \
    -testLanguage en \
    -testRegion US \
    -resultBundlePath "$RESULT_BUNDLE_PATH" \
    test
}

print_failure_lines() {
  grep -E "error:|failed|\*\* .* \*\*" "$1" \
    | awk '!seen[$0]++' \
    | head -n "$SUMMARY_LINE_LIMIT"
}

print_success_lines() {
  grep -E "Executed [0-9]+ tests?|Test run with [0-9]+ tests?|\*\* .* \*\*" "$1" \
    | awk '!seen[$0]++' \
    | tail -n 4
}

print_summary() {
  local name="$1" status="$2" log_file="$3" seconds="$4"
  if [[ "$status" -eq 0 ]]; then
    echo "PASSED: $name (${seconds}s)"
    print_success_lines "$log_file"
  else
    echo "FAILED: $name (${seconds}s, xcodebuild exit $status)"
    print_failure_lines "$log_file"
  fi
  echo "Log: $log_file"
}

run_check() {
  local name="$1" step="$2" log_file="$LOG_DIR/$2.log"
  local started=$SECONDS status
  echo "Running: $name"
  "$step" "$log_file"
  status=$?
  print_summary "$name" "$status" "$log_file" "$((SECONDS - started))"
  return "$status"
}

main() {
  local mode="full"
  case "${1:-}" in
    "") ;;
    --fast) mode="fast" ;;
    -h|--help) usage; exit 0 ;;
    *) usage; exit 2 ;;
  esac

  require_package_workspace
  mkdir -p "$LOG_DIR" || die "cannot create $LOG_DIR"
  cd "$REPO_ROOT" || die "cannot enter $REPO_ROOT"

  [[ "$mode" == "full" ]] && require_simulator_choice

  if [[ "$mode" == "fast" ]]; then
    run_check "build-for-testing (package and TRPCoreKitTests, iOS Simulator)" build_for_testing
  else
    run_check "test (package on iOS Simulator, en_US)" test_on_simulator
  fi
}

main "$@"
