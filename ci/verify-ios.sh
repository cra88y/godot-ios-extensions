#!/bin/bash
# Fails on a package that builds but would be rejected by App Store upload or killed by dyld at launch.
set -euo pipefail
source "$(dirname "$0")/lib.sh"

out=out/ios

# A prebuilt dependency can require a newer iOS than this package declares, and nothing at build time says so.
declared_ios=$(sed -n 's/.*\.iOS(\.v\([0-9_]*\)).*/\1/p' Package.swift | tr _ .)
[ -n "$declared_ios" ] || { echo "::error::no .iOS(.vN) platform in Package.swift"; exit 1; }

for fw in "$out"/*.framework; do
	name=$(basename "$fw" .framework)
	bin="$fw/$name"
	if [ ! -f "$bin" ]; then
		fail "$name.framework has no binary"
		continue
	fi

	archs=$(lipo -archs "$bin")
	case " $archs " in
	*" arm64 "*) ;;
	*) fail "$name has no arm64 slice (has: $archs)" ;;
	esac

	# awk reads to the end: exiting early would SIGPIPE otool and pipefail would fail a good build.
	minos=$(otool -l "$bin" | awk '/LC_BUILD_VERSION/ { found = 1 } found && $1 == "minos" && !minos { minos = $2 } END { print minos }')
	if [ -z "$minos" ] || ! version_le "$minos" "$declared_ios"; then
		fail "$name requires iOS ${minos:-unknown}, the package declares $declared_ios"
	fi

	# A linked framework missing from the package is not a build error; it is a launch crash on device.
	for dep in $(otool -L "$bin" | awk 'NR > 1 && $1 ~ /^@rpath\/[^\/]+\.framework\// { print $1 }'); do
		dep_name=${dep#@rpath/}
		dep_name=${dep_name%%.framework*}
		[ "$dep_name" = "$name" ] && continue
		[ -d "$out/$dep_name.framework" ] || fail "$name links $dep_name.framework, which is not in the package"
	done
	echo "$name: $archs, minos $minos, binary $(du -h "$bin" | cut -f1)"
done

for plugin in $PLUGINS; do
	symbols=$(nm -gU "$out/$plugin.framework/$plugin")
	echo "$symbols" | grep -q ' _swift_entry_point$' \
		|| fail "$plugin does not export swift_entry_point, so Godot cannot load it"
done

exit $FAILED
