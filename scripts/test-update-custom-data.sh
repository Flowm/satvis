#!/usr/bin/env bash
set -euo pipefail

root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
custom="$root/data/custom"
mkdir -p "$custom/plugin" "$root/outside"
cp data/custom/update-custom-data.sh "$custom/"
cat > "$custom/plugin/sync.sh" <<'EOF'
[[ $1 == "${PWD%/*}" && $2 == "$PWD/dist" ]] && touch "$2/synced"
EOF

touch "$root/outside/keep"
ln -s "$root/outside" "$custom/dist"
if bash "$custom/update-custom-data.sh"; then
  echo "Accepted a symlink to an outside directory" >&2
  exit 1
fi
[[ -f "$root/outside/keep" && ! -e "$root/outside/synced" ]]

unlink "$custom/dist"
bash "$custom/update-custom-data.sh"
[[ -f "$custom/dist/synced" ]]
mkdir "$custom/dist/stale"
touch "$custom/dist/.gitignore"
env BASHOPTS=dotglob bash "$custom/update-custom-data.sh"
[[ ! -e "$custom/dist/stale" && -f "$custom/dist/.gitignore" ]]
