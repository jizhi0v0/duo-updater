#!/bin/bash
# Run on the machine under test. Read only this test process's CLI refresh
# events. A focus scan can be queued on open and finish after a folder edit.
# Wait until it settles, then require a folder-change decision with no more
# focus events. Return only event codes, never the system log.
set -euo pipefail
pid=$1
before=${2:-}
[[ $pid =~ ^[1-9][0-9]*$ ]]
events=
until (( SECONDS > 60 )); do
    events=$(/usr/bin/log show --last 5m --style compact \
        --predicate "processIdentifier == $pid AND eventMessage BEGINSWITH \"refresh[cli-tools]\"" |
        /usr/bin/awk '
            /refresh\[cli-tools\] workbench focus →/ {
                printf "W"
                if (/→ skip:/) printf "S"
            }
            /refresh\[cli-tools\] pass done .*for .*workbench focus/ { printf "S" }
            /refresh\[cli-tools\] after scan folders changed → (skip|run):/ { printf "A" }
        ')
    if [[ -z $before ]]; then
        if [[ $events =~ ^W[WS]*S$ ]]; then
            printf '%s\n' "$events"
            exit 0
        fi
    else
        [[ $events == "$before" ]] || break
    fi
    sleep 1
done
if [[ -n $before && $events == "$before"A ]]; then
    printf '%s\n' "$events"
    exit 0
fi
echo "Could not isolate the scan-folder refresh from Workbench activity" >&2
exit 1
