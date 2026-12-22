#!/bin/bash
# App Store screenshots, on a Mac with Xcode: builds Keyholder (Debug) for the
# iPhone 6.9" simulator and runs each scene of ios/Keyholder/StoreShots.swift
# in English and French, with made-up people at 9:41. No account, no network.
# These are the raw captures; store/design/render.js frames them for the store.
#
#   scripts/store_screenshots.sh            # every scene, en and fr
#   scripts/store_screenshots.sh home focus # some scenes
#   scripts/store_screenshots.sh paywall    # the in-app purchases' review screenshot
#
# Writes store/screenshots/raw/<en|fr>/<n>-<scene>.png at 1320 x 2868, and
# review-paywall.png for the paywall, which isn't one of the store's.
set -euo pipefail
cd "$(dirname "$0")/.."

# In store order: the first three show in search results.
ALL=(home decide focus focusHome key request)
# Not in the store: App Review's screenshot of the in-app purchases.
REVIEW=(paywall)
SCENES=("${ALL[@]}")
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
xcrun simctl install "$udid" "$app"

# The status bar follows the simulator's own region, not the app's: English
# shots need a 12-hour "9:41", French ones "09:41". Set it, then restart.
use_language() {
  xcrun simctl spawn "$udid" defaults write -g AppleLanguages -array "$1"
  xcrun simctl spawn "$udid" defaults write -g AppleLocale -string "$2"
  xcrun simctl spawn "$udid" defaults delete -g AppleICUForce24HourTime 2>/dev/null || true
  xcrun simctl spawn "$udid" defaults delete -g AppleICUForce12HourTime 2>/dev/null || true
  xcrun simctl shutdown "$udid"
  xcrun simctl boot "$udid"
  xcrun simctl bootstatus "$udid" -b >/dev/null
  xcrun simctl ui "$udid" appearance dark
  xcrun simctl status_bar "$udid" override --time "9:41" --dataNetwork wifi --wifiMode active --wifiBars 3 \
    --cellularMode active --cellularBars 4 --operatorName "" --batteryState charged --batteryLevel 100
  # Let the springboard settle after the restart.
  sleep 3
}

for lang in "${LANGS[@]}"; do
  out="store/screenshots/raw/$lang"
  mkdir -p "$out"
  locale=$([ "$lang" = fr ] && echo fr_FR || echo en_US)
  use_language "$lang" "$locale"
  for scene in "${SCENES[@]}"; do
    # Each scene keeps its place in the store order, also when run alone.
    n=0
    for i in "${!ALL[@]}"; do [ "${ALL[$i]}" = "$scene" ] && n=$((i + 1)); done
    name="$n-$scene"
    if [ "$n" -eq 0 ]; then
      printf '%s\n' "${REVIEW[@]}" | grep -qx "$scene" || { echo "Unknown scene: $scene" >&2; exit 1; }
      name="review-$scene"
    fi
    rm -f "$out"/[0-9]-"$scene".png "$out/review-$scene.png"
    xcrun simctl terminate "$udid" "$bundle" 2>/dev/null || true
    xcrun simctl launch "$udid" "$bundle" -StoreShot "$scene" \
      -AppleLanguages "($lang)" -AppleLocale "$locale" >/dev/null
    # The sheet opens 0.6 s in, and the push needs a moment more.
    sleep 5
    xcrun simctl io "$udid" screenshot --type=png "$out/$name.png" >/dev/null 2>&1
    echo "$out/$name.png"
  done
done
xcrun simctl terminate "$udid" "$bundle" 2>/dev/null || true
xcrun simctl status_bar "$udid" clear
