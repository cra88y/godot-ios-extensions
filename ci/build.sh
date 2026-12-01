#!/bin/bash
# Builds every plugin in Sources/ and collects it with the prebuilt SwiftGodot frameworks it links into out/<platform>.
# The iOS build is also zipped in the addons layout the .gdextension paths expect, so adopting it is a straight copy.
set -euo pipefail
source "$(dirname "$0")/lib.sh"

platform=${1:?usage: ci/build.sh ios|macos}
out="out/$platform"
rm -rf "$out"
mkdir -p "$out"

collect_frameworks() {
	for name in "$@"; do
		local fw
		fw=$(find_framework "$name" "${SEARCH_ROOTS[@]}")
		if [ -z "$fw" ]; then
			fail "$name.framework was not produced under ${SEARCH_ROOTS[*]}"
			continue
		fi
		cp -R "$fw" "$out/"
	done
}

package_ios() {
	local stage=out/package deps=""
	rm -rf "$stage" out/godot-ios-extensions-ios.zip
	mkdir -p "$stage/ios"
	cp -R "$out"/*.framework "$stage/ios/"
	for name in $SWIFTGODOT_FRAMEWORKS; do
		deps="$deps${deps:+, }\"ios/$name.framework\" : \"\""
	done
	for plugin in $PLUGINS; do
		cat > "$stage/$plugin.gdextension" <<EOF
[configuration]
entry_symbol = "swift_entry_point"
compatibility_minimum = "4.7"

[libraries]
ios.release = "ios/$plugin.framework"
ios.debug = "ios/$plugin.framework"

[dependencies]
ios.release = {$deps}
ios.debug = {$deps}
EOF
	done
	(cd "$stage" && zip -qry ../godot-ios-extensions-ios.zip .)
}

case "$platform" in
ios)
	xcodebuild build \
		-scheme "iOS Plugins-Package" \
		-destination 'generic/platform=iOS' \
		-derivedDataPath .build/ios \
		-clonedSourcePackagesDirPath .build/spm \
		-configuration Release \
		-skipPackagePluginValidation \
		-skipMacroValidation \
		-quiet
	SEARCH_ROOTS=(.build/ios/Build/Products/Release-iphoneos)
	collect_frameworks $PLUGINS $SWIFTGODOT_FRAMEWORKS
	[ $FAILED = 0 ] && package_ios
	;;
macos)
	swift build -c release --scratch-path .build/macos
	bin=$(swift build -c release --scratch-path .build/macos --show-bin-path)
	for name in $PLUGINS; do
		cp "$bin/lib$name.dylib" "$out/" || fail "lib$name.dylib was not produced in $bin"
	done
	SEARCH_ROOTS=("$bin" .build/macos/artifacts)
	collect_frameworks $SWIFTGODOT_FRAMEWORKS
	;;
*)
	echo "::error::unknown platform $platform"
	exit 1
	;;
esac

ls -la "$out"
exit $FAILED
