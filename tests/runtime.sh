#!/usr/bin/env bash
# Exercise real Environment Modules with a tiny fake Pixi/package installation.
# Scientific imports and the real cache are checked by scripts/jobfs-test.pbs.
set -euo pipefail
core=${1:-py313}
export TEST_CORE="$core"
repo=$(cd "$(dirname "$0")/.." && pwd -P)
temp=$(mktemp -d /tmp/access-analysis-pixi-runtime.XXXXXX)
trap 'rm -rf -- "$temp"' EXIT

if ! type module >/dev/null 2>&1; then
    source "${MODULES_INIT:-/usr/share/modules/init/bash}"
fi
module purge
unset CONFIG_FILE PBS_JOBFS PBS_JOBID PYTHONPATH PYTHONHOME
export TEST_PYTHON
TEST_PYTHON=$(command -v python3)
export TEST_INSTALLS="$temp/installs"
export TEST_IMPORTS="$temp/imports"
export TEST_PYTHON_SHIM="$temp/python"
export ACCESS_PIXI_USAGE_ROOT="$temp/usage"
export PIXI_SESSION_ROOT="$temp/saved sessions"
unset PIXI_SESSION_PROJECT
mkdir -p "$ACCESS_PIXI_USAGE_ROOT/are-pixi-$core"
: > "$TEST_INSTALLS"
: > "$TEST_IMPORTS"
release="$temp/release"
mkdir -p "$release/bin" "$temp/contents/project" "$temp/contents/cache" "$temp/modulefiles/are-pixi"
cp "$repo/runtime/prepare-jobfs.sh" "$repo/runtime/are-prescript.sh" "$repo/runtime/pixi-jobfs-wrapper" "$repo/runtime/select-core.sh" "$release/bin/"
cp "$repo/runtime/prepare-cache.sh" "$repo/runtime/launch-kernel.sh" "$release/bin/"
cp "$repo/runtime/install-usage.py" "$repo/runtime/_access_pixi_usage.py" "$release/bin/"
cp "$repo/pixi.toml" "$repo/pixi.lock" "$temp/contents/project/"
printf 'cached package fixture\n' > "$temp/contents/cache/package"
tar -C "$temp/contents" -czf "$release/archive.tar.gz" cache project
cat > "$release/bin/pixi" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
trap 'printf "Fixture installer failed at line %s\n" "$LINENO" >&2' ERR
[[ $* == "install --locked --manifest-path "* ]]
[[ $PIXI_OFFLINE == true && $PYTHONNOUSERSITE == 1 ]]
[[ ! ${PYTHONPATH+x} && ! ${PYTHONHOME+x} ]]
[[ -f $PIXI_CACHE_DIR/package && -d $PIXI_HOME && -d $TMPDIR && -d $MPLCONFIGDIR ]]
printf 'install\n' >> "$TEST_INSTALLS"
[[ ${TEST_FAIL_INSTALL:-0} != 1 ]] || exit 17
manifest=$4
[[ $5 == --environment && $6 =~ ^py31[345]$ ]]
install_core=$6
envs=$("$TEST_PYTHON" - "$manifest" <<'PY'
import os, pathlib, sys, tomllib
project = pathlib.Path(sys.argv[1]).parent
assert project.is_relative_to(pathlib.Path(os.environ['PIXI_SESSION_ROOT']).resolve())
config = tomllib.loads((project / '.pixi/config.toml').read_text())
envs = pathlib.Path(config['detached-environments']) / 'fixture' / 'envs'
assert envs.is_relative_to(pathlib.Path(os.environ['PBS_JOBFS']))
print(envs)
PY
)
mkdir -p "$envs"
ln -sfn "$envs" "${manifest%/*}/.pixi/envs"
"$TEST_PYTHON" -m venv --without-pip "${manifest%/*}/.pixi/envs/$install_core"
ln -s "$TEST_PYTHON" "${manifest%/*}/.pixi/envs/$install_core/bin/python-real"
rm "${manifest%/*}/.pixi/envs/$install_core/bin/python"
cp "$TEST_PYTHON_SHIM" "${manifest%/*}/.pixi/envs/$install_core/bin/python"
ln -sf python "${manifest%/*}/.pixi/envs/$install_core/bin/python3"
SH
cat > "$TEST_PYTHON_SHIM" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
if [[ ${1:-} == -m && ${2:-} == ipykernel_launcher ]]; then
    exec "$(dirname "$0")/python-real" -c 'import json, os, sys; print(json.dumps({"prefix": sys.prefix, "env": dict(os.environ)}))'
