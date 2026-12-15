#!/bin/bash
# Exercise the real listing scripts on disposable files. Never contact the Store.
set -euo pipefail
cd "$(dirname "$0")/.."
# Changing a test selector must not silently break a full capture.
. scripts/shots.sh
while IFS='|' read -r shot bookmark rest; do
  grep -Fq "func testScreenshot$shot()" satvisUITests/StoreScreenshots.swift
  grep -Fq "openFeatured(\"$bookmark\"" satvisUITests/StoreScreenshots.swift
done <<< "$shots"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp -R scripts Makefile "$work/"
cd "$work"
unset PLATFORM VERSION IOS_VERSION MACOS_VERSION MAKEFLAGS MFLAGS MAKEFILES MAKELEVEL
export ASC_APP_ID=test DRY_RUN=1 PATH="$PWD:$PATH"
mkdir -p Config metadata/{app-info,ios/1.0,ios/2.0,macos/1.1} screenshots
echo 'MARKETING_VERSION = 2.0' >Config/App.xcconfig

cat >asc <<'STUB'
#!/bin/bash
set -euo pipefail
[[ "$ASC_APP_ID" == "${EXPECTED_ID:-test}" ]]
echo "$*" >>calls
case "$1 $2" in
  "versions list")
    if [[ "$5" == --paginate ]]; then
      cat "$4.json"
    else
      [[ "$5" == --version && "$7" == --state && "$8" != *IN_REVIEW* ]]
      if [[ -f "ambiguous-$4" ]]; then
        echo '{"data":[{"id":"a"},{"id":"b"}]}'
      else
        state=PREPARE_FOR_SUBMISSION
        if [[ -f "review-$4" ]]; then state=IN_REVIEW; fi
        jq -n --arg p "$4" --arg v "$6" --arg state "$state" \
          '{data:[{id:($p+"-"+$v),attributes:{versionString:$v,platform:$p,appVersionState:$state}}]}'
      fi
    fi ;;
  "metadata pull")
    [[ ! -f "fail-$4" ]] || exit 1
    mkdir -p "$8/app-info"
    echo '{"name":"Satvis"}' >"$8/app-info/en-US.json"
    if [[ ! -f "empty-$4" ]]; then
      mkdir -p "$8/version/$6"
      echo "{\"description\":\"$4-$6\"}" >"$8/version/$6/en-US.json"
    fi
    if [[ -n "${PARTIAL_DIR:-}" ]]; then
      mv "$8/$PARTIAL_DIR/en-US.json" "$8/$PARTIAL_DIR/fr-FR.json"
      if [[ -n "${EMPTY_US:-}" ]]; then
        printf '%s' "$EMPTY_US" >"$8/$PARTIAL_DIR/en-US.json"
      fi
    fi ;;
  "metadata validate")
    [[ -s "$4/app-info/en-US.json" && ! -f "$4/version/1.0/en-US.json" ]] ;;
  "metadata push")
    [[ "$9" == --dry-run && -f "$8/version/$6/en-US.json" ]]
    if [[ -d "$8/app-info" ]]; then echo "shared $4" >>calls; fi ;;
  "apps view") echo '{"data":{"attributes":{"primaryLocale":"en-US"}}}' ;;
  "localizations list") echo "{\"data\":[{\"id\":\"$4-$6\"}]}" ;;
  "screenshots download")
    if [[ ! -f empty-shots ]]; then
      mkdir -p "$6/display"
      echo "$4" >"$6/display/1_123_Globe.png"
    fi ;;
  "screenshots upload")
    [[ "$6" == "$4-"* && "$8" == en-US && "${13}" == --replace && "${14}" == --dry-run ]]
    files=("${10}/"*.png)
    expected=3
    if [[ "${12}" == IPHONE_DUO ]]; then expected=6; fi
    [[ "${#files[@]}" == "$expected" ]] ;;
  "--read-only validate") [[ "$7" == --check-urls ]] ;;
  *) echo "Unexpected asc call $*" >&2; exit 1 ;;
