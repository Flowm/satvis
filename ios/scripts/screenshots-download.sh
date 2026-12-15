#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/asc.sh

locale=$(primary_locale)
found=
for platform in $platforms; do
  download_version "$platform"
  [[ -n "$version" ]] || continue
  found=1
  localization=$(asc localizations list --platform "$platform" --version "$version" --locale "$locale" --output json |
    jq -er '.data | select(length == 1) | .[0].id') || fail "Expected one $locale localization for $name $version"
  pull="$stage/$name"
  mkdir "$pull"
  asc screenshots download --version-localization "$localization" --output-dir "$pull" >/dev/null
  files=("$pull"/*/*)
  if (( ${#files[@]} == 0 )); then
    echo "No $locale screenshots for $name $version. Kept previous downloads."
    continue
  fi
  if [[ ! -d "$stage/next" ]]; then
    mkdir "$stage/next"
    if [[ -d screenshots/app-store ]]; then cp -Rp screenshots/app-store/. "$stage/next/"; fi
  fi
  destination="$stage/next/$name/$version"
  rm -rf "$destination"
  mkdir -p "$destination"
  # asc writes <display type>/<position>_<screenshot id>_<file name>.
  for file in "${files[@]}"; do
    filename=${file##*/}
    output="$destination/${filename#*_*_}"
    [[ -s "$file" && ! -e "$output" ]] || fail "Empty or duplicate screenshot $filename"
    mv "$file" "$output"
  done
  echo "Downloaded $name $version to screenshots/app-store/$name/$version/"
done
[[ -n "$found" ]] || fail "No matching version to download"
if [[ -d "$stage/next" ]]; then
  mkdir -p screenshots
  install_download screenshots/app-store
fi