else
    exec "$(dirname "$0")/python-real" "$@"
fi
SH
cat > "$release/bin/import-check.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf 'imports\n' >> "$TEST_IMPORTS"
[[ ${TEST_FAIL_IMPORT:-0} != 1 ]] || exit 18
[[ $ACCESS_PIXI_USAGE_DISABLED == 1 ]]
"$1" -c 'import os; assert os.environ["PYTHONNOUSERSITE"] == "1"'
SH
chmod 755 "$release/bin/"* "$TEST_PYTHON_SHIM"
(
    cd "$release"
    sha256sum archive.tar.gz > archive.tar.gz.sha256
    sha256sum bin/pixi > pixi.sha256
)
sed -e "s|@RELEASE@|$release|g" -e "s|@CORE@|$core|g" "$repo/runtime/modulefile.tcl.in" > "$temp/modulefiles/are-pixi/test"
module use "$temp/modulefiles"

# Display and login-shell loads must not prepare an environment.
module display are-pixi/test
if module load are-pixi/test; then
    echo 'Module loaded outside PBS' >&2; exit 1
fi
test ! -s "$TEST_INSTALLS"

(
    export PBS_JOBID=batch-test PBS_JOBFS="$temp/batch"
    export PYTHONPATH=/unwanted/python PYTHONHOME=/unwanted/home
    module display are-pixi/test
    test ! -d "$PBS_JOBFS"
    module load are-pixi/test
    test "$(command -v python)" = "$PIXI_JOBFS_PROJECT/.pixi/envs/$core/bin/python"
    test "$(command -v python3)" = "$PIXI_JOBFS_PROJECT/.pixi/envs/$core/bin/python3"
    test "$(command -v pixi)" = "$PBS_JOBFS/are-pixi-$core/bin/pixi"
    test "$PIXI_JOBFS_CORE" = "$core"
    test "$PIXI_REAL" = "$release/bin/pixi"
    test "$PIXI_SESSION_PROJECT" = "$(readlink -e "$PIXI_JOBFS_PROJECT")"
    [[ $PIXI_SESSION_PROJECT == "$PIXI_SESSION_ROOT/batch-test/$core-"* ]]
    [[ $(readlink -f "$PIXI_SESSION_PROJECT/.pixi/envs") == "$PBS_JOBFS/"* ]]
    test "$(stat -c %a "$PIXI_SESSION_PROJECT")" = 700
    test "$(head -n 1 "$PIXI_SESSION_PROJECT/session-info.txt")" = "release=$release"
    test "$PIXI_OFFLINE" = true
    test -z "${PYTHONPATH+x}${PYTHONHOME+x}"
    test -z "$(find "$ACCESS_PIXI_USAGE_ROOT" -name imports.jsonl -print)"
    python -c 'import os; assert os.environ["PIXI_CACHE_DIR"].startswith(os.environ["PBS_JOBFS"])'
    user=$(id -un)
    test "$(wc -l < "$ACCESS_PIXI_USAGE_ROOT/are-pixi-$core/$user/imports.jsonl")" -eq 1
    test ! -e "$PBS_JOBFS/are-pixi-$core/kernels"
    test -s "$PBS_JOBFS/are-pixi-$core/startup.log"
    printf '\n# user addition\n' >> "$PIXI_JOBFS_PROJECT/pixi.toml"
    cp "$PIXI_JOBFS_PROJECT/pixi.toml" "$temp/added.toml"
    module unload are-pixi/test
    [[ $(command -v python || true) != "$PBS_JOBFS/are-pixi-$core/"* ]]
    test -z "${PIXI_JOBFS_PROJECT+x}${PIXI_SESSION_PROJECT+x}${PIXI_JOBFS_CORE+x}${PIXI_REAL+x}${PIXI_OFFLINE+x}"
    # A changed preference must not redirect a session that already exists.
    export PIXI_SESSION_ROOT="$temp/changed-root"
    module load are-pixi/test
    cmp "$temp/added.toml" "$PIXI_JOBFS_PROJECT/pixi.toml"
    test "$(wc -l < "$TEST_INSTALLS")" -eq 1
    test "$(wc -l < "$TEST_IMPORTS")" -eq 1
)

# A failed load must terminate a normal set -e batch script before its payload.
export PBS_JOBID=failure-test PBS_JOBFS="$temp/failure" TEST_FAIL_INSTALL=1
if bash -e -c 'module load are-pixi/test; touch "$PBS_JOBFS/payload-ran"'; then
    echo 'Batch script continued after installation failed' >&2; exit 1
