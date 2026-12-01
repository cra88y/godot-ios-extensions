#!/bin/bash
# Loads the macOS build into Godot and diffs what registered against the committed api.txt.
# Callers bind by string, so an unintended change here is a silent failure on device; an
# intended one is accepted by committing the regenerated file this run uploads.
set -euo pipefail
source "$(dirname "$0")/lib.sh"

# The engine SwiftGodot 0.99.2 binds against; move it together with the SwiftGodotBinary pin.
godot_version=4.7.1-stable
godot_zip=Godot_v${godot_version}_macos.universal.zip
godot_url=https://github.com/godotengine/godot-builds/releases/download/$godot_version

proj=out/api-project
rm -rf "$proj"
mkdir -p "$proj/macos" "$proj/.godot"
cp out/macos/*.dylib "$proj/macos/"
cp -R out/macos/*.framework "$proj/macos/"
for dylib in "$proj"/macos/*.dylib; do
	# SwiftPM usually sets this rpath already, and adding a duplicate errors harmlessly.
	install_name_tool -add_rpath @loader_path "$dylib" 2>/dev/null || true
	codesign --force --sign - "$dylib"
done

printf 'config_version=5\n' > "$proj/project.godot"
: > "$proj/.godot/extension_list.cfg"
for plugin in $PLUGINS; do
	printf '[configuration]\nentry_symbol = "swift_entry_point"\ncompatibility_minimum = "4.7"\n\n[libraries]\nmacos = "macos/lib%s.dylib"\n' "$plugin" > "$proj/$plugin.gdextension"
	echo "res://$plugin.gdextension" >> "$proj/.godot/extension_list.cfg"
done
cp ci/api_dump.gd "$proj/"

curl -fsSL -o "out/$godot_zip" "$godot_url/$godot_zip"
curl -fsSL -o out/godot-sha512.txt "$godot_url/SHA512-SUMS.txt"
(cd out && grep "  $godot_zip\$" godot-sha512.txt | shasum -a 512 -c -)
unzip -q -o "out/$godot_zip" -d out/godot

out/godot/Godot.app/Contents/MacOS/Godot --headless --path "$proj" --script res://api_dump.gd
cp "$proj/api.txt" out/api.txt

if [ ! -f api.txt ]; then
	echo "::warning::No committed api.txt yet. Review out/api.txt from this run's artifact and commit it as the baseline."
	exit 0
fi
if ! diff -u api.txt out/api.txt; then
	echo "::error::The registered API changed. If intended, commit api.txt from this run's artifact; if not, a caller binding by name will break."
	exit 1
fi
echo "Registered API matches api.txt"
