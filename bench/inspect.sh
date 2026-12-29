#!/usr/bin/env bash
# Prints what is in a built Percolate.app, so runs on different hosts compare.
APP="${1:?usage: inspect.sh <app>}"
[ -d "$APP" ] || { echo "RESULT no app at $APP"; exit 1; }
echo "RESULT size $(du -sk "$APP" | cut -f1) KB, files $(find "$APP" -type f | wc -l | tr -d ' ')"
for f in Contents/MacOS/Percolate Contents/MacOS/percolate-helper Contents/Helpers/percolate \
  Contents/Helpers/percolate-mcp Contents/PlugIns/PercolateWidget.appex/Contents/MacOS/PercolateWidget; do
  if [ -f "$APP/$f" ]; then echo "RESULT ok $f: $(file -b "$APP/$f" | head -1 | cut -c1-150)"; else echo "RESULT MISSING $f"; fi
done
for f in Contents/Resources/Assets.car Contents/Resources/AppIcon.icns Contents/Resources/Metadata.appintents \
  Contents/Resources/ja.lproj/Localizable.strings Contents/Library/LaunchDaemons Contents/Resources/PercolateCore_PercolateCore.bundle; do
  if [ -e "$APP/$f" ]; then echo "RESULT ok $f ($(du -sk "$APP/$f" | cut -f1) KB)"; else echo "RESULT MISSING $f"; fi
done
