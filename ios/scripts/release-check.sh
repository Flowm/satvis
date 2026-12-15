#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/asc.sh

result=0
for platform in $platforms; do
  (
    target "$platform" release
    asc --read-only validate --platform "$platform" --version "$version" --check-urls --output table
  ) || result=1
done
exit "$result"
