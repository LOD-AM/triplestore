#!/usr/bin/env bash
# Load LOD-AM/analyses `main` runs/ (the run records) into <https://lod-am.net/graph/analyses>,
# with the result files the runs name (LOD-AM/planning#52).
#   sudo scripts/update_analyses.sh [--force|--rollback]     details: scripts/update_from_github.sh
exec "$(dirname "$0")/update_from_github.sh" analyses "$@"
