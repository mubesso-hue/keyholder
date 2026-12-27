#!/bin/bash
# App Store screenshots, on a Mac with Xcode: builds Keyholder (Debug) for the
# iPhone 6.9" simulator and runs scenes of ios/Keyholder/StoreShots.swift in
# English and French, with made-up people. No account, no network. These are
# the raw captures; store/design/render.js frames them for the store.
#
#   scripts/store_screenshots.sh                 # the store's scenes, en and fr
#   scripts/store_screenshots.sh locked daily    # some of them
#   scripts/store_screenshots.sh site            # the website's (scripts/site_images.py)
#   scripts/store_screenshots.sh review-paywall  # the in-app purchases' review screenshot
#
# Without a Mac at hand, GitHub runs it (the pictures go to the ci-logs branch):
#   gh api -X POST repos/OWNER/REPO/actions/workflows/ios.yml/dispatches -f ref=BRANCH -F 'inputs[store]=true'
#
# Writes store/screenshots/raw/<en|fr>/<name>.png at 1320 x 2868.
set -euo pipefail
cd "$(dirname "$0")/.."

# name | launch arguments | time in the status bar and in the app | sky.
# From night through the day and back to night, as on the store.
STORE=(
  "locked|-StoreShot locked|22:41|night"
  "asking|-StoreShot locked|9:41|morning"
  "answer|-StoreShot answer|12:41|midday"
  "focusing|-StoreShot focusHome|16:41|afternoon"
  "daily|-StoreShot daily|19:41|sunset"
  "pact|-StoreShot pact|21:41|night"
  # Parts of these are brought forward beside the phones.
  "ask|-StoreShot request|9:41|morning"
  "focus|-StoreShot focus|16:41|afternoon"
  "widget|-WidgetBoard store|19:41|sunset"
)
SITE=(
  "1-home|-StoreShot home|9:41|night"
  "2-decide|-StoreShot decide|9:41|night"
  "3-focus|-StoreShot focus|9:41|night"
  "4-focusHome|-StoreShot focusHome|9:41|night"
  "5-key|-StoreShot key|9:41|night"
  "6-request|-StoreShot request|9:41|night"
)
# Not in the store: App Review's screenshot of the in-app purchases.
REVIEW=("review-paywall|-StoreShot paywall|9:41|night")

SHOTS=()
if [ $# -eq 0 ]; then
  SHOTS=("${STORE[@]}")
elif [ "$1" = site ]; then
  SHOTS=("${SITE[@]}")
else
  for wanted in "$@"; do
    found=""
    for shot in "${STORE[@]}" "${SITE[@]}" "${REVIEW[@]}"; do
      [ "${shot%%|*}" = "$wanted" ] && { SHOTS+=("$shot"); found=1; }
    done
    [ -n "$found" ] || { echo "Unknown picture: $wanted" >&2; exit 1; }
  done
fi
LANGS=(en fr)
DEVICE_NAMES=("iPhone 17 Pro Max" "iPhone 16 Pro Max")

udid=""
for name in "${DEVICE_NAMES[@]}"; do
  udid=$(xcrun simctl list devices available | grep -F "    $name (" | head -1 | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/' || true)
  [ -n "$udid" ] && { echo "Simulator: $name ($udid)"; break; }
done
[ -n "$udid" ] || { echo "No iPhone Pro Max simulator. Add one in Xcode › Settings › Components." >&2; exit 1; }

(cd ios && xcodegen generate >/dev/null)
# GitHub's Macs have no signing identity; the simulator needs none.
SIGNING=()
[ -n "${CI:-}" ] && SIGNING=(CODE_SIGNING_ALLOWED=NO)
xcodebuild -project ios/Keyholder.xcodeproj -scheme Keyholder -configuration Debug \
  -destination "id=$udid" -derivedDataPath ios/build/storeshots build -quiet ${SIGNING[@]+"${SIGNING[@]}"}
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
  # Let the springboard settle after the restart.
  sleep 3
}

status_bar() {
  xcrun simctl status_bar "$udid" override --time "$1" --dataNetwork wifi --wifiMode active --wifiBars 3 \
    --cellularMode active --cellularBars 4 --operatorName "" --batteryState discharging --batteryLevel 100
}

for lang in "${LANGS[@]}"; do
  out="store/screenshots/raw/$lang"
  mkdir -p "$out"
  locale=$([ "$lang" = fr ] && echo fr_FR || echo en_US)
  use_language "$lang" "$locale"
  for shot in "${SHOTS[@]}"; do
    IFS='|' read -r name arguments clock sky <<< "$shot"
    status_bar "$clock"
    xcrun simctl terminate "$udid" "$bundle" 2>/dev/null || true
    # $arguments is a flag and its value: split on purpose.
    # shellcheck disable=SC2086
    xcrun simctl launch "$udid" "$bundle" $arguments -StoreTime "$clock" -StoreSky "$sky" \
      -AppleLanguages "($lang)" -AppleLocale "$locale" >/dev/null
    # The sheet opens 0.6 s in, and the push needs a moment more.
    sleep 5
    xcrun simctl io "$udid" screenshot --type=png "$out/$name.png" >/dev/null 2>&1
    echo "$out/$name.png"
  done
done
xcrun simctl terminate "$udid" "$bundle" 2>/dev/null || true
xcrun simctl status_bar "$udid" clear