fi
test ! -e "$PBS_JOBFS/payload-ran"
test ! -e "$PBS_JOBFS/are-pixi-$core/.ready"
failed_project=$(readlink -e "$PBS_JOBFS/are-pixi-$core/project")
printf '\n# retained after failed installation\n' >> "$failed_project/pixi.toml"
cp "$failed_project/pixi.toml" "$temp/failed.toml"
unset TEST_FAIL_INSTALL
(
    module load are-pixi/test
    test -f "$PBS_JOBFS/are-pixi-$core/.ready"
    test "$PIXI_SESSION_PROJECT" = "$failed_project"
    cmp "$temp/failed.toml" "$PIXI_SESSION_PROJECT/pixi.toml"
)

(
    export PBS_JOBFS="$temp/import-failure" TEST_FAIL_IMPORT=1
    if module load are-pixi/test; then
        echo 'Module accepted failed imports' >&2; exit 1
    fi
    test ! -e "$PBS_JOBFS/are-pixi-$core/.ready"
    test -z "${PIXI_JOBFS_PROJECT+x}"
)

# Check both checksum failures before the installer can run.
for target in archive.tar.gz bin/pixi; do
    cp "$release/$target" "$temp/original"
    printf 'corruption\n' >> "$release/$target"
    (
        export PBS_JOBFS="$temp/corrupt-${target##*/}"
        before=$(wc -l < "$TEST_INSTALLS")
        if module load are-pixi/test; then
            echo "Module accepted corrupt $target" >&2; exit 1
        fi
        test "$(wc -l < "$TEST_INSTALLS")" -eq "$before"
        test ! -e "$PBS_JOBFS/are-pixi-$core/.ready"
    )
    cp "$temp/original" "$release/$target"
done

# Another release must not overwrite the live environment or its additions.
cp -a "$release" "$temp/other-release"
(
    export PBS_JOBFS="$temp/batch"
    if "$temp/other-release/bin/prepare-jobfs.sh" "$core"; then
        echo 'A different release overwrote an existing environment' >&2; exit 1
    fi
    cmp "$temp/added.toml" "$PBS_JOBFS/are-pixi-$core/project/pixi.toml"
)

