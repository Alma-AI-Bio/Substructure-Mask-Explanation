#!/usr/bin/env bash
# Copy the graph datasets of one task between data/graph_data/ and S3.
#
#   scripts/s3_data.sh push ESOL            # local -> S3 (after build_graph_dataset.py)
#   scripts/s3_data.sh pull ESOL            # S3 -> local
#   scripts/s3_data.sh push ESOL --dryrun   # extra options go to `aws s3 sync`
#
# Nothing is ever deleted on either side. Credentials come from the normal AWS
# setup (AWS_PROFILE, aws configure, or the instance's IAM role).
set -euo pipefail

S3_DIR="s3://alma-ai/substructure-mask-explanation/data/graph_data"
LOCAL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/data/graph_data"

usage() {
    echo "Usage: $0 push|pull <task> [aws s3 sync options]" >&2
    exit 2
}

[ $# -ge 2 ] || usage
action=$1
task=$2
shift 2
case "$action" in push|pull) ;; *) usage ;; esac
case "$task" in ''|*[!A-Za-z0-9._-]*|-*) echo "Invalid task name: '$task'" >&2; usage ;; esac

dryrun=false
for arg in "$@"; do
    if [ "$arg" = "--dryrun" ]; then dryrun=true; fi
done

# The files synced for one task. They are listed exactly because "ESOL*" would
# also match tasks such as ESOL_6_brics_mol.
#
# build_graph_dataset.py also writes brics_emerge and murcko_emerge, which are
# left out here: they dominate the transfer (12.5 GB of hERG's 18 GB) and are
# only used by the emerge notebooks in visualization/. Add them back to the
# loop below if you need those.
files=("${task}.bin" "${task}_group.csv")
for sub in brics murcko fg; do
    files+=("${task}_for_${sub}.bin" "${task}_group_for_${sub}.csv" "${task}_smask_for_${sub}.npy")
done

filters=(--exclude '*')
for f in "${files[@]}"; do filters+=(--include "$f"); done

check_complete() {
    local f missing=0
    for f in "${files[@]}"; do
        if [ ! -s "$LOCAL_DIR/$f" ]; then
            echo "Missing or empty: $LOCAL_DIR/$f" >&2
            missing=$((missing + 1))
        fi
    done
    if [ "$missing" -gt 0 ]; then
        echo "Error: $missing of ${#files[@]} files missing for '$task'. $1" >&2
        exit 1
    fi
}

if [ "$action" = push ]; then
    check_complete "Run build_graph_dataset.py --task_name $task first; nothing was uploaded."
    aws s3 sync "$LOCAL_DIR" "$S3_DIR" "${filters[@]}" "$@"
else
    mkdir -p "$LOCAL_DIR"
    # Without --exact-timestamps, sync can skip a rebuilt file of the same size.
    aws s3 sync "$S3_DIR" "$LOCAL_DIR" --exact-timestamps "${filters[@]}" "$@"
    # sync succeeds even if S3 has nothing for this task, so check the result.
    if ! $dryrun; then check_complete "Has it been pushed to $S3_DIR/?"; fi
fi

if ! $dryrun; then echo "$action finished: $task (${#files[@]} files)"; fi
