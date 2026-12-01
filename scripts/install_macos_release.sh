#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

if [[ "$(uname -s)" != Darwin ]]; then
  printf 'Run this script on macOS.\n' >&2
  exit 1
fi

destination="${1:-/Applications}"
mkdir -p "$destination"
mise exec -- flutter build macos --release

app="build/macos/Build/Products/Release/Musaic.app"
target="$destination/Musaic.app"
stage="$(mktemp -d "$destination/.musaic-install.XXXXXX")"
cleanup() {
  if [[ -e "$stage/previous.app" && ! -e "$target" ]]; then
    mv "$stage/previous.app" "$target" || return
  fi
  rm -rf "$stage"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

ditto "$app" "$stage/Musaic.app"
codesign --verify --deep --strict "$stage/Musaic.app"

if [[ -e "$target" || -L "$target" ]]; then
  mv "$target" "$stage/previous.app"
fi
mv "$stage/Musaic.app" "$target"
printf 'Installed Release: %s\n' "$target"