(
    export PBS_JOBID=are-test PBS_JOBFS="$temp/are" CONFIG_FILE="$temp/jupyter.py"
    export ACCESS_PIXI_USAGE_ROOT="$temp/are-usage"
    mkdir -p "$ACCESS_PIXI_USAGE_ROOT/are-pixi-py313" "$ACCESS_PIXI_USAGE_ROOT/are-pixi-py314" "$ACCESS_PIXI_USAGE_ROOT/are-pixi-py315"
    : > "$CONFIG_FILE"
    server_path=$PATH
    module load are-pixi/test
    test -z "$(find "$ACCESS_PIXI_USAGE_ROOT" -name imports.jsonl -print)"
    test "$PATH" = "$server_path"
    test -z "${PIXI_JOBFS_PROJECT+x}"
    "$TEST_PYTHON" - "$release" <<'PY'
import json, os, pathlib, pwd, subprocess, sys
from concurrent.futures import ThreadPoolExecutor
core = os.environ['TEST_CORE']
work = pathlib.Path(os.environ['PBS_JOBFS']) / f'are-pixi-{core}'
specs = {}
for selected in ('py313', 'py314', 'py315'):
    spec = json.loads((work / f'kernels/share/jupyter/kernels/are-pixi-{selected}/kernel.json').read_text())
    assert spec['argv'] == [sys.argv[1] + '/bin/launch-kernel.sh', selected, '-f', '{connection_file}']
    assert spec['display_name'] == f'Python 3.{selected[3:]} (Pixi JOBFS)'
    assert spec['env']['PYTHONPATH'] == spec['env']['PYTHONHOME'] == ''
    specs[selected] = spec
    selected_work = work.parent / f'are-pixi-{selected}'
    assert (selected_work / '.ready').exists() == (selected == core)
config = pathlib.Path(os.environ['CONFIG_FILE'])
exec(compile(config.read_text(), str(config), 'exec'), {})
assert os.environ['PIXI_JOBFS_PROJECT'] == str(work / 'project')
assert os.environ['PIXI_SESSION_PROJECT'] == str((work / 'project').resolve())
assert os.environ['JUPYTER_PATH'].split(':')[0] == str(work / 'kernels/share/jupyter')
assert os.environ['PATH'].split(':')[0] == str(work / 'bin')
assert os.environ['PATH'].split(':')[1] == str(work / f'project/.pixi/envs/{core}/bin')
assert 'PIXI_OFFLINE' not in os.environ  # ARE additions retain online access.
# Start all choices concurrently, including two starts of an unprepared core.
# The fixture reports the environment seen by the real launched interpreter.
def launch(selected):
    spec = specs[selected]
    result = subprocess.run(spec['argv'][:2], env={**os.environ, **spec['env']},
                            check=True, capture_output=True, text=True)
    payload = json.loads(result.stdout)
    env = payload['env']
    selected_work = work.parent / f'are-pixi-{selected}'
    project = selected_work / 'project'
    assert env['PIXI_JOBFS_CORE'] == selected
    assert env['PIXI_JOBFS_PROJECT'] == str(project)
    assert env['PIXI_SESSION_PROJECT'] == str(project.resolve())
    assert env['PIXI_REAL'] == sys.argv[1] + '/bin/pixi'
    assert pathlib.Path(payload['prefix']).resolve() == (project / f'.pixi/envs/{selected}').resolve()
    assert env['PATH'].split(':')[:2] == [str(selected_work / 'bin'), str(project / f'.pixi/envs/{selected}/bin')]
    assert 'PIXI_OFFLINE' not in env
    assert (selected_work / 'cache').samefile(work.parent / 'are-pixi-shared/cache')
with ThreadPoolExecutor(max_workers=4) as pool:
    list(pool.map(launch, ['py313', 'py314', 'py315', 'py315']))
for selected in specs:
    log = pathlib.Path(os.environ['ACCESS_PIXI_USAGE_ROOT']) / f'are-pixi-{selected}' / pwd.getpwuid(os.getuid()).pw_name / 'imports.jsonl'
    assert len(log.read_text().splitlines()) == 1
# Restart preserves per-kernel additions and does not reinstall a ready core.
before = pathlib.Path(os.environ['TEST_INSTALLS']).read_text()
saved = work.parent / 'are-pixi-py314/project/pixi.toml'
saved.write_text(saved.read_text() + '\n# kernel addition\n')
launch('py314')
assert saved.read_text().endswith('# kernel addition\n')
assert pathlib.Path(os.environ['TEST_INSTALLS']).read_text() == before
PY
    module unload are-pixi/test
    test "$PATH" = "$server_path"
)
(
    export PBS_JOBFS="$temp/invalid-are" CONFIG_FILE="$temp/missing-config"
    if module load are-pixi/test; then
        echo 'Module ignored a missing ARE config' >&2; exit 1
    fi
    test ! -d "$PBS_JOBFS"
)

# Reject nonpersistent paths, including symlinks, and unavailable storage.
for kind in jobfs linked-jobfs relative unavailable; do
    (
        export PBS_JOBFS="$temp/rejected-$kind"
        case "$kind" in
            jobfs) export PIXI_SESSION_ROOT="$PBS_JOBFS/saved" ;;
            linked-jobfs)
                mkdir -p "$PBS_JOBFS"
                ln -s "$PBS_JOBFS" "$temp/jobfs-link"
                export PIXI_SESSION_ROOT="$temp/jobfs-link/saved" ;;
            relative) export PIXI_SESSION_ROOT=relative ;;
            unavailable)
                touch "$temp/not-a-directory"
                export PIXI_SESSION_ROOT="$temp/not-a-directory/saved" ;;
        esac
        before=$(wc -l < "$TEST_INSTALLS")
        if module load are-pixi/test; then
            echo "Module accepted $kind session storage" >&2; exit 1
        fi
        test ! -e "$PBS_JOBFS/are-pixi-$core/.ready"
        test "$(wc -l < "$TEST_INSTALLS")" -eq "$before"
    )
done

# Separate allocations, even with a reused scheduler ID, cannot overwrite files.
first_project=$(readlink -e "$temp/batch/are-pixi-$core/project")
(
    export PBS_JOBID=batch-test PBS_JOBFS="$temp/second-batch"
    module load are-pixi/test
    test "$PIXI_SESSION_PROJECT" != "$first_project"
    cmp "$repo/pixi.toml" "$PIXI_SESSION_PROJECT/pixi.toml"
)
cmp "$temp/added.toml" "$first_project/pixi.toml"
cp "$first_project/pixi.lock" "$temp/saved.lock"
# Simulate allocation cleanup: both live files must survive without a logout hook.
rm -rf -- "$temp/batch"
cmp "$temp/added.toml" "$first_project/pixi.toml"
cmp "$temp/saved.lock" "$first_project/pixi.lock"
test ! -e "$first_project/.pixi/envs"
printf 'PBS and ARE runtime integration checks passed: %s\n' "$core"
