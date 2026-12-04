#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
repo="$PWD"
arch="$(dpkg --print-architecture)"
case "$arch" in
  amd64) flutter_arch=x64 ;;
  arm64) flutter_arch=arm64 ;;
  *) printf 'Unsupported Linux architecture: %s\n' "$arch" >&2; exit 1 ;;
esac

# Flutter uses the version in pubspec.yaml. Sort prereleases before the final
# release in APT, and retain the Flutter build number for package upgrades.
version="$(awk '$1 == "version:" { sub(/-/, "~", $2); print $2; exit }' pubspec.yaml)"
dpkg --validate-version "$version"

flutter build linux --release
bundle="$repo/build/linux/$flutter_arch/release/bundle"
output="$repo/build/linux/deb"
mkdir -p "$output"
stage="$(mktemp -d "$output/.stage.XXXXXXXX")"
trap 'rm -rf -- "$stage"' EXIT
cd "$stage"

package=debian/musaic
app="$package/usr/lib/musaic"
install -d "$app" "$package/DEBIAN" "$package/usr/bin"
cp -a "$bundle/." "$app/"
ln -s ../lib/musaic/musaic "$package/usr/bin/musaic"
install -Dm644 "$repo/linux/packaging/com.deskbtm.musaic.desktop" \
  "$package/usr/share/applications/com.deskbtm.musaic.desktop"
install -Dm644 "$repo/web/icons/Icon-512.png" \
  "$package/usr/share/icons/hicolor/512x512/apps/com.deskbtm.musaic.png"

install -m644 "$repo/linux/packaging/control" debian/control
maintainer="$(sed -n 's/^Maintainer: //p' debian/control)"
cat > debian/changelog <<CHANGELOG
musaic ($version) unstable; urgency=medium

  * Build Musaic $version for Linux.

 -- $maintainer  $(LC_ALL=C date -R)
CHANGELOG

# Also scan the Flutter engine, native assets and every federated plugin.
# Libraries shipped in this same package must resolve inside its private lib/.
elfs=("-e$app/musaic")
while IFS= read -r -d '' library; do
  elfs+=("-e$library")
done < <(find "$app/lib" -type f \( -name '*.so' -o -name '*.so.*' \) -print0)
dpkg-shlibdeps -l"$PWD/$app/lib" -xmusaic "${elfs[@]}"
dpkg-gencontrol -pmusaic -P"$package"
filename="musaic_${version}_${arch}.deb"
dpkg-deb --build --root-owner-group "$package" "$filename"
mv -f -- "$filename" "$output/$filename"
printf '%s\n' "$output/$filename"
