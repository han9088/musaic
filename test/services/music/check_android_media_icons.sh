#!/usr/bin/env bash
# Usage: AAPT2=/path/to/aapt2 bash test/services/music/check_android_media_icons.sh <release.apk>
set -eu

resources=$("${AAPT2:-aapt2}" dump resources "${1:?Pass the release APK}")
for icon in play_arrow pause skip_previous skip_next; do
  if ! grep -Eq "resource 0x[[:xdigit:]]+ drawable/audio_service_${icon}([[:space:]]|$)" <<< "$resources"; then
    echo "Missing playback notification drawable in APK: audio_service_${icon}" >&2
    exit 1
  fi
done
