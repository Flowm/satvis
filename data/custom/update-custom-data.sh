#!/usr/bin/env bash
set -u
unset CDPATH
shopt -u dotglob nocasematch

script_dir=$(dirname -- "$0") || exit 1
cd -P -- "$script_dir" || exit 1
[[ $PWD == */data/custom ]] || exit 1

# Run each plugin's sync.sh to collect its data into data/custom/dist, which
# vite.config.ts copies into data/ at build time.
DATA_DIR="${PWD%/*}"
OUT_DIR="$PWD/dist"

mkdir -p ./dist || exit 1
(
  cd -P ./dist || exit 1
  if [[ $PWD != "$OUT_DIR" ]]; then
    echo "Refusing to clean $PWD (expected $OUT_DIR)" >&2
    exit 1
  fi
  rm -rf -- ./*
) || exit 1

for dir in */; do
  sync=${dir}sync.sh
  if [ -f "$sync" ]; then
    echo "Running $sync"
    bash "$sync" "$DATA_DIR" "$OUT_DIR"
  fi
done

exit 0
