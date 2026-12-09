#!/usr/bin/env bash
# Extract one package cache per allocation, shared by the independent cores.
set -Eeuo pipefail
umask 077
: "${PBS_JOBFS:?} ${PBS_JOBID:?}"
release=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
shared="$PBS_JOBFS/are-pixi-shared"
mkdir -p "$shared"
exec 8>"$shared/.prepare.lock"
flock -x 8
if [[ -f $shared/.ready ]]; then
    [[ $(cat "$shared/.ready") == "$release" ]] || {
        echo 'A different Pixi release owns this allocation cache; start a new job.' >&2
        exit 1
    }
    test -d "$shared/cache" && test -f "$shared/project/pixi.lock" && test -f "$shared/project/pixi.toml"
    exit 0
fi
( cd "$release" && sha256sum -c archive.tar.gz.sha256 && sha256sum -c pixi.sha256 )
tar -xzf "$release/archive.tar.gz" -C "$shared" --no-same-owner --no-same-permissions
printf '%s\n' "$release" > "$shared/.ready"
