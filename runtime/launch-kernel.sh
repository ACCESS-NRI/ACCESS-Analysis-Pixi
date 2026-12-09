#!/usr/bin/env bash
# A kernelspec starts this launcher; prepare an unused core before starting Python.
set -Eeuo pipefail
: "${PBS_JOBFS:?} ${PBS_JOBID:?}"
release=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
source "$release/bin/select-core.sh" "${1:?Kernel core required}"
shift
"$release/bin/prepare-jobfs.sh" "$core" >&2
export PIXI_JOBFS_CORE="$core" PIXI_JOBFS_PROJECT="$project" PIXI_REAL="$release/bin/pixi"
export PIXI_SESSION_PROJECT
PIXI_SESSION_PROJECT=$(readlink -e -- "$project")
export PIXI_CACHE_DIR="$work/cache" PIXI_HOME="$work/pixi-home" TMPDIR="$work/tmp"
export XDG_CACHE_HOME="$work/xdg-cache" MPLCONFIGDIR="$work/matplotlib" PYTHONNOUSERSITE=1
export PATH="$work/bin:$project/.pixi/envs/$core/bin:$release/bin:$PATH"
unset PYTHONPATH PYTHONHOME PIXI_OFFLINE
exec "$python" -m ipykernel_launcher "$@"
