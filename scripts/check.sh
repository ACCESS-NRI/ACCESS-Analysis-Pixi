#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
source config/pins.env
sha256sum -c <(printf '%s  %s\n%s  %s\n' "$LOCK_SHA256" pixi.lock "$MANIFEST_SHA256" pixi.toml)
test -x scripts/import-check.sh || { echo 'scripts/import-check.sh must be executable' >&2; exit 1; }
for script in scripts/*.sh runtime/*.sh runtime/pixi-jobfs-wrapper scripts/*.pbs tests/*.sh examples/*.pbs; do
    bash -n "$script"
done
python3 - <<'PY'
import pathlib
import re
import tomllib
manifest = tomllib.loads(pathlib.Path('pixi.toml').read_text())
assert manifest['workspace']['platforms'] == ['linux-64']
assert set(manifest['dependencies']) == {'ipykernel', 'ipython', 'numpy', 'scipy', 'pandas', 'xarray', 'matplotlib', 'scikit-image', 'scikit-learn', 'networkx', 'zarr'}
assert manifest['workspace']['channels'] == ['accessnri', 'conda-forge']
assert set(manifest['environments']) == {'default', 'py313', 'py314', 'py315'}
assert manifest['environments']['default'] == manifest['environments']['py313']
assert manifest['environments']['py313']['features'] == ['py313', 'catalog']
assert manifest['environments']['py314'] == ['py314', 'catalog']
assert manifest['environments']['py315'] == ['py315']
assert set(manifest['feature']['catalog']['dependencies']) == {'intake', 'access-nri-intake', 'setuptools'}
assert 'access-moppy' in manifest['feature']['py313']['dependencies']
for core in ('py313', 'py314', 'py315'):
    assert manifest['feature'][core]['dependencies']['python'] == f'3.{core[3:]}.*'
    if core != 'py313':
        assert 'access-moppy' not in manifest['feature'][core]['dependencies']
lock = pathlib.Path('pixi.lock').read_text()
assert lock.startswith('version: 7\n') and 'linux-64' in lock
for core in ('default', 'py313', 'py314', 'py315'):
    block = re.search(rf'^  {core}:\n(.*?)(?=^  \w+:|^packages:)', lock, re.M | re.S)[1]
    minor = '13' if core == 'default' else core[3:]
    assert f'/python-3.{minor}.' in block
    assert ('/access-moppy-' in block) == (core in ('default', 'py313'))
    assert ('/access-nri-intake-' in block) == (core != 'py315')
runtime = pathlib.Path('runtime/are-prescript.sh').read_text()
start = runtime.index("<<'PY'\n") + len("<<'PY'\n")
end = runtime.index('\nPY', start)
compile(runtime[start:end], 'runtime/are-prescript.sh:embedded-python', 'exec')
for path in pathlib.Path('runtime').glob('*.py'):
    compile(path.read_text(), str(path), 'exec')
print('manifest, lock and shell syntax OK')
PY
