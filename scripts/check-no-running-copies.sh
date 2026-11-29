#!/usr/bin/env bash
# Exits 0 only when it is certain that no copy of Display Control (Release or Debug) is running,
# looked up by bundle id. A running copy, or a lookup that fails, exits 1 with a message: the
# hardware check must never darken a display another copy could take over (#32).
#
# DISPLAY_CONTROL_FAKE_LOOKUP stands in for the lookup's answer, for tests: "none", "error", or
# the bundle ids of running copies.
set -uo pipefail

lookup_running_copies() {
  case "${DISPLAY_CONTROL_FAKE_LOOKUP:-}" in
    "") ;;
    none) return 0 ;;
    error) return 1 ;;
    *) echo "$DISPLAY_CONTROL_FAKE_LOOKUP"; return 0 ;;
  esac
  swift - <<'SWIFT'
import AppKit

for id in ["com.dragonapp.display-control", "com.dragonapp.display-control.debug"] {
    for _ in NSRunningApplication.runningApplications(withBundleIdentifier: id) { print(id) }
}
SWIFT
}

running="$(lookup_running_copies)" || {
  echo "error: can't tell whether Display Control is running; not starting the hardware check" >&2
  exit 1
}
test -z "$running" || {
  echo "error: quit every copy of Display Control (Release and Debug) first; running: ${running//$'\n'/ }" >&2
  exit 1
}
