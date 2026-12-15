#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/asc.sh
[[ $# == 0 || ( $# == 1 && "$1" == --validate ) ]] || fail "Usage: $0 [--validate]"

# Session.privacyPolicy opens the same page with the .html suffix.
jq -e '(.privacyPolicyUrl | rtrimstr(".html")) == "https://satvis.space/data/privacy"' metadata/app-info/en-US.json >/dev/null ||
  fail "Check the en-US privacy URL against the app's privacy policy"

for platform in $platforms; do
  target "$platform" upload
  listing="$stage/$name"
  [[ -s metadata/app-info/en-US.json && -s "metadata/$name/$version/en-US.json" ]] ||
    fail "Missing en-US metadata for $name $version"
  mkdir -p "$listing/version"
  cp -R metadata/app-info "$listing/"
  cp -R "metadata/$name/$version" "$listing/version/"
  echo "$name $version"
  asc metadata validate --dir "$listing" --output table
done
[[ "${1:-}" != --validate ]] || exit 0

editable_versions
for platform in $platforms; do
  target "$platform" upload
  # The app info is shared. Push it exactly once.
  if [[ "$platform" != "${platforms%% *}" ]]; then rm -r "$stage/$name/app-info"; fi
  asc metadata push --platform "$platform" --version "$version" --dir "$stage/$name" ${DRY_RUN:+--dry-run} --output table
done
