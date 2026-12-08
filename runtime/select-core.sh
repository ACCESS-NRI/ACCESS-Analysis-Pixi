#!/usr/bin/env bash
# Sourced by runtime entry points. Keep the selection explicit, including on reload.
core=${1:-py313}
case "$core" in
    py313|py314|py315) ;;
    *) echo "Unknown Pixi core: $core (choose py313, py314 or py315)" >&2; exit 2 ;;
esac
python_version="3.${core#py3}"
work="$PBS_JOBFS/are-pixi-$core"
project="$work/project"
python="$project/.pixi/envs/$core/bin/python"
