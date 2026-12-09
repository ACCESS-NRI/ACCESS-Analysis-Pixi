#!/usr/bin/env bash
# Run only after this commit's Gadi build and offline test have passed.
set -euo pipefail
: "${GADI_DEPLOY_ROOT:?} ${GADI_RUN_DIR:?} ${RELEASE_SHA:?}"
[[ $RELEASE_SHA =~ ^[0-9a-f]{40}$ ]] || { echo 'RELEASE_SHA must be a full Git SHA' >&2; exit 2; }
if [[ ${ALLOW_TEST_ROOT:-} == 1 ]]; then
    [[ $GADI_DEPLOY_ROOT == /tmp/* ]] || exit 2
else
    [[ $GADI_DEPLOY_ROOT =~ ^/g/data/[a-z0-9]+/public/apps/[A-Za-z0-9][A-Za-z0-9_.-]*$ ]] || exit 2
fi
[[ $GADI_DEPLOY_ROOT != *pixi-pilot* ]] || { echo 'Pilot tree is protected' >&2; exit 2; }
[[ $GADI_RUN_DIR =~ ^/scratch/[a-z0-9]+/[A-Za-z0-9_/-]+$ || ${ALLOW_TEST_ROOT:-} == 1 ]] || exit 2
read -r job_rc < "$GADI_RUN_DIR/status"
[[ $job_rc == 0 ]] || { echo 'Build/test did not pass' >&2; exit 1; }
read -r jobfs_rc < "$GADI_RUN_DIR/jobfs-status"
[[ $jobfs_rc == 0 ]] || { echo 'Real JOBFS/kernel checks did not pass' >&2; exit 1; }
artifact="$GADI_RUN_DIR/artifact"
( cd "$artifact" && sha256sum -c archive.tar.gz.sha256 && sha256sum -c pixi.sha256 )
release="r-$RELEASE_SHA"
root="$GADI_DEPLOY_ROOT"
release_dir="$root/releases/$release"
module_dir="$root/modulefiles/are-pixi"
public_dir=${GADI_PUBLIC_MODULE_DIR:-}
if [[ -n $public_dir ]]; then
    if [[ ${ALLOW_TEST_ROOT:-} == 1 ]]; then
        [[ $public_dir == /tmp/* ]] || exit 2
    else
        project_root=${root%%/public/apps/*}
        [[ $public_dir == "$project_root/public/modules/are-pixi" ]] || exit 2
    fi
    [[ -d $public_dir && ! -L $public_dir && -w $public_dir ]] || {
        echo 'Public module directory must exist and be writable' >&2; exit 2;
    }
fi
[[ ! -L $root && -f $root/.pixi-jobfs-release-root ]] || { echo 'Dedicated release root is not initialized' >&2; exit 2; }
[[ $(cat "$root/.pixi-jobfs-release-root") == pixi-jobfs-v1 ]] || exit 2
mkdir -p "$root/releases" "$module_dir"
exec 9>"$root/.deploy.lock"
flock -x 9
temp="$root/releases/.tmp-$release-$$"
module_tmp="$module_dir/.tmp-$release-$$"
link_tmp="$module_dir/.current-$$"
public_tmp=
cleanup() { rm -rf -- "$temp"; rm -f -- "$module_tmp" "$link_tmp"; [[ -z $public_tmp ]] || rm -f -- "$public_tmp"; }
trap cleanup EXIT
if [[ ! -e $release_dir ]]; then
    mkdir -p "$temp/bin"
    install -m 0644 "$artifact/archive.tar.gz" "$artifact/archive.tar.gz.sha256" "$artifact/pixi.sha256" "$temp/"
    install -m 0755 "$artifact/bin/pixi" "$temp/bin/pixi"
    install -m 0755 "$GADI_RUN_DIR/repo/runtime/are-prescript.sh" "$temp/bin/are-prescript.sh"
    install -m 0755 "$GADI_RUN_DIR/repo/runtime/prepare-jobfs.sh" "$temp/bin/prepare-jobfs.sh"
    install -m 0755 "$GADI_RUN_DIR/repo/runtime/prepare-cache.sh" "$temp/bin/prepare-cache.sh"
    install -m 0755 "$GADI_RUN_DIR/repo/runtime/launch-kernel.sh" "$temp/bin/launch-kernel.sh"
    install -m 0755 "$GADI_RUN_DIR/repo/runtime/select-core.sh" "$temp/bin/select-core.sh"
    install -m 0644 "$GADI_RUN_DIR/repo/runtime/install-usage.py" "$GADI_RUN_DIR/repo/runtime/_access_pixi_usage.py" "$temp/bin/"
    install -m 0755 "$GADI_RUN_DIR/repo/runtime/pixi-jobfs-wrapper" "$temp/bin/pixi-jobfs-wrapper"
    install -m 0755 "$GADI_RUN_DIR/repo/scripts/import-check.sh" "$temp/bin/import-check.sh"
    install -m 0755 "$GADI_RUN_DIR/repo/scripts/rollback.sh" "$temp/bin/rollback.sh"
    install -m 0644 "$GADI_RUN_DIR/repo/pixi.toml" "$GADI_RUN_DIR/repo/pixi.lock" "$temp/"
    ( cd "$temp" && sha256sum -c archive.tar.gz.sha256 && sha256sum -c pixi.sha256 )
    chmod -R a-w "$temp"
    mv -T -- "$temp" "$release_dir"
else
    cmp "$artifact/archive.tar.gz.sha256" "$release_dir/archive.tar.gz.sha256"
    cmp "$artifact/pixi.sha256" "$release_dir/pixi.sha256"
    ( cd "$release_dir" && sha256sum -c archive.tar.gz.sha256 && sha256sum -c pixi.sha256 )
fi
for core in py313 py314 py315; do
    sed -e "s|@RELEASE@|$release_dir|g" -e "s|@CORE@|$core|g" \
      "$GADI_RUN_DIR/repo/runtime/modulefile.tcl.in" > "$module_tmp"
    chmod 0444 "$module_tmp"
    if [[ -e $module_dir/$release-$core ]]; then
        cmp "$module_tmp" "$module_dir/$release-$core"
    else
        mv -T -- "$module_tmp" "$module_dir/$release-$core"
    fi
    rm -f -- "$module_tmp"
    # These selectors follow the one atomic current link, including rollback.
    # An older release lacking a core fails at source, before preparing JOBFS.
    cat > "$module_tmp" <<EOF
#%Module1.0
set module_dir [file dirname [info script]]
set active [file readlink [file join \$module_dir current]]
source [file join \$module_dir "\${active}-$core"]
EOF
    chmod 0444 "$module_tmp"
    mv -Tf -- "$module_tmp" "$module_dir/current-$core"
done
if [[ -e $module_dir/$release ]]; then
    cmp "$module_dir/$release-py313" "$module_dir/$release"
else
    cp "$module_dir/$release-py313" "$module_dir/$release"
fi
if [[ -n $public_dir ]]; then
    # Public selectors follow the internal current link on subsequent releases
    # and rollback. Publish versioned entries before changing either current.
    for name in "$release" "$release-py313" "$release-py314" "$release-py315" current-py313 current-py314 current-py315; do
        public_tmp="$public_dir/.pixi-publish-$$"
        ln -s "$module_dir/$name" "$public_tmp"
        mv -Tf -- "$public_tmp" "$public_dir/$name"
    done
    public_tmp="$public_dir/.pixi-publish-$$"
    ln -s "$module_dir/current" "$public_tmp"
    mv -Tf -- "$public_tmp" "$public_dir/current"
fi
ln -s "$release" "$link_tmp"
mv -Tf -- "$link_tmp" "$module_dir/current"
printf 'promoted=%s module=%s\n' "$release_dir" "$module_dir/current"
