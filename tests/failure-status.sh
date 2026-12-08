#!/usr/bin/env bash
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd -P)
temp=$(mktemp -d /tmp/access-analysis-pixi-failure.XXXXXX)
trap 'rm -rf -- "$temp"' EXIT
mkdir -p "$temp/repo/config"
printf 'PIXI_SHA256=0000000000000000000000000000000000000000000000000000000000000000\nPIXI_VERSION=0\n' > "$temp/repo/config/pins.env"
touch "$temp/repo/pixi.lock"
if BUILD_RUN_DIR="$temp" bash "$repo/scripts/build-cache.sh" > "$temp/output" 2>&1; then
    echo 'Unexpected cache build success' >&2; exit 1
fi
test -f "$temp/status"
read -r status < "$temp/status"
[[ $status != 0 ]]
printf 'Cache-build failure status propagated: %s\n' "$status"
