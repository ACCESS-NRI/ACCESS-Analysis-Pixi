#!/usr/bin/env bash
# Executed by ARE directly or by the modulefile during module load.
set -Eeuo pipefail
: "${PBS_JOBFS:?Allocate at least 16 GB JOBFS in ARE}"
: "${PBS_JOBID:?ARE PBS allocation required}"
: "${CONFIG_FILE:?ARE Jupyter config required}"
[[ -f $CONFIG_FILE ]] || { echo "Missing ARE config: $CONFIG_FILE" >&2; exit 1; }
release=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
source "$release/bin/select-core.sh" "${1:-py313}"
kernel_root="$work/kernels/share/jupyter/kernels"
"$release/bin/prepare-jobfs.sh" "$core"
mkdir -p "$kernel_root"
exec > >(tee -a "$work/startup.log") 2>&1
export PIXI_CACHE_DIR="$work/cache" PIXI_HOME="$work/pixi-home" TMPDIR="$work/tmp" XDG_CACHE_HOME="$work/xdg-cache"
export MPLCONFIGDIR="$work/matplotlib" PYTHONNOUSERSITE=1
unset PYTHONPATH PYTHONHOME
ACCESS_PIXI_USAGE_DISABLED=1 "$python" - "$work" "$kernel_root" "$CONFIG_FILE" "$release" "$core" <<'PY'
import json, os, pathlib, sys
work, kernel_root, config_file, release, core = sys.argv[1:]
project = pathlib.Path(work) / 'project'
session_project = str(project.resolve(strict=True))
tools_path = f'{work}/bin:{project}/.pixi/envs/{core}/bin:{release}/bin:'
for selected in ('py313', 'py314', 'py315'):
    spec = pathlib.Path(kernel_root) / f'are-pixi-{selected}' / 'kernel.json'
    spec.parent.mkdir(parents=True, exist_ok=True)
    spec.write_text(json.dumps({
        'argv': [f'{release}/bin/launch-kernel.sh', selected, '-f', '{connection_file}'],
        'display_name': f'Python 3.{selected[3:]} (Pixi JOBFS)',
        'language': 'python',
        'env': {'PYTHONNOUSERSITE': '1', 'PYTHONPATH': '', 'PYTHONHOME': ''},
    }, indent=2) + '\n')
config = pathlib.Path(config_file)
with config.open('a') as fh:
    fh.write('\n# Current allocation Pixi kernel\n')
    fh.write('import os as _pixi_os\n')
    for key, value in {
        'PIXI_CACHE_DIR': f'{work}/cache', 'PIXI_HOME': f'{work}/pixi-home',
        'PIXI_JOBFS_PROJECT': str(project),
        'PIXI_SESSION_PROJECT': session_project,
        'PIXI_JOBFS_CORE': core,
        'PIXI_REAL': f'{release}/bin/pixi', 'TMPDIR': f'{work}/tmp',
        'MPLCONFIGDIR': f'{work}/matplotlib', 'XDG_CACHE_HOME': f'{work}/xdg-cache',
    }.items():
        fh.write(f'_pixi_os.environ[{key!r}] = {value!r}\n')
    fh.write(f'_pixi_jupyter = {str(pathlib.Path(kernel_root).parent)!r}\n')
    fh.write('_pixi_old = _pixi_os.environ.get("JUPYTER_PATH")\n')
    fh.write('_pixi_os.environ["JUPYTER_PATH"] = _pixi_jupyter + (_pixi_os.pathsep + _pixi_old if _pixi_old else "")\n')
    fh.write(f'_pixi_os.environ["PATH"] = {tools_path!r} + _pixi_os.environ.get("PATH", "")\n')
    # First use can install another core. Allow time before treating it as dead.
    fh.write("if 'get_config' in globals():\n")
    fh.write('    _pixi_config = get_config()\n')
    # ARE serves files under ~/.jupyter-root but sets the server root to HOME.
    # The kernel manager resolves notebook paths relative to its own root.
    fh.write('    _pixi_browser_root = _pixi_os.path.expanduser("~/.jupyter-root")\n')
    fh.write('    if _pixi_os.path.isdir(_pixi_browser_root):\n')
    fh.write('        _pixi_config.MappingKernelManager.root_dir = _pixi_browser_root\n')
    for manager in ('MappingKernelManager', 'AsyncMappingKernelManager'):
        fh.write(f'    _pixi_config.{manager}.kernel_info_timeout = 180\n')
        fh.write(f'    _pixi_config.{manager}.default_kernel_name = {f"are-pixi-{core}"!r}\n')
print('available_kernels=are-pixi-py313,are-pixi-py314,are-pixi-py315')
print('jupyter_config=' + str(config))
PY
