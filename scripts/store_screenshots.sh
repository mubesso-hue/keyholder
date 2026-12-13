#!/bin/bash
# App Store screenshots, on a Mac with Xcode: builds Keyholder (Debug) for the
# iPhone 6.9" simulator and runs each scene of ios/Keyholder/StoreShots.swift
# in English and French, with made-up people at 9:41. No account, no network.
#
#   scripts/store_screenshots.sh            # every scene, en and fr
#   scripts/store_screenshots.sh home focus # some scenes
#
# Writes store/screenshots/<en|fr>/<n>-<scene>.png at 1320 x 2868.
set -euo pipefail
cd "$(dirname "$0")/.."

SCENES=(home decide focus key request focusHome)
[ $# -gt 0 ] && SCENES=("$@")
LANGS=(en fr)
DEVICE_NAMES=("iPhone 17 Pro Max" "iPhone 16 Pro Max")

udid=""
for name in "${DEVICE_NAMES[@]}"; do
  udid=$(xcrun simctl list devices available | grep -F "    $name (" | head -1 | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/' || true)
  [ -n "$udid" ] && { echo "Simulator: $name ($udid)"; break; }
done
[ -n "$udid" ] || { echo "No iPhone Pro Max simulator. Add one in Xcode › Settings › Components." >&2; exit 1; }

(cd ios && xcodegen generate >/dev/null)
xcodebuild -project ios/Keyholder.xcodeproj -scheme Keyholder -configuration Debug \
  -destination "id=$udid" -derivedDataPath ios/build/storeshots build -quiet
app=ios/build/storeshots/Build/Products/Debug-iphonesimulator/Keyholder.app
bundle=$(/usr/libexec/PlistBuddy -c "Print CFBundleIdentifier" "$app/Info.plist")

xcrun simctl boot "$udid" 2>/dev/null || true
xcrun simctl bootstatus "$udid" -b >/dev/null
xcrun simctl ui "$udid" appearance dark
xcrun simctl status_bar "$udid" override --time "9:41" --dataNetwork wifi --wifiMode active --wifiBars 3 \
  --cellularMode active --cellularBars 4 --operatorName "" --batteryState charged --batteryLevel 100
xcrun simctl install "$udid" "$app"

for lang in "${LANGS[@]}"; do
  out="store/screenshots/$lang"
  mkdir -p "$out"
  locale=$([ "$lang" = fr ] && echo fr_FR || echo en_US)
  n=1
  for scene in "${SCENES[@]}"; do
    xcrun simctl terminate "$udid" "$bundle" 2>/dev/null || true
    xcrun simctl launch "$udid" "$bundle" -StoreShot "$scene" \
      -AppleLanguages "($lang)" -AppleLocale "$locale" >/dev/null
    # The sheet opens 0.6 s in; the bear and the sky settle after that.
    sleep 5
    xcrun simctl io "$udid" screenshot --type=png "$out/$n-$scene.png" >/dev/null 2>&1
    echo "$out/$n-$scene.png"
    n=$((n + 1))
  done
done
xcrun simctl terminate "$udid" "$bundle" 2>/dev/null || true
xcrun simctl status_bar "$udid" clear
