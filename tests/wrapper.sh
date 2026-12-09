#!/usr/bin/env bash
# A terminal/notebook add must update and install the selected core only.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd -P)
temp=$(mktemp -d /tmp/access-analysis-pixi-wrapper.XXXXXX)
trap 'rm -rf -- "$temp"' EXIT
export PIXI_REAL="$temp/pixi" PIXI_JOBFS_PROJECT="$temp/project" TEST_CALLS="$temp/calls"
unset PIXI_SESSION_PROJECT
mkdir -p "$PIXI_JOBFS_PROJECT"
touch "$PIXI_JOBFS_PROJECT/pixi.toml"
cat > "$PIXI_REAL" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$TEST_CALLS"
[[ ${TEST_FAIL_ADD:-0} != 1 || $1 != add ]]
SH
chmod 755 "$PIXI_REAL"
for core in py313 py314 py315; do
    export PIXI_JOBFS_CORE="$core"
    : > "$TEST_CALLS"
    bash "$repo/runtime/pixi-jobfs-wrapper" add --pypi humanize
    test "$(sed -n '1p' "$TEST_CALLS")" = "add --manifest-path $PIXI_JOBFS_PROJECT/pixi.toml --feature $core --no-install --pypi humanize"
    test "$(sed -n '2p' "$TEST_CALLS")" = "install --locked --manifest-path $PIXI_JOBFS_PROJECT/pixi.toml --environment $core"
    test "$(wc -l < "$TEST_CALLS")" -eq 2
done
: > "$TEST_CALLS"
bash "$repo/runtime/pixi-jobfs-wrapper" add --no-install seaborn
test "$(wc -l < "$TEST_CALLS")" -eq 1
test "$(cat "$TEST_CALLS")" = "add --manifest-path $PIXI_JOBFS_PROJECT/pixi.toml --feature py315 --no-install seaborn"
: > "$TEST_CALLS"
bash "$repo/runtime/pixi-jobfs-wrapper" add --help
test "$(cat "$TEST_CALLS")" = 'add --help'
: > "$TEST_CALLS"
bash "$repo/runtime/pixi-jobfs-wrapper" add --feature py314 seaborn
test "$(sed -n '1p' "$TEST_CALLS")" = "add --manifest-path $PIXI_JOBFS_PROJECT/pixi.toml --no-install --feature py314 seaborn"
: > "$TEST_CALLS"
bash "$repo/runtime/pixi-jobfs-wrapper" add --manifest-path /explicit/pixi.toml seaborn
test "$(cat "$TEST_CALLS")" = 'add --manifest-path /explicit/pixi.toml seaborn'
: > "$TEST_CALLS"
if TEST_FAIL_ADD=1 bash "$repo/runtime/pixi-jobfs-wrapper" add missing-package; then
    echo 'Failed add was accepted' >&2; exit 1
fi
test "$(wc -l < "$TEST_CALLS")" -eq 1
export PIXI_SESSION_PROJECT="$temp/saved session"
mkdir -p "$PIXI_SESSION_PROJECT"
touch "$PIXI_SESSION_PROJECT/pixi.toml"
: > "$TEST_CALLS"
bash "$repo/runtime/pixi-jobfs-wrapper" add seaborn
test "$(sed -n '1p' "$TEST_CALLS")" = "add --manifest-path $PIXI_SESSION_PROJECT/pixi.toml --feature py315 --no-install seaborn"
test "$(sed -n '2p' "$TEST_CALLS")" = "install --locked --manifest-path $PIXI_SESSION_PROJECT/pixi.toml --environment py315"
printf 'Pixi additions target the selected core\n'
