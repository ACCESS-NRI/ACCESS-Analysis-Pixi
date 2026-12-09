#!/usr/bin/env bash
# Install the released base for either an ARE kernel or a PBS batch job.
set -Eeuo pipefail
umask 077
: "${PBS_JOBFS:?Allocate at least 16 GB JOBFS in your PBS job}"
: "${PBS_JOBID:?A PBS allocation is required}"
release=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
source "$release/bin/select-core.sh" "${1:-py313}"
mkdir -p "$work"
exec > >(tee -a "$work/startup.log") 2>&1
exec 9>"$work/.prepare.lock"
flock -x 9

# Reloading a module must not unpack the base over a user's package additions.
if [[ -f $work/.ready ]]; then
    [[ $(cat "$work/.ready") == "$release" ]] || {
        echo 'A different Pixi release is already prepared in this JOBFS; start a new job to switch releases.' >&2
        exit 1
    }
    [[ -L $project && -x $python && -f $project/pixi.toml && -f $project/pixi.lock ]] || {
        echo 'The prepared Pixi environment is incomplete; start a new job.' >&2
        exit 1
    }
    printf 'Reusing Pixi release=%s job=%s\n' "$release" "$PBS_JOBID"
    printf 'Pixi session files: %s\n' "$(readlink -e -- "$project")"
    exit 0
fi

printf 'Preparing Pixi release=%s job=%s\n' "$release" "$PBS_JOBID"

# The project is durable; only the installed environments and caches use JOBFS.
# A JOBFS link remembers the chosen directory across reloads and failed installs.
if [[ -L $project ]]; then
    session_project=$(readlink -e -- "$project") || {
        echo 'The saved Pixi session is unavailable; restore access before retrying.' >&2
        exit 1
    }
    [[ -f $project/pixi.toml && -f $project/pixi.lock && -f $project/.pixi/config.toml &&
       -f $project/session-info.txt ]] || {
        echo 'The saved Pixi session is incomplete; start a new job.' >&2
        exit 1
    }
    read -r saved_release < "$project/session-info.txt"
    [[ $saved_release == "release=$release" ]] || {
        echo 'A different Pixi release already owns this session; start a new job.' >&2
        exit 1
    }
else
    [[ ! -e $project ]] || {
        echo 'An older Pixi project already exists on JOBFS; start a new job.' >&2
        exit 1
    }
    session_root=${PIXI_SESSION_ROOT:-${HOME:?A home directory or PIXI_SESSION_ROOT is required}/pixi-sessions}
    [[ $session_root == /* ]] || { echo 'PIXI_SESSION_ROOT must be an absolute path.' >&2; exit 1; }
    # Array-job punctuation is harmlessly normalized; mktemp also separates reruns.
    job_name=${PBS_JOBID//[^a-zA-Z0-9._-]/_}
    session_parent=$(realpath -m -- "$session_root/$job_name")
    jobfs=$(realpath -m -- "$PBS_JOBFS")
    [[ $session_parent != "$jobfs" && $session_parent != "$jobfs/"* ]] || {
        echo 'PIXI_SESSION_ROOT must be outside JOBFS so session files survive the job.' >&2
        exit 1
    }
    mkdir -p -- "$session_parent" || {
        printf 'Cannot save Pixi session files in %s; set PIXI_SESSION_ROOT to writable persistent storage.\n' "$session_parent" >&2
        exit 1
    }
fi
mkdir -p "$work/bin" "$work/tmp" "$work/matplotlib" "$work/xdg-cache" "$work/pixi-home"
cp "$release/bin/pixi-jobfs-wrapper" "$work/bin/pixi"
chmod 755 "$work/bin/pixi"
# Reuse one verified cache, without extracting over saved session projects.
"$release/bin/prepare-cache.sh"
shared="$PBS_JOBFS/are-pixi-shared"
if [[ -L $work/cache ]]; then
    [[ $(readlink -e -- "$work/cache") == "$shared/cache" ]]
else
    test ! -e "$work/cache"
    ln -s -- "$shared/cache" "$work/cache"
fi
if [[ ! -L $project ]]; then
    session_project=$(mktemp -d "$session_parent/$core-XXXXXX")
    cp "$shared/project/pixi.toml" "$shared/project/pixi.lock" "$session_project/"
    mkdir "$session_project/.pixi"
    # Escape the JOBFS path as a TOML basic string (including spaces and quotes).
    detached_path="$work/envs"
    detached_path=${detached_path//\\/\\\\}
    detached_path=${detached_path//\"/\\\"}
    detached_path=${detached_path//$'\n'/\\n}
    detached_path=${detached_path//$'\r'/\\r}
    detached_path=${detached_path//$'\t'/\\t}
    printf 'detached-environments = "%s"\n' "$detached_path" > "$session_project/.pixi/config.toml"
    printf 'release=%s\ncore=%s\njob=%s\ncreated_utc=%s\n' \
      "$release" "$core" "$PBS_JOBID" "$(date -u +%FT%TZ)" > "$session_project/session-info.txt"
    ln -s -- "$session_project" "$project"
fi
printf 'Pixi session files: %s\n' "$session_project"
export PIXI_CACHE_DIR="$work/cache" PIXI_HOME="$work/pixi-home" TMPDIR="$work/tmp"
export XDG_CACHE_HOME="$work/xdg-cache" MPLCONFIGDIR="$work/matplotlib" PYTHONNOUSERSITE=1
unset PYTHONPATH PYTHONHOME
ACCESS_PIXI_USAGE_DISABLED=1 PIXI_OFFLINE=true "$release/bin/pixi" install --locked --manifest-path "$session_project/pixi.toml" --environment "$core"
ACCESS_PIXI_USAGE_DISABLED=1 "$release/bin/import-check.sh" "$python" "$core"
ACCESS_PIXI_USAGE_DISABLED=1 "$python" "$release/bin/install-usage.py" \
  "$core" "$project/.pixi/envs/$core" "$release"
printf '%s\n' "$release" > "$work/.ready"
