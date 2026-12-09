#!/usr/bin/env bash
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd -P)
if ! type module >/dev/null 2>&1; then
    source "${MODULES_INIT:-/usr/share/modules/init/bash}"
fi
module purge
unset CONFIG_FILE PBS_JOBID PBS_JOBFS
temp=$(mktemp -d /tmp/access-analysis-pixi-smoke.XXXXXX)
cleanup() { find "$temp" -type d -exec chmod u+w {} +; rm -rf -- "$temp"; }
trap cleanup EXIT
root="$temp/release-root"
public="$temp/public/are-pixi"
mkdir -p "$public"
stage="$temp/stage"
mkdir -p "$stage/artifact/bin"
mkdir -p "$root"
printf 'pixi-jobfs-v1\n' > "$root/.pixi-jobfs-release-root"
ln -s "$repo" "$stage/repo"
printf '0\n' > "$stage/status"
printf '0\n' > "$stage/jobfs-status"
printf '#!/bin/sh\nexit 0\n' > "$stage/artifact/bin/pixi"
chmod 755 "$stage/artifact/bin/pixi"
tar -C "$stage" -czf "$stage/artifact/archive.tar.gz" status
( cd "$stage/artifact" && sha256sum archive.tar.gz > archive.tar.gz.sha256 && sha256sum bin/pixi > pixi.sha256 )
first="$(printf 'a%.0s' {1..40})"
second="$(printf 'b%.0s' {1..40})"
for sha in "$first" "$second" "$second"; do
    ALLOW_TEST_ROOT=1 GADI_DEPLOY_ROOT="$root" GADI_PUBLIC_MODULE_DIR="$public" GADI_RUN_DIR="$stage" RELEASE_SHA="$sha" \
      bash "$repo/scripts/deploy.sh"
done
test "$(readlink "$root/modulefiles/are-pixi/current")" = "r-$second"
test -x "$root/releases/r-$second/bin/prepare-jobfs.sh"
test -x "$root/releases/r-$second/bin/select-core.sh"
test -x "$root/releases/r-$second/bin/prepare-cache.sh"
test -x "$root/releases/r-$second/bin/launch-kernel.sh"
cmp "$repo/runtime/install-usage.py" "$root/releases/r-$second/bin/install-usage.py"
cmp "$repo/runtime/_access_pixi_usage.py" "$root/releases/r-$second/bin/_access_pixi_usage.py"
module use "$temp/public"
check_selectors() {
    local expected=$1 core
    for core in py313 py314 py315; do
        PBS_JOBFS="$temp/display" module display "are-pixi/current-$core" > "$temp/display.log" 2>&1
        grep -q "Prepare Pixi $core" "$temp/display.log"
        grep -q "releases/$expected/bin/pixi" "$temp/display.log"
        test -f "$root/modulefiles/are-pixi/$expected-$core"
        test -f "$public/$expected-$core"
    done
    test ! -e "$temp/display"
}
check_selectors "r-$second"
printf '1\n' > "$stage/jobfs-status"
if ALLOW_TEST_ROOT=1 GADI_DEPLOY_ROOT="$root" GADI_RUN_DIR="$stage" RELEASE_SHA="$(printf 'c%.0s' {1..40})" \
    bash "$repo/scripts/deploy.sh" > "$temp/rejected-output" 2>&1; then
    echo 'Failed JOBFS checks were accepted' >&2; exit 1
fi
test "$(readlink "$root/modulefiles/are-pixi/current")" = "r-$second"
printf '0\n' > "$stage/jobfs-status"
cp "$stage/artifact/archive.tar.gz.sha256" "$temp/good.sha256"
printf '%064d  archive.tar.gz\n' 0 > "$stage/artifact/archive.tar.gz.sha256"
if ALLOW_TEST_ROOT=1 GADI_DEPLOY_ROOT="$root" GADI_RUN_DIR="$stage" RELEASE_SHA="$(printf 'c%.0s' {1..40})" \
    bash "$repo/scripts/deploy.sh" > "$temp/rejected-output" 2>&1; then
    echo 'Corrupt archive was accepted' >&2; exit 1
fi
test "$(readlink "$root/modulefiles/are-pixi/current")" = "r-$second"
mv "$temp/good.sha256" "$stage/artifact/archive.tar.gz.sha256"
ALLOW_TEST_ROOT=1 GADI_DEPLOY_ROOT="$root" bash "$root/releases/r-$second/bin/rollback.sh" "r-$first"
test "$(readlink "$root/modulefiles/are-pixi/current")" = "r-$first"
check_selectors "r-$first"
test "$(readlink -f "$public/current")" = "$root/modulefiles/are-pixi/r-$first"
test -f "$root/releases/r-$second/archive.tar.gz"
printf 'local deploy and rollback smoke passed\n'
