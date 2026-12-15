#!/bin/bash
# Exercise capture and failure cleanup without booting a simulator or starting the app.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp -R scripts "$work/"
cd "$work"
export PATH="$PWD:$PATH" PLATFORM=ios
mkdir -p screenshots/raw
. scripts/shots.sh

cat >node <<'STUB'
#!/bin/sh
if [ "$1" = --input-type=module ]; then
  echo '2026-03-01T10:00:00 /'
else
  exec sleep 60
fi
STUB
cat >curl <<'STUB'
#!/bin/sh
exit 0
STUB
cat >xcodebuild <<'STUB'
#!/bin/bash
set -eu
echo "$*" >>builds
[[ "$*" == *"id=new-5"* ]]
STUB
cat >xcrun <<'STUB'
#!/bin/bash
set -eu
echo "$*" >>calls
case "$1 $2" in
  "simctl list")
    if [[ "$3" == devices ]]; then
      cat <<'DEVICES'
-- iOS 27.2 --
    iPhone 18 Pro (11111111-1111-1111-1111-111111111111) (Shutdown)
    iPhone 18 Pro (capture.x) (22222222-2222-2222-2222-222222222222) (Booted)
    iPad Pro 13-inch (M5) (33333333-3333-3333-3333-333333333333) (Shutdown)
DEVICES
      exit
    fi
    [[ "$3" == runtimes ]]
    echo "iOS 27.2 (27.2 - A) - standard"
    echo "iOS 27.2 (27.2 - B) - duo" ;;
  "simctl create")
    [[ "$3" == "Satvis capture."*" - "* ]]
    if [[ "$4" == "iPhone Duo" && "$5" != duo ]]; then echo "Incompatible"; exit 1; fi
    echo "$3" >>created
    echo "new-$(awk 'END {print NR}' created)" ;;
  "simctl boot") [[ "$3" != "${FAIL_BOOT:-}" ]] || exit 23 ;;
  "simctl delete") [[ "$3" == new-* && "$3" != "${FAIL_DELETE:-}" ]] || exit 42 ;;
  "simctl bootstatus"|"simctl status_bar") [[ "$3" == new-* ]] ;;
  "xcresulttool export")
    mkdir "$7"
    jq -Rn '[inputs | {attachments:[{deviceName:.,exportedFileName:(input_line_number|tostring)}]}]' <created >"$7/manifest.json"
    if [[ -f omit-last ]]; then
      jq '.[0:-1]' "$7/manifest.json" >partial
      mv partial "$7/manifest.json"
    fi
    n=0
    while read -r device; do
      n=$((n+1))
      echo "$device" >"$7/$n"
    done <created ;;
  *) exit 1 ;;
esac
STUB
cat >swift <<'STUB'
#!/bin/bash
set -eu
if [[ "$1" == scripts/hinge.swift ]]; then
  echo "$*" >>calls
else
  [[ "$1" == scripts/caption.swift ]]
  for file in "$2/"*" - $4.png"; do
    echo "caption: $(cat "$file")" >"$3/${file##*/}"
  done
fi
STUB
cat >sips <<'STUB'
#!/bin/bash
set -eu
. scripts/shots.sh
file=${!#}
base=${file##*/}
while IFS='|' read -r device _ _ _ sizes; do
  [[ "$base" == "$device - "* ]] || continue
  size=${sizes%%,*}
  echo "pixelWidth: ${size%x*}"
  echo "pixelHeight: ${size#*x}"
  echo 'hasAlpha: no'
  echo 'format: png'
done <<EOF
$devices
$desktop
EOF
STUB
chmod +x node curl xcodebuild xcrun swift sips

[[ $(scripts/simulator-udid.sh "iPhone 18 Pro" "iOS 27.2") == 11111111-1111-1111-1111-111111111111 ]]
[[ $(scripts/simulator-udid.sh "iPad Pro 13-inch (M5)") == 33333333-3333-3333-3333-333333333333 ]]
if scripts/simulator-udid.sh "iPad Pro 13-inch" 2>/dev/null; then exit 1; fi

: >calls
scripts/screenshots.sh 2Sky
grep -q 'StoreScreenshots/testScreenshot2Sky' builds
grep -qx 'scripts/hinge.swift new-3 closed' calls
grep -qx 'scripts/hinge.swift new-4 open' calls
[[ $(grep -c '^simctl delete new-' calls) == 5 ]]
if grep -E '^simctl (shutdown|erase|list devices)' calls; then exit 1; fi
while IFS='|' read -r device rest; do
  file="$device - 2Sky.png"
  [[ $(cat "screenshots/raw/$file") == "Satvis capture."*" - $device" ]]
  [[ $(cat "screenshots/$file") == "caption: Satvis capture."*" - $device" ]]
done <<< "$devices"

: >calls
: >created
result=0
FAIL_DELETE=new-2 scripts/screenshots.sh 2Sky 2>error || result=$?
[[ $result == 42 && $(grep -c '^simctl delete new-' calls) == 5 ]]
grep -q 'Could not delete capture simulator new-2' error
grep -qx 'simctl delete new-5' calls

: >calls
: >created
result=0
FAIL_BOOT=new-2 FAIL_DELETE=new-1 scripts/screenshots.sh 1Globe 2>error || result=$?
[[ $result == 23 ]]
grep -q 'Could not delete capture simulator new-1' error
[[ $(grep -c '^simctl delete new-' calls) == 2 ]]
grep -qx 'simctl delete new-1' calls
grep -qx 'simctl delete new-2' calls
[[ ! -e 'screenshots/iPhone 18 Pro - 1Globe.png' ]]

: >calls
echo original >'screenshots/iPhone Duo - 2Sky.png'
cp 'screenshots/raw/iPhone Duo - 2Sky.png' saved
: >created
touch omit-last
if scripts/screenshots.sh 2Sky 2>error; then exit 1; fi
grep -q 'Missing .*iPad' error
cmp saved 'screenshots/raw/iPhone Duo - 2Sky.png'
grep -qx original 'screenshots/iPhone Duo - 2Sky.png'
[[ $(grep -c '^simctl delete new-' calls) == 5 ]]

: >calls
echo raw >'screenshots/raw/Mac - 2Sky.png'
echo previous >'screenshots/Mac - 1Globe.png'
PLATFORM=macos scripts/screenshots.sh --caption 2Sky
grep -qx 'caption: raw' 'screenshots/Mac - 2Sky.png'
grep -qx raw 'screenshots/raw/Mac - 2Sky.png'
grep -qx original 'screenshots/iPhone Duo - 2Sky.png'
grep -qx previous 'screenshots/Mac - 1Globe.png'
if scripts/screenshots.sh --caption 2Sky 1Globe 2>/dev/null; then exit 1; fi
if scripts/screenshots.sh 2Sky unknown 2>/dev/null; then exit 1; fi
grep -qx original 'screenshots/iPhone Duo - 2Sky.png'
[[ ! -s calls && -z $(ls -A build) ]]
echo "Screenshot tests passed."
