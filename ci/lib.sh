# Sourced by the ci scripts. macOS ships bash 3.2, so no mapfile or associative arrays.

cd "$(dirname "${BASH_SOURCE[0]}")/.."

PLUGINS=$(ls Sources)
SWIFTGODOT_FRAMEWORKS="SwiftGodotRuntime"
FAILED=0

fail() {
	echo "::error::$*"
	FAILED=1
}

# The first framework bundle named $1 under the given roots, or nothing.
# Output paths differ between xcodebuild, swift build and SwiftPM's binary artifacts directory, so search rather than hardcode.
find_framework() {
	local name=$1
	shift
	local hits
	hits=$(find "$@" -type d -name "$name.framework" -not -path '*/Versions/*' 2>/dev/null || true)
	echo "${hits%%$'\n'*}"
}

version_le() {
	awk -v a="$1" -v b="$2" 'BEGIN { split(a, x, "."); split(b, y, "."); exit !(x[1] < y[1] || (x[1] == y[1] && x[2] + 0 <= y[2] + 0)) }'
}
