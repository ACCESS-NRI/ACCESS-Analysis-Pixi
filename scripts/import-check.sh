#!/usr/bin/env bash
set -euo pipefail
export ACCESS_PIXI_USAGE_DISABLED=1
"${1:?Python path required}" - "${2:-py313}" <<'PY'
from importlib.metadata import distribution, entry_points, version
from packaging.requirements import Requirement
import sys
import ipykernel, IPython, numpy, scipy, pandas, xarray, matplotlib, skimage, sklearn, networkx, zarr
core = sys.argv[1]
assert core in ('py313', 'py314', 'py315'), core
assert sys.version_info[:2] == (3, int(core[3:])), sys.version
if core in ('py313', 'py314'):
    import intake, access_nri_intake, intake_esm, netCDF4
    # Check catalog registration without opening Gadi data or making a network request.
    assert any(ep.name == 'access_nri' for ep in entry_points(group='intake.catalogs'))
    # Exercise discovery too: importing Intake alone misses its distutils path.
    assert 'access_nri' in list(intake.cat)
if core == 'py313':
    import access_moppy
    assert entry_points(group='console_scripts', name='moppy-cmorise')
    # A successful import alone misses lazy CMIP7 dependencies absent from
    # some conda recipes. Check the package's own installed requirements too.
    for raw in distribution('access-moppy').requires or []:
        requirement = Requirement(raw)
        if requirement.marker and not requirement.marker.evaluate({'extra': ''}):
            continue
        installed = version(requirement.name)
        assert not requirement.specifier or installed in requirement.specifier, (raw, installed)
print('imports passed:', core, sys.executable)
for package in ('numpy', 'scipy', 'pandas', 'xarray', 'matplotlib', 'scikit-image', 'scikit-learn', 'networkx'):
    print(f'{package}={version(package)}')
PY
