#!/bin/sh
# Use one disposable simulator per display, plus the Mac app's window.
# --caption reads existing raw captures and needs no running app or proxy.
set -eu
cd "$(dirname "$0")/.."
. scripts/shots.sh

case "${PLATFORM:-}" in
  "") ios=1 mac=1 displays="$devices
$desktop" ;;
  ios) ios=1 mac= displays=$devices ;;
  macos) ios= mac=1 displays=$desktop ;;
  *) echo "PLATFORM must be ios or macos" >&2; exit 1 ;;
esac

caption_only=
if [ "${1:-}" = --caption ]; then
  caption_only=1
  shift
fi
if [ $# -gt 0 ]; then
  shots=$(printf '%s\n' "$shots" | awk -F'|' -v names="$*" '
    BEGIN { split(names, requested, " "); for (i in requested) wanted[requested[i]] = 1 }
    $1 in wanted { print; delete wanted[$1] }
    END { for (name in wanted) { print "Unknown screenshot " name > "/dev/stderr"; exit 1 } }')
fi
names=$(echo "$shots" | cut -d'|' -f1)

mkdir -p build
capture=$(mktemp -d build/capture.XXXXXX)
proxy=
udids=
cleanup() {
  result=$?
  if [ -n "$proxy" ]; then kill "$proxy" 2>/dev/null || true; fi
  for udid in $udids; do
    xcrun simctl delete "$udid" || {
      failure=$?
      if [ "$result" -eq 0 ]; then result=$failure; fi
      echo "Could not delete capture simulator $udid" >&2
    }
  done
  rm -rf "$capture" || { [ "$result" -ne 0 ] || result=1; }
  exit "$result"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
mkdir "$capture/raw"

publish() {
  while IFS='|' read -r name bookmark caption wait; do
    swift scripts/caption.swift "$capture/raw" "$capture" "$name" "$caption"
  done <<EOF
$shots
EOF
  while IFS='|' read -r device type hinge display sizes; do
    for name in $names; do
      check_shot "$capture/$device - $name.png" "$sizes"
    done
  done <<EOF
$displays
EOF
  if [ -z "$caption_only" ]; then
    mkdir -p screenshots/raw
    mv "$capture/raw/"*.png screenshots/raw/
  fi
  mv "$capture/"*.png screenshots/
}

if [ -n "$caption_only" ]; then
  # caption.swift processes every input with the requested suffix. Stage
  # only the selected displays so the other platform stays untouched.
  while IFS='|' read -r device type hinge display sizes; do
    for name in $names; do
      cp "screenshots/raw/$device - $name.png" "$capture/raw/"
    done
  done <<EOF
$displays
EOF
  publish
  exit
fi

# PROXY_URL in proxy.mjs
site=http://127.0.0.1:5198
node ../scripts/showcase/proxy.mjs "${BASE_URL:-https://satvis.space}" &
proxy=$!
curl -fs --retry 10 --retry-connrefused -o /dev/null "$site/api/groups.json"

set --
if [ -n "$ios" ]; then
  # The Duo needs a different runtime build with the same iOS release name.
  runtimes=$(xcrun simctl list runtimes | awk '/^iOS 27[.]2 [(]/ && !/unavailable/ {print $NF}')
  while IFS='|' read -r device type hinge display sizes; do
    temporary="Satvis ${capture##*/} - $device"
    udid=
    for runtime in $runtimes; do
      if created=$(xcrun simctl create "$temporary" "${type:-$device}" "$runtime" 2>/dev/null); then
        udid=$created
        break
      fi
    done
    [ -n "$udid" ] || { echo "No iOS 27.2 runtime takes $device" >&2; exit 1; }
    udids="$udids $udid"
    printf '%s|%s\n' "$temporary" "$device" >>"$capture/names"
    xcrun simctl boot "$udid"
    xcrun simctl bootstatus "$udid" >/dev/null
    if [ -n "$hinge" ]; then
      swift scripts/hinge.swift "$udid" "$hinge"
    fi
    xcrun simctl status_bar "$udid" override --dataNetwork wifi --wifiBars 3 --cellularBars 4 --batteryState charged --batteryLevel 100
    set -- "$@" -destination "id=$udid"
  done <<EOF
$devices
EOF

  xcodebuild build-for-testing -project satvis.xcodeproj -scheme satvis "$@"
fi

# The Mac app as make run-mac builds it: unsigned, so outside the sandbox, with
# its files and settings in the user's own Library.
mac_app=$(pwd)/build/DerivedData/Build/Products/Debug/Satvis.app
if [ -n "$mac" ]; then
  xcodebuild build -project satvis.xcodeproj -scheme satvis -derivedDataPath build/DerivedData -destination platform=macOS CODE_SIGNING_ALLOWED=NO
fi

# One shot at a time: the Mac's window, then every simulator at once, under a
# status bar showing its test's time, as the clock deck does. The status bar
# shows the Mac's time zone, so it is given the instant whose local time reads
# that time, and on its own: given with any other override, an iPad shows the
# weekday the date had in 2000 (Wed 4 Oct). Only the screenshot tests: one that
# fails can leave xcodebuild hanging (docs/development.md).
while IFS='|' read -r name bookmark caption wait; do
  # The bookmark's pictureAt, then its link, which the Mac app opens on.
  read -r time link <<LINE
$(cd .. && node --input-type=module -e '
    import fs from "node:fs";
    import { parse } from "yaml";
    const presets = parse(fs.readFileSync("worker/src/config/satvis.core.yaml", "utf8")).presets;
    const preset = presets.find(({ featured }) => featured?.some(({ name }) => name === process.argv[1]));
    const bookmark = preset.featured.find(({ name }) => name === process.argv[1]);
    const query = Object.entries(bookmark.query ?? {}).map(([key, value]) => `${key}=${encodeURIComponent(value)}`).join("&");
    const path = preset.name === "default" ? "/" : `/${preset.name}`;
    console.log(new Date(bookmark.pictureAt).toISOString().slice(0, 19), query ? `${path}?${query}` : path);' "$bookmark")
LINE
  if [ -n "$mac" ]; then
    # With no UI tests to open the bookmark, the Mac app opens its link, with its
    # window at 1280 by 800 points, 2560 by 1600 pixels on a Retina display: an
    # App Store size. The window's frame is given as an argument, which
    # overrides the one it saved and then overwrites it, so that one is put back.
    # In British English, as the listing is: in this Mac's region, 8,884 km read
    # "8.884 km".
    saved=$(defaults read org.frcy.app.satvis "NSWindow Frame globe" 2>/dev/null) || saved=
    open -n -F "$mac_app" --env SATVIS_API="$site" --env SATVIS_LINK="$link" --env SATVIS_TIME="${time}Z" \
      --args -ApplePersistenceIgnoreState YES "-NSWindow Frame globe" "0 0 1280 800" -AppleLanguages "(en-GB)" -AppleLocale en_GB
    pid=$(pgrep -n -f "$mac_app/Contents/MacOS/Satvis")
    # Until it settles: a window that has just appeared is still animating up to
    # its size, and read 1274x796.
    for _ in 1 2 3 4 5; do
      read -r window width height <<LINE
$(swift scripts/window.swift "$pid")
LINE
      [ "${width}x$height" != 1280x800 ] || break
      sleep 1
    done
    shot=
    if [ "${width}x$height" != 1280x800 ]; then
      echo "The Mac app's window is ${width}x$height points, not 1280x800" >&2
    else
      # The globe draws only while its window is visible.
      sleep "$wait"
      # Without its shadow. The terminal needs Screen Recording in System Settings.
      screencapture -o -x -l "$window" "$capture/raw/Mac - $name.png" && shot=1 ||
        echo "No screenshot of the Mac app; give this terminal Screen Recording in System Settings" >&2
    fi
    # Killed, not quit, so that the app keeps the view it had before.
    kill "$pid"
    if [ -n "$saved" ]; then
      defaults write org.frcy.app.satvis "NSWindow Frame globe" "$saved"
    else
      defaults delete org.frcy.app.satvis "NSWindow Frame globe" 2>/dev/null || true
    fi
    [ -n "$shot" ] || exit 1
  fi
  if [ -n "$ios" ]; then
    instant=$(date -u -r "$(date -j -f %Y-%m-%dT%H:%M:%S "$time" +%s)" +%Y-%m-%dT%H:%M:%S.000Z)
    for udid in $udids; do
      xcrun simctl status_bar "$udid" override --time "$instant"
    done
    result=$capture/screenshots-$name.xcresult
    TEST_RUNNER_SCREENSHOTS=1 TEST_RUNNER_BASE_URL="$site" TEST_RUNNER_TIME="$time" xcodebuild test-without-building -project satvis.xcodeproj -scheme satvis \
      -resultBundlePath "$result" -only-testing:"satvisUITests/StoreScreenshots/testScreenshot$name" "$@"

    # Named "<device> - <name>.png"
    xcrun xcresulttool export attachments --path "$result" --output-path "$capture/export"
    manifest=$capture/export/manifest.json
    t=0
    while plutil -extract "$t" raw "$manifest" >/dev/null 2>&1; do
      a=0
      while temporary=$(plutil -extract "$t.attachments.$a.deviceName" raw "$manifest" 2>/dev/null); do
        device=$(awk -F'|' -v key="$temporary" '$1 == key {print $2}' "$capture/names")
        [ -n "$device" ] || { echo "Unknown capture device $temporary" >&2; exit 1; }
        mv "$capture/export/$(plutil -extract "$t.attachments.$a.exportedFileName" raw "$manifest")" "$capture/raw/$device - $name.png"
        a=$((a + 1))
      done
      t=$((t + 1))
    done
    rm -r "$capture/export"
  fi
done <<EOF
$shots
EOF

publish
