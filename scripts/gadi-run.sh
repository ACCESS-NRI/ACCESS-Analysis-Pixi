#!/usr/bin/env bash
# Run from a staged checkout on a Gadi login node.
set -euo pipefail
: "${GADI_RUN_DIR:?} ${GADI_PROJECT:?} ${GADI_STORAGE:?}"
[[ $GADI_RUN_DIR =~ ^/scratch/[a-z0-9]+/[A-Za-z0-9_/-]+$ ]] || { echo 'GADI_RUN_DIR must be under a project scratch directory' >&2; exit 2; }
[[ $GADI_PROJECT =~ ^[a-z0-9]+$ ]] || exit 2
[[ $GADI_STORAGE =~ ^[a-z0-9/+]+$ ]] || exit 2
cd "$GADI_RUN_DIR"
test -d repo && test ! -e jobfs-status
mkdir -p logs
test -s artifact/archive.tar.gz && test -s artifact/archive.tar.gz.sha256
read -r build_rc < status
[[ $build_rc == 0 ]] || { echo 'Cache build did not pass' >&2; exit 1; }
( cd artifact && sha256sum -c archive.tar.gz.sha256 && sha256sum -c pixi.sha256 )
printf 'Validating packed cache on Gadi JOBFS: %s\n' "$GADI_RUN_DIR"
set +e
qsub -Wblock=true -N pixi_jobfs_test -P "$GADI_PROJECT" -q normal \
  -l "ncpus=1,mem=8GB,jobfs=16GB,walltime=00:30:00,storage=$GADI_STORAGE" \
  -v "GADI_RUN_DIR=$GADI_RUN_DIR" -o "$GADI_RUN_DIR/logs/jobfs.out" -e "$GADI_RUN_DIR/logs/jobfs.err" \
  "$GADI_RUN_DIR/repo/scripts/jobfs-test.pbs"
qsub_rc=$?
set -e
cat "$GADI_RUN_DIR/logs/jobfs.out" "$GADI_RUN_DIR/logs/jobfs.err"
test -f jobfs-status || { echo 'JOBFS job did not write status' >&2; exit 1; }
read -r job_rc < jobfs-status
[[ $job_rc == 0 && $qsub_rc == 0 ]] || { echo "JOBFS validation failed: qsub=$qsub_rc job=$job_rc" >&2; exit 1; }
printf 'Gadi build, offline JOBFS, and kernel tests succeeded: %s\n' "$GADI_RUN_DIR"