esac
STUB
chmod +x asc

reject() {
  : >calls
  if "$@" >output 2>&1; then echo "Unexpected success: $*" >&2; exit 1; fi
  if grep -Eq 'metadata push|screenshots upload' calls; then echo "Partial upload" >&2; exit 1; fi
}

cat >IOS.json <<'JSON'
{"data":[
  {"attributes":{"versionString":"1.0","appVersionState":"READY_FOR_DISTRIBUTION"}},
  {"attributes":{"versionString":"2.0","appVersionState":"IN_REVIEW"}}
]}
JSON
cat >MAC_OS.json <<'JSON'
{"data":[
  {"attributes":{"versionString":"1.1","appStoreState":"READY_FOR_SALE"}},
  {"attributes":{"versionString":"1.2","appVersionState":"DEVELOPER_REMOVED_FROM_SALE","appStoreState":"READY_FOR_SALE","createdDate":"2026-03-01"}}
]}
JSON
echo '{"description":"Local edits"}' >original
cp original metadata/ios/1.0/en-US.json
cp original metadata/ios/2.0/en-US.json
cp original metadata/app-info/en-US.json
touch fail-MAC_OS
reject scripts/metadata-download.sh
cmp original metadata/ios/2.0/en-US.json
rm fail-MAC_OS
for dir in app-info version/2.0; do
  for content in '' ' ' '{}'; do
    reject env PLATFORM=ios PARTIAL_DIR="$dir" EMPTY_US="$content" scripts/metadata-download.sh
    cmp original metadata/ios/2.0/en-US.json
    cmp original metadata/app-info/en-US.json
  done
done
scripts/metadata-download.sh
cmp original metadata/ios/1.0/en-US.json
cmp original build/previous-metadata.*/metadata/ios/2.0/en-US.json
cmp original build/previous-metadata.*/metadata/app-info/en-US.json
jq -e '.description == "IOS-2.0"' metadata/ios/2.0/en-US.json >/dev/null
jq -e '.description == "MAC_OS-1.1"' metadata/macos/1.1/en-US.json >/dev/null

cp original metadata/ios/2.0/en-US.json
VERSION=1.0 scripts/metadata-download.sh
cmp original metadata/ios/2.0/en-US.json
test -f metadata/macos/1.1/en-US.json
touch empty-IOS
cp original metadata/app-info/en-US.json
PLATFORM=ios scripts/metadata-download.sh
cmp original metadata/ios/2.0/en-US.json
cmp original metadata/app-info/en-US.json
test -f build/empty-listing.*/ios/app-info/en-US.json
reject env VERSION=../bad scripts/metadata-download.sh

scripts/screenshots-download.sh
download=screenshots/app-store
grep -qx IOS-2.0 "$download/ios/2.0/Globe.png"
grep -qx MAC_OS-1.1 "$download/macos/1.1/Globe.png"
echo local > "$download/ios/2.0/Globe.png"
PLATFORM=ios scripts/screenshots-download.sh
grep -qx local build/previous-app-store.*/app-store/ios/2.0/Globe.png
touch empty-shots
PLATFORM=ios scripts/screenshots-download.sh
grep -qx IOS-2.0 "$download/ios/2.0/Globe.png"
grep -qx MAC_OS-1.1 "$download/macos/1.1/Globe.png"

export MACOS_VERSION=1.1
echo '{"privacyPolicyUrl":"https://example.org"}' > metadata/app-info/en-US.json
reject scripts/metadata-upload.sh
echo '{"privacyPolicyUrl":"https://satvis.space/data/privacy"}' > metadata/app-info/en-US.json
: >calls
scripts/metadata-upload.sh --validate
[[ $(grep -c '^metadata validate' calls) == 2 && $(wc -l <calls) -eq 2 ]]
touch ambiguous-MAC_OS
reject scripts/metadata-upload.sh
rm ambiguous-MAC_OS
touch review-IOS
reject scripts/metadata-upload.sh
rm review-IOS
scripts/metadata-upload.sh
[[ $(grep -c '^shared ' calls) == 1 ]]
grep -q '^metadata push --platform IOS --version 2.0 ' calls
grep -q '^metadata push --platform MAC_OS --version 1.1 ' calls
scripts/release-check.sh
grep -q '^--read-only validate --platform IOS --version 2.0 ' calls
grep -q '^--read-only validate --platform MAC_OS --version 1.1 ' calls

