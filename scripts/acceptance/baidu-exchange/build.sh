#!/bin/bash
set -euo pipefail
# Only the Baidu-specific suite needs a second publisher and administrator
# approval. Other input method changes run the unprivileged scenarios.
exec /bin/bash scripts/acceptance/input-method/build.sh "$1" baidu-exchange
