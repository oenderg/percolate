#!/bin/bash
# Rebuilds the signed "Percolate Focus" shortcut bundled with the app from its
# source, tools/focus/FocusReader.plist. Run it after editing that plist and
# commit both files together.
#
# The shortcut prints one line that FocusReading(shortcutOutput:) parses:
#   Percolate:<count>:         no Focus is on
#   Percolate:<count>:<name>   the named Focus is on
# Only the name decides. Some macOS versions report a count of 0 while a
# Focus is on, so the count is ignored.
#
# Signing needs macOS with the shortcuts tool and a network connection. The
# signature differs on every run, so the output never matches byte for byte.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
source_plist="$root/tools/focus/FocusReader.plist"
output="$root/Sources/Percolate/Percolate Focus.shortcut"

plutil -lint "$source_plist" >/dev/null
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

plutil -convert binary1 -o "$work/Percolate Focus.shortcut" "$source_plist"
shortcuts sign --mode anyone --input "$work/Percolate Focus.shortcut" --output "$work/signed.shortcut"

if [ "$(head -c 4 "$work/signed.shortcut")" != "AEA1" ]; then
    echo "error: shortcuts sign did not produce a signed shortcut" >&2
    exit 1
fi
mv "$work/signed.shortcut" "$output"
echo "Wrote $output"