reject env IOS_VERSION=bad scripts/release-check.sh
grep -q 'Invalid ios version' output
[[ $(wc -l <calls) -eq 1 ]]
grep -q '^--read-only validate --platform MAC_OS --version 1.1 ' calls
reject env MACOS_VERSION=bad scripts/release-check.sh
grep -q 'Invalid macos version' output
[[ $(wc -l <calls) -eq 1 ]]
grep -q '^--read-only validate --platform IOS --version 2.0 ' calls

# One opaque and one transparent pixel. Exercise macOS sips on real files.
echo iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVQI12NgYGAAAAAEAAEnNCcKAAAAAElFTkSuQmCC | base64 -D >rgb.png
echo iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVQI12NgAAIAAAUAAeImBZsAAAAASUVORK5CYII= | base64 -D >alpha.png
. scripts/shots.sh
while IFS='|' read -r device _ _ _ sizes; do
  size=${sizes%%,*}
  sips -z "${size#*x}" "${size%x*}" rgb.png --out image.png >/dev/null
  while IFS='|' read -r shot rest; do cp image.png "screenshots/$device - $shot.png"; done <<< "$shots"
done <<EOF
$devices
$desktop
EOF
cp alpha.png screenshots/stale.png
: >calls
# Only the two offline validations may reach asc, with the Satvis ID pinned.
EXPECTED_ID=1441084766 make listing-check ASC_APP_ID=wrong
[[ $(grep -c '^metadata validate' calls) == 2 && $(wc -l <calls) -eq 2 ]]

# Exercise clean only in this disposable checkout.
mkdir -p screenshots/raw build/ci build/DerivedData SatvisKit/.build build/compare/{base-data,base,head,diff}
for dir in base head diff; do cp original "build/compare/$dir/globe.png"; done
cp original screenshots/raw/keep.png
make clean
[[ ! -d build/ci && ! -d build/DerivedData && ! -d SatvisKit/.build ]]
[[ ! -d build/compare/base-data ]]
for dir in base head diff; do cmp original "build/compare/$dir/globe.png"; done
cmp original screenshots/raw/keep.png
grep -qxF "$(cat original)" build/previous-metadata.*/metadata/ios/1.0/en-US.json
test -f build/empty-listing.*/ios/app-info/en-US.json
grep -qx local build/previous-app-store.*/app-store/ios/2.0/Globe.png
grep -qx IOS-2.0 "$download/ios/2.0/Globe.png"
: >calls
scripts/screenshots-upload.sh --validate
[[ ! -s calls ]]
scripts/screenshots-upload.sh
[[ $(grep -c '^screenshots upload' calls) == 5 ]]
mv 'screenshots/Mac - 3ISS.png' saved.png
reject scripts/screenshots-upload.sh
mv saved.png 'screenshots/Mac - 3ISS.png'
rm 'screenshots/iPhone Duo open - 3ISS.png'
reject scripts/screenshots-upload.sh
PLATFORM=macos scripts/screenshots-upload.sh --validate
file='screenshots/Mac - 3ISS.png'
sips -z 801 1280 rgb.png --out "$file" >/dev/null
reject env PLATFORM=macos scripts/screenshots-upload.sh
sips -z 800 1280 alpha.png --out "$file" >/dev/null
reject env PLATFORM=macos scripts/screenshots-upload.sh
sips -s format jpeg -z 800 1280 rgb.png --out wrong.jpg >/dev/null
mv wrong.jpg "$file"
reject env PLATFORM=macos scripts/screenshots-upload.sh
echo "Listing tests passed."
