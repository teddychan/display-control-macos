#!/usr/bin/env bash
# On-hardware check: darkens the default display four times, each time for at most a few seconds.
#
#   1. Dark for 3 seconds, then Light; the end state must match the start.
#   2. Within about a second of step 1's Light, Dark again (step 1's process quitting makes
#      WindowServer put the ColorSync table back); then the pre-dark table is written over the
#      zero one. The zero table must be back within half a second and stay, then Light, and the
#      end state must match the start (#26).
#   3. Dark, then the process kills itself with SIGKILL after a second (a crash), then restore
#      from the saved state the way the next launch does, and check the end state matches the
#      pre-dark state.
#   4. Auto-dim on a fake clock with Dim after 1 minute goes Dark, then a fake key press lights
#      it after 3 seconds; the end state must match the start.
#
# Warns with a countdown first. The EXIT trap restores auto-brightness, brightness and gamma on
# every exit path, INT and TERM included (macOS also resets gamma when the darkening process
# dies). If that restore fails, the saved state is kept and its path printed.
#
# Run it from the repository root: ./scripts/hardware-check.sh
set -euo pipefail
if [[ ! -f Package.swift || ! -d Tests/DisplayControlTests ]]; then
  echo "error: run this from the repository root" >&2
  exit 1
fi
# A running copy of the app (Release or Debug) could take the display while this check holds it
# dark or between the crash step and its restore, so quit every copy first (#32).
if pgrep -f "/Contents/MacOS/Display Control" >/dev/null; then
  echo "error: quit every copy of Display Control (Release and Debug) first" >&2
  exit 1
fi

STATE_DIR="$(mktemp -d)"
export DISPLAY_CONTROL_STATE_DIR="$STATE_DIR"

# Prints the run's hardware lines; returns non-zero unless the run passed. An optional second
# argument names another state folder.
run_mode() {
  local output
  output="$(DISPLAY_CONTROL_STATE_DIR="${2:-$STATE_DIR}" DISPLAY_CONTROL_HARDWARE="$1" swift test --skip-build --filter HardwareCheckTests 2>&1 || true)"
  printf "%s\n" "$output" | grep -E "hardware:|✘|Test run" || true
  printf "%s\n" "$output" | grep -q "Test run with .* passed"
}

cleanup() {
  # Round 1 keeps a backup until readback matches; if the saved state is gone but the backup
  # isn't, the restore didn't read back right, so restore from the backup.
  local from="$STATE_DIR"
  if [[ ! -f "$STATE_DIR/dark-state.json" && -f "$STATE_DIR/backup/dark-state.json" ]]; then
    from="$STATE_DIR/backup"
  fi
  if [[ -f "$from/dark-state.json" ]]; then
    echo "==> Restoring the display from the saved state"
    if ! run_mode restore "$from"; then
      echo "error: restore failed; saved state kept in $from" >&2
      return
    fi
  fi
  rm -rf "$STATE_DIR"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

swift build --build-tests >/dev/null

echo "The default display goes black for about 3 seconds, four times."
for n in 5 4 3 2 1; do echo "  ${n}..."; sleep 1; done

echo "==> 1. Dark for 3 seconds, then Light"
run_mode dark

echo "==> 2. Dark again right away, then the pre-dark table is written over it"
run_mode overwrite

echo "==> 3. Dark, then kill -9, then restore as the next launch does"
run_mode hang || true   # dies by design; the marker shows it reached Dark first
if [[ ! -f "$STATE_DIR/dark-verified" ]]; then
  echo "error: the crash run never reached Dark" >&2
  exit 1
fi
run_mode restore

echo "==> 4. Auto-dim goes Dark at Dim after, then a key press lights it"
run_mode autodim
echo "PASSED"
