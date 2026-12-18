# shellcheck shell=bash
# Source this file to use the Day 22 tools: . ./env.sh
# Puts the pinned CLIs from tools.sh first in PATH and keeps Skaffold's and Tilt's own state in
# .state instead of ~/.skaffold and ~/.tilt-dev, with their usage reporting switched off.
DAY22=$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)
export PATH="$DAY22/.bin:$PATH"
export SKAFFOLD_CONFIG="$DAY22/.state/skaffold/config"
export SKAFFOLD_CACHE_FILE="$DAY22/.state/skaffold/cache"
export SKAFFOLD_UPDATE_CHECK=false
export TILT_DEV_DIR="$DAY22/.state/tilt-dev"
export TILT_DISABLE_ANALYTICS=1
if [ ! -f "$SKAFFOLD_CONFIG" ]; then
  mkdir -p "$(dirname "$SKAFFOLD_CONFIG")"
  printf 'global:\n  collect-metrics: false\n  survey:\n    disable-prompt: true\n  update:\n    check-for-updates: false\nkubeContexts: []\n' >"$SKAFFOLD_CONFIG"
fi
