#!/usr/bin/env bash
# Load knowledge-graph `main` data/ into <https://lod-am.net/graph/knowledge-graph> (LOD-AM/planning#35).
#   sudo scripts/update_kg.sh [--force|--rollback]     details: scripts/update_from_github.sh
exec "$(dirname "$0")/update_from_github.sh" knowledge-graph "$@"
