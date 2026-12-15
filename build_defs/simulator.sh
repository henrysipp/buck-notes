#!/bin/bash
set -euo pipefail

# Resolve once so boot, install and launch all use the same simulator.
sim=$(xcrun simctl list devices available --json | python3 -c '
import json, sys
target = sys.argv[1]
matches = [d for runtime, devices in json.load(sys.stdin)["devices"].items()
           if ".iOS-" in runtime for d in devices
           if d["name"] == target or d["udid"] == target.upper()]
if not matches:
    sys.exit(f"No available iOS simulator matches {target!r}. Create it in Xcode or pass SIM=<UDID>.")
device = next((d for d in matches if d["state"] == "Booted"), matches[0])
print(device["udid"])' "$1")

# Reserve stdout for the UDID consumed by make ios and make pair.
xcrun simctl bootstatus "$sim" -b >&2
developer=$(xcode-select -p)
if [[ -d "$developer/../Applications/DeviceHub.app" ]]; then
    open -a "$developer/../Applications/DeviceHub.app" "devices://device/open?id=$sim" >&2
else
    open "$developer/Applications/Simulator.app" --args -CurrentDeviceUDID "$sim" >&2
fi
echo "$sim"
