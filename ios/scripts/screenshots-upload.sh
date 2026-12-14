#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/asc.sh
[[ $# == 0 || ( $# == 1 && "$1" == --validate ) ]] || fail "Usage: $0 [--validate]"
. scripts/shots.sh

# Validate the actual copies to upload, including both halves of the Duo set.
# Never give asc a directory containing raw, stale or downloaded screenshots.
for platform in $platforms; do
  displays=$devices
  if [[ "$platform" == MAC_OS ]]; then displays=$desktop; fi
  while IFS='|' read -r device _ _ type sizes; do
    set_dir="$stage/$platform/$type"
    mkdir -p "$set_dir"
    while IFS='|' read -r shot _; do
      file="$device - $shot.png"
      [[ -s "screenshots/$file" ]] || fail "Missing screenshots/$file. Run make screenshots."
      cp "screenshots/$file" "$set_dir/"
      check_shot "$set_dir/$file" "$sizes"
    done <<< "$shots"
  done <<< "$displays"
done
[[ "${1:-}" != --validate ]] || exit 0

editable_versions
locale=$(primary_locale)
action=--confirm
if [[ -n "${DRY_RUN:-}" ]]; then action=--dry-run; fi
for platform in $platforms; do
  for set_dir in "$stage/$platform/"*; do
    asc screenshots upload --platform "$platform" --version-id "$(cat "$stage/$platform.id")" \
      --locale "$locale" --path "$set_dir" --device-type "${set_dir##*/}" --replace "$action" --output table
  done
done
