#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

name="Git Assistant"
bundle="app.gitassistant.local"
configuration=release
build="$PWD/.build"
out="$PWD/dist"
extra=()
case "${1:-}" in
  --verify-ui)
    name="Git Assistant QA"
    bundle="app.gitassistant.local.verify"
    configuration=debug
    if [[ "${GA_VERIFY_PERFORMANCE:-0}" == 1 ]]; then configuration=release; fi
    build="${GA_VERIFY_BUILD:-$build}"
    out="$build/Verification"
    extra+=(--scratch-path "$build")
    extra+=(-Xswiftc -DGA_VERIFY)
    ;;
  "") ;;
  *) echo "Usage: Scripts/package.sh [--verify-ui]" >&2; exit 2 ;;
esac
mkdir -p "$out" "$build"/{clang-cache,swift-cache,package-cache,config,security}
export CLANG_MODULE_CACHE_PATH="$build/clang-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$build/swift-cache"
options=(-c "$configuration" --cache-path "$build/package-cache" --config-path "$build/config" --security-path "$build/security")
if [[ "${GA_LOCAL_SANDBOX:-0}" == 1 ]]; then options+=(--disable-sandbox); fi
if [[ "${1:-}" == --verify-ui ]]; then options+=("${extra[@]}"); fi
swift build "${options[@]}" --product GitAssistant
bin=$(swift build "${options[@]}" --show-bin-path)
temp=$(mktemp -d "$build/Package.XXXXXXXX")
trap 'rm -rf "$temp"' EXIT
app="$temp/$name.app"
contents="$app/Contents"
resources="$contents/Resources"
mkdir -p "$contents/MacOS" "$resources"
cp "$bin/GitAssistant" "$contents/MacOS/GitAssistant"
if [[ "$configuration" == release ]]; then
  /usr/bin/strip -x "$contents/MacOS/GitAssistant"
fi
# The largest in-window logo is 70 pt. Keep the full artwork for the Dock icon below.
/usr/bin/sips --resampleHeightWidthMax 256 Resources/Squirrel.png --out "$resources/Squirrel.png" >/dev/null
icon="$build/Squirrel.icns"
if [[ ! -s "$icon" || Resources/Squirrel.png -nt "$icon" || Scripts/Icon.swift -nt "$icon" ]]; then
  swift -module-cache-path "$CLANG_MODULE_CACHE_PATH" Scripts/Icon.swift Resources/Squirrel.png "$temp/Squirrel.iconset"
  /usr/bin/iconutil -c icns "$temp/Squirrel.iconset" -o "$icon"
fi
cp "$icon" "$resources/"
cat > "$contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>$bundle</string>
  <key>CFBundleName</key><string>$name</string>
  <key>CFBundleDisplayName</key><string>$name</string>
  <key>CFBundleExecutable</key><string>GitAssistant</string>
  <key>CFBundleIconFile</key><string>Squirrel.icns</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleDevelopmentRegion</key><string>zh_CN</string>
  <key>CFBundleLocalizations</key><array><string>zh-Hans</string></array>
  <key>CFBundleShortVersionString</key><string>1.7.2</string>
  <key>CFBundleVersion</key><string>13</string>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSSupportsAutomaticGraphicsSwitching</key><true/>
</dict>
</plist>
PLIST
/usr/bin/plutil -lint "$contents/Info.plist"
/usr/bin/codesign --force --sign - --timestamp=none "$app"
/usr/bin/codesign --verify --deep --strict "$app"
dest="$out/$name.app"
if [[ -e "$dest" ]]; then
  [[ -d "$dest" && ! -L "$dest" && "$(/usr/bin/plutil -extract CFBundleIdentifier raw "$dest/Contents/Info.plist")" == "$bundle" ]] || {
    echo "Existing output is not a matching Git Assistant bundle: $dest" >&2; exit 1
  }
  mv "$dest" "$temp/previous.app"
fi
if ! mv "$app" "$dest"; then
  if [[ -d "$temp/previous.app" ]]; then mv "$temp/previous.app" "$dest"; fi
  exit 1
fi
printf 'Built %s\n' "$dest"
