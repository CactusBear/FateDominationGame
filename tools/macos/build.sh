#!/bin/bash
set -euo pipefail
godot=$1
out=$2
[[ $out = /* && $out != "$PWD"/* && ! -e $out ]]
mkdir -p "$out/project/addons" "$out/project/server"
project=$out/project
app=$out/FateDomination.app
# Only build from the disposable copy. No editor plug-ins or local player state.
cp -R assets scripts json_maker icon.svg icon.svg.import "$project/"
cp -R server/{native,scenes,scripts,config} "$project/server/"
cp -R addons/{fate_archive_read,webrtc_native} "$project/addons/"
# WebRTC ships a flat framework with a .dylib executable. Use the library
# directly so codesign validates an ordinary Mach-O on both architectures.
rtc=$project/addons/webrtc_native
for mode in debug release; do
  base="libwebrtc_native.macos.template_${mode}.universal"
  cp "$rtc/lib/$base.framework/$base.dylib" "$rtc/lib/$base.dylib"
done
sed -i '' '/^macos\./s/\.framework"/.dylib"/' "$rtc/webrtc_native.gdextension"
sed -e '/^_mcp_game_helper=/d' -e '/^version_control\//d' -e '/^enabled=PackedStringArray("res:\/\/addons\/godot_ai/d' project.godot > "$project/project.godot"
sed -i '' '/^\[rendering\]$/a\
textures/vram_compression/import_s3tc_bptc=true\
textures/vram_compression/import_etc2_astc=true
' "$project/project.godot"
python3 tools/release/build_date.py "$project/project.godot"
cp tools/macos/client.cfg "$project/export_presets.cfg"
cp tools/macos/check.gd.txt "$out/check.gd"
"$godot" --headless --path "$project" --import
"$godot" --headless --path "$project" --export-release 'macOS Playtest' "$app"
resources=$app/Contents/Resources
mkdir -p "$resources/data" "$resources/Licenses"
rsync -a --include='*/' --include='*.json' --include='*.png' --exclude='*' data/ "$resources/data/"
cp addons/webrtc_native/LICENSE.* "$resources/Licenses/"
cp server/native/fate_server_signals/LICENSE.md "$resources/Licenses/signals.md"
cp addons/fate_archive_read/LICENSE.md "$resources/Licenses/archive.md"
for dylib in "$app"/Contents/Frameworks/*.dylib; do
  [[ -f $dylib ]] || continue
  lipo "$dylib" -verify_arch arm64 x86_64
  codesign --force --sign - "$dylib"
done
for framework in "$app"/Contents/Frameworks/*.framework; do
  [[ -d $framework ]] || continue
  codesign --force --sign - "$framework"
done
codesign --force --sign - "$app"
ditto -c -k --keepParent "$app" "$out/FateDomination.zip"
ditto -xk "$out/FateDomination.zip" "$out/check"
app=$out/check/FateDomination.app
codesign --verify --deep --strict --verbose=2 "$app"
exe=$app/Contents/MacOS/$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$app/Contents/Info.plist")
lipo "$exe" -verify_arch arm64 x86_64
"$exe" --headless --quit-after 60 2>&1 | tee "$out/startup.log"
if grep -E 'SCRIPT ERROR:|^ERROR:|GDExtension.*failed' "$out/startup.log"; then exit 1; fi
installed="$HOME/Library/Application Support/FateDomination/data"
test -s "$installed/selection_modes.json"
for definition in "$resources"/data/{game_modes,maps,rulesets}/*.json; do
  cmp "$definition" "$installed/${definition#"$resources/data/"}"
done
# Official release templates can ignore --script. Run the external probe in
# the matching engine, using the archived executable for worker supervision.
cp -R "$app/Contents/Resources/data" "$project/data"
FATE_CHECK_EXE="$exe" "$godot" --headless --path "$project" --script "$out/check.gd" --quit-after 600 2>&1 | tee "$out/probe.log"
grep -q '^MACOS_CLIENT_OK' "$out/probe.log"
codesign --verify --deep --strict "$app"
