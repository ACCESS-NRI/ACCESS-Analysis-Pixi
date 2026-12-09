#!/usr/bin/env bash
# Run once on Gadi as a maintainer before enabling a release with usage tracking.
# Only these three Pixi directories are touched; analysis3 ACLs are unchanged.
set -euo pipefail
root=${ACCESS_PIXI_USAGE_ROOT:-/g/data/xp65/.logs}
users=${PIXI_USAGE_USER_GROUP:-xp65}
admins=${PIXI_USAGE_ADMIN_GROUP:-xp65_w}
[[ -d $root && ! -L $root ]] || { echo "Missing real log root: $root" >&2; exit 1; }
for core in py313 py314 py315; do
    directory="$root/are-pixi-$core"
    [[ ! -L $directory ]] || { echo "Refusing symlink: $directory" >&2; exit 1; }
    mkdir -p -- "$directory"
    chgrp "$users" "$directory"
    # Everyone in xp65 can create their own directory. Sticky prevents deleting
    # another user's entry; inherited ACLs keep other users from writing inside.
    chmod 3770 "$directory"
    setfacl -m "u::rwx,g::rwx,g:$admins:rwx,m::rwx,o::---" "$directory"
    setfacl -d -m "u::rwx,g::r-x,g:$admins:rwx,m::rwx,o::---" "$directory"
    printf 'usage_logs=%s\n' "$directory"
done
