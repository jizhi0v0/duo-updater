#!/bin/bash
# Run on the machine under test. Read only this test process's CLI refresh
# events. A focus scan can be queued on open and finish after a folder edit.
# Wait until it settles, then require a folder-change run with no more
# focus events. Anchor the sequence to its first timestamp so a newer
# focus cannot replace one that aged out of the system log.
set -euo pipefail
pid=$1
before=${2:-}
[[ $pid =~ ^[1-9][0-9]*$ ]]
events=
until (( SECONDS > 60 )); do
    events=$(/usr/bin/log show --last 5m --style compact --timezone UTC \
        --predicate "processIdentifier == $pid AND eventMessage BEGINSWITH \"refresh[cli-tools]\"" |
        /usr/bin/awk '
            /refresh\[cli-tools\] workbench (open|focus) →/ {
                if (!anchored) {
                    stamp = $1 $2
                    gsub(/[^0-9]/, "", stamp)
                    printf "%s:", stamp
                    anchored = 1
                }
                printf "W"
                if (/workbench focus → (run|skip):/) focused = 1
                # Several triggers can share one pass. A later skip cannot
                # settle a plan that this batch has already decided to run.
                if (/→ run:/) running = 1
                if (/→ skip:/ && focused && !running) printf "S"
            }
            /refresh\[cli-tools\] pass done .*for .*workbench (open|focus)/ {
                running = 0
                if (focused) printf "S"
            }
            /refresh\[cli-tools\] after scan folders changed → run:/ { printf "A" }
        ')
    if [[ -z $before ]]; then
        if [[ $events =~ ^[0-9]{17}:W[WS]*S$ ]]; then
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
