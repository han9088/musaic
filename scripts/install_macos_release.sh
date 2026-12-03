#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

if [[ "$(uname -s)" != Darwin ]]; then
  printf 'Run this script on macOS.\n' >&2
  exit 1
fi

destination="${1:-/Applications}"
mkdir -p "$destination"
destination="$(cd "$destination" && pwd -P)"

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

# Local updates need a stable signing identity for macOS to keep Input Monitoring access.
team="${MUSAIC_MACOS_DEVELOPMENT_TEAM:-}"
if [[ -z "$team" && -d "$target" ]]; then
  team="$(codesign -dv "$target" 2>&1 | sed -nE 's/^TeamIdentifier=([A-Z0-9]{10})$/\1/p')"
fi
if [[ -n "$team" ]]; then
  if [[ ! "$team" =~ ^[A-Z0-9]{10}$ ]]; then
    printf 'Invalid Apple development team ID.\n' >&2
    exit 1
  fi
  if [[ -z "${XCODE_XCCONFIG_FILE:-}" ]]; then
    printf 'DEVELOPMENT_TEAM = %s\nCODE_SIGN_IDENTITY = Apple Development\n' "$team" > "$stage/Signing.xcconfig"
    export XCODE_XCCONFIG_FILE="$stage/Signing.xcconfig"
  fi
fi
mise exec -- flutter build macos --release
ditto "$app" "$stage/Musaic.app"
codesign --verify --deep --strict "$stage/Musaic.app"
if [[ -n "$team" ]]; then
  codesign --verify -R="anchor apple generic and certificate leaf[subject.OU] = \"$team\"" "$stage/Musaic.app"
fi

if [[ -e "$target" || -L "$target" ]]; then
  mv "$target" "$stage/previous.app"
fi
mv "$stage/Musaic.app" "$target"
printf 'Installed Release: %s\n' "$target"
