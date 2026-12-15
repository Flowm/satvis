#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/asc.sh

found=
for platform in $platforms; do
  download_version "$platform"
  [[ -n "$version" ]] || continue
  found=1
  pull="$stage/$name"
  asc metadata pull --platform "$platform" --version "$version" --dir "$pull" >/dev/null
  files=("$pull/version/$version/"*.json)
  if (( ${#files[@]} == 0 )); then
    empty=$(mktemp -d build/empty-listing.XXXXXX)
    [[ ! -d "$pull" ]] || mv "$pull" "$empty/"
    echo "No $name $version text. Kept the local draft and saved the pull in $empty/"
    continue
  fi
  [[ -s "$pull/app-info/en-US.json" && -s "$pull/version/$version/en-US.json" ]] ||
    fail "Missing en-US metadata for $name $version"
  info=("$pull/app-info/"*.json)
  for file in "${files[@]}" "${info[@]}"; do
    jq -es 'select(length == 1) | .[0] | select(type == "object" and length > 0)' "$file" >"$stage/formatted"
    mv "$stage/formatted" "$file"
  done
  if [[ ! -d "$stage/next" ]]; then
    mkdir "$stage/next"
    if [[ -d metadata ]]; then cp -Rp metadata/. "$stage/next/"; fi
    rm -rf "$stage/next/app-info"
    mv "$pull/app-info" "$stage/next/"
  else
    diff -qr "$stage/next/app-info" "$pull/app-info" || fail "The platforms returned different shared app info"
  fi
  mkdir -p "$stage/next/$name"
  rm -rf "$stage/next/$name/$version"
  mv "$pull/version/$version" "$stage/next/$name/"
  echo "Downloaded $name $version"
done
[[ -n "$found" ]] || fail "No matching version to download"
if [[ -d "$stage/next" ]]; then install_download metadata; fi
