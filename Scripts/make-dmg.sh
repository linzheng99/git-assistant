#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

name="Git Assistant"
out="$PWD/dist"
app="$out/$name.app"
info="$app/Contents/Info.plist"
[[ -d "$app" && ! -L "$app" && "$(/usr/bin/plutil -extract CFBundleIdentifier raw "$info")" == app.gitassistant.local ]] || {
  echo "Missing release app. Run ./Scripts/package.sh first." >&2; exit 1
}
version=$(/usr/bin/plutil -extract CFBundleShortVersionString raw "$info")
[[ "$version" =~ ^[0-9]+(\.[0-9]+)*$ ]] || { echo "Invalid app version: $version" >&2; exit 1; }
dest="$out/$name-$version.dmg"
[[ ! -L "$dest" && ( ! -e "$dest" || -f "$dest" ) ]] || { echo "Unexpected output path: $dest" >&2; exit 1; }

temp=$(mktemp -d "$out/.DMG.XXXXXXXX")
trap 'rm -rf "$temp"' EXIT
mkdir "$temp/volume"
/usr/bin/ditto "$app" "$temp/volume/$name.app"
/usr/bin/codesign --verify --deep --strict "$temp/volume/$name.app"
ln -s /Applications "$temp/volume/Applications"
/usr/bin/hdiutil create -volname "$name" -srcfolder "$temp/volume" -fs HFS+ -format UDZO "$temp/image.dmg"
/usr/bin/hdiutil verify "$temp/image.dmg"
mv -f "$temp/image.dmg" "$dest"
printf 'Built %s\n' "$dest"
