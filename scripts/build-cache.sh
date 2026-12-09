#!/usr/bin/env bash
# Build a portable package cache on the connected CI runner. Gadi validates it on JOBFS.
set -Eeuo pipefail
umask 022
: "${BUILD_RUN_DIR:?}"
repo="$BUILD_RUN_DIR/repo"
work="$BUILD_RUN_DIR/work"
artifact="$BUILD_RUN_DIR/artifact"
status="$BUILD_RUN_DIR/status"
finish() { rc=$?; printf '%s\n' "$rc" > "$status"; exit "$rc"; }
trap finish EXIT
trap 'printf "failed line=%s command=%s\n" "$LINENO" "$BASH_COMMAND" >&2' ERR
source "$repo/config/pins.env"
PIXI_SOURCE="$repo/.bootstrap/pixi"
test -d "$repo" && test -f "$repo/pixi.lock"
test ! -e "$status"
mkdir -p "$work/project" "$work/cache" "$work/tmp" "$work/xdg" "$work/pixi-home" "$artifact/bin"
printf '%s  %s\n' "$PIXI_SHA256" "$PIXI_SOURCE" | sha256sum -c -
test "$("$PIXI_SOURCE" --version)" = "pixi $PIXI_VERSION"
cp "$PIXI_SOURCE" "$artifact/bin/pixi"
chmod 755 "$artifact/bin/pixi"
cp "$repo/pixi.toml" "$work/project/pixi.toml"
cp "$repo/pixi.lock" "$work/project/pixi.lock"
export PIXI_CACHE_DIR="$work/cache" PIXI_HOME="$work/pixi-home" TMPDIR="$work/tmp" XDG_CACHE_HOME="$work/xdg"
export PYTHONNOUSERSITE=1 ACCESS_PIXI_USAGE_DISABLED=1
unset PYTHONPATH PYTHONHOME PIXI_OFFLINE
for core in py313 py314 py315; do
    "$artifact/bin/pixi" install --locked --manifest-path "$work/project/pixi.toml" --environment "$core"
    "$repo/scripts/import-check.sh" "$work/project/.pixi/envs/$core/bin/python" "$core"
done
rm -rf "$work/project/.pixi"
tar -C "$work" -czf "$artifact/archive.tar.gz" cache project/pixi.toml project/pixi.lock
( cd "$artifact" && sha256sum archive.tar.gz > archive.tar.gz.sha256 && sha256sum bin/pixi > pixi.sha256 )

# Runtime entry points accompany the archive; installed environments do not.
install -m 0755 "$repo/runtime/prepare-jobfs.sh" "$repo/runtime/are-prescript.sh" \
  "$repo/runtime/prepare-cache.sh" "$repo/runtime/launch-kernel.sh" \
  "$repo/runtime/select-core.sh" "$repo/runtime/pixi-jobfs-wrapper" "$repo/scripts/import-check.sh" "$artifact/bin/"
install -m 0644 "$repo/runtime/install-usage.py" "$repo/runtime/_access_pixi_usage.py" "$artifact/bin/"
printf 'cache_build_passed archive_bytes=%s\n' "$(stat -c %s "$artifact/archive.tar.gz")"
[[ $work == "$BUILD_RUN_DIR/work" && -d $work && ! -L $work ]]
rm -rf -- "$work"
