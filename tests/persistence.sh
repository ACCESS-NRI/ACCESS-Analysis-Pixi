#!/usr/bin/env bash
# Exercise the pinned real Pixi with tiny local packages, without network access.
# The Python package is a launcher for the test host's Python, not a scientific core.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd -P)
source "$repo/config/pins.env"
: "${PIXI_TEST_BIN:?Set PIXI_TEST_BIN to the pinned Pixi binary}"
test "$("$PIXI_TEST_BIN" --version)" = "pixi $PIXI_VERSION"
temp=$(mktemp -d /tmp/access-analysis-pixi-persistence.XXXXXX)
trap 'rm -rf -- "$temp"' EXIT
export PIXI_TEST_PYTHON
PIXI_TEST_PYTHON=$(command -v python3)
export PIXI_NO_CONFIG=1 ACCESS_PIXI_USAGE_DISABLED=1
export PIXI_CACHE_DIR="$temp/build/cache" PIXI_HOME="$temp/build/pixi-home"
export XDG_CACHE_HOME="$temp/build/xdg" TMPDIR="$temp/build/tmp"
export PIXI_OFFLINE=false
mkdir -p "$temp/build/project" "$PIXI_HOME" "$XDG_CACHE_HOME" "$TMPDIR"

"$PIXI_TEST_PYTHON" - "$temp" <<'PY'
import hashlib, io, json, pathlib, tarfile, sys
root = pathlib.Path(sys.argv[1])
channel = root / 'channel'
packages = {}
for name, version, filename, content in [
    ('python', '3.13.0', 'bin/python', b'#!/usr/bin/env bash\nexec "$PIXI_TEST_PYTHON" "$@"\n'),
    ('persistence-probe', '1.0', 'share/persistence-probe', b'installed on JOBFS\n'),
]:
    index = dict(name=name, version=version, build='0', build_number=0,
                 subdir='linux-64', depends=[])
    package = channel / 'linux-64' / f'{name}-{version}-0.tar.bz2'
    package.parent.mkdir(parents=True, exist_ok=True)
    with tarfile.open(package, 'w:bz2') as tar:
        for path, data in [('info/index.json', json.dumps(index).encode()),
                           ('info/files', (filename + '\n').encode()), (filename, content)]:
            entry = tarfile.TarInfo(path)
            entry.size, entry.mode = len(data), 0o755 if path == 'bin/python' else 0o644
            tar.addfile(entry, io.BytesIO(data))
    data = package.read_bytes()
    packages[package.name] = dict(index, size=len(data), sha256=hashlib.sha256(data).hexdigest(),
                                 md5=hashlib.md5(data).hexdigest())
for subdir, records in [('linux-64', packages), ('noarch', {})]:
    target = channel / subdir / 'repodata.json'
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(json.dumps({'info': {'subdir': subdir}, 'packages': records}))
(root / 'build/project/pixi.toml').write_text(
    '[workspace]\nname = "persistence-test"\nplatforms = ["linux-64"]\n'
    f'channels = [{json.dumps(channel.as_uri())}]\n'
    '[feature.py313.dependencies]\npython = "3.13.*"\n'
    '[environments]\npy313 = ["py313"]\n'
)
PY
"$PIXI_TEST_BIN" install --manifest-path "$temp/build/project/pixi.toml" -e py313
release="$temp/release"
mkdir -p "$release/bin"
cp "$PIXI_TEST_BIN" "$release/bin/pixi"
cp "$repo/runtime/prepare-jobfs.sh" "$repo/runtime/select-core.sh" \
   "$repo/runtime/prepare-cache.sh" \
   "$repo/runtime/pixi-jobfs-wrapper" "$release/bin/"
printf '#!/usr/bin/env bash\nexit 0\n' > "$release/bin/import-check.sh"
printf '# No usage hook needed for the local fixture.\n' > "$release/bin/install-usage.py"
chmod 755 "$release/bin/"*
tar -C "$temp/build" -czf "$release/archive.tar.gz" cache project/pixi.toml project/pixi.lock
( cd "$release" && sha256sum archive.tar.gz > archive.tar.gz.sha256 && sha256sum bin/pixi > pixi.sha256 )

# Spaces and quotes exercise path handling in the detached-environment config.
export PBS_JOBFS="$temp/jobfs with \"quotes\"" PBS_JOBID='123[4].gadi'
export PIXI_SESSION_ROOT="$temp/persistent sessions"
"$release/bin/prepare-jobfs.sh" py313
work="$PBS_JOBFS/are-pixi-py313"
export PIXI_SESSION_PROJECT
PIXI_SESSION_PROJECT=$(readlink -e "$work/project")
export PIXI_JOBFS_PROJECT="$work/project" PIXI_JOBFS_CORE=py313 PIXI_REAL="$release/bin/pixi"
export PIXI_CACHE_DIR="$work/cache" PIXI_HOME="$work/pixi-home" TMPDIR="$work/tmp"
[[ $PIXI_SESSION_PROJECT == "$PIXI_SESSION_ROOT/123_4_.gadi/py313-"* ]]
[[ $(readlink -f "$PIXI_SESSION_PROJECT/.pixi/envs") == "$work/envs/"* ]]
test "$(stat -c %a "$PIXI_SESSION_PROJECT")" = 700
cp "$PIXI_SESSION_PROJECT/pixi.lock" "$temp/base.lock"
mkdir "$temp/unrelated"
( cd "$temp/unrelated" && "$work/bin/pixi" add persistence-probe )
test -f "$PIXI_SESSION_PROJECT/.pixi/envs/py313/share/persistence-probe"
if cmp -s "$temp/base.lock" "$PIXI_SESSION_PROJECT/pixi.lock"; then
    echo 'Package addition did not update the persistent lock' >&2; exit 1
fi
cp "$PIXI_SESSION_PROJECT/pixi.toml" "$temp/added.toml"
cp "$PIXI_SESSION_PROJECT/pixi.lock" "$temp/added.lock"
"$release/bin/prepare-jobfs.sh" py313
test "$PIXI_SESSION_PROJECT" = "$(readlink -e "$work/project")"
cmp "$temp/added.toml" "$PIXI_SESSION_PROJECT/pixi.toml"
cmp "$temp/added.lock" "$PIXI_SESSION_PROJECT/pixi.lock"
rm -rf -- "$PBS_JOBFS"
cmp "$temp/added.toml" "$PIXI_SESSION_PROJECT/pixi.toml"
cmp "$temp/added.lock" "$PIXI_SESSION_PROJECT/pixi.lock"
test ! -e "$PIXI_SESSION_PROJECT/.pixi/envs"
printf 'Real Pixi additions persist after JOBFS cleanup\n'
