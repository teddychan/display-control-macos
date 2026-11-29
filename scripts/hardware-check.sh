#!/usr/bin/env bash
# On-hardware check: darkens the default display twice, each time for at most a few seconds.
#
#   1. Dark for 3 seconds, then Light; the end state must match the start.
#   2. Dark, then the process kills itself with SIGKILL after a second (a crash), then restore
#      from the saved state the way the next launch does, and check the end state matches the
#      pre-dark state.
#
# Warns with a countdown first. The trap restores auto-brightness, brightness and gamma on every
# exit path (macOS also resets gamma when the darkening process dies).
#
# Run it from the repository root: ./scripts/hardware-check.sh
set -euo pipefail
if [[ ! -f Package.swift || ! -d Tests/DisplayControlTests ]]; then
  echo "error: run this from the repository root" >&2
  exit 1
fi

STATE_DIR="$(mktemp -d)"
export DISPLAY_CONTROL_STATE_DIR="$STATE_DIR"

FAILED=0
run_mode() {
  local output
  output="$(DISPLAY_CONTROL_HARDWARE="$1" swift test --skip-build --filter HardwareCheckTests 2>&1 || true)"
  printf "%s\n" "$output" | grep -E "hardware:|✘|Test run" || true
  # The hang run dies by design, so only the other modes count.
  [[ "$1" == hang ]] || printf "%s\n" "$output" | grep -q "Test run with .* passed" || FAILED=1
}

cleanup() {
  if [[ -f "$STATE_DIR/dark-state.json" ]]; then
    echo "==> Restoring the display from the saved state"
    run_mode restore
  fi
  rm -rf "$STATE_DIR"
}
trap cleanup EXIT INT TERM

swift build --build-tests >/dev/null

echo "The default display goes black for about 3 seconds, twice."
for n in 5 4 3 2 1; do echo "  ${n}..."; sleep 1; done

echo "==> 1. Dark for 3 seconds, then Light"
run_mode dark

echo "==> 2. Dark, then kill -9, then restore as the next launch does"
run_mode hang
run_mode restore
if (( FAILED )); then
  echo "FAILED" >&2
  exit 1
fi
echo "PASSED"
