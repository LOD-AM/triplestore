#!/usr/bin/env bash
# Integration test of scripts/update_analyses.sh against a running Fuseki (LOD-AM/planning#52).
# WRITES to <https://lod-am.net/graph/analyses>: never run it on the production server.
#
#   LODAM_TEST=1 scripts/test_update_analyses.sh
#
# A local stand-in repository replaces LOD-AM/analyses, its checks are files (LODAM_ANALYSES_API=file://…)
# and the result files come from a local folder (LODAM_ANALYSES_RAW=file://…). The run records are small
# fictional ones. Checks:
#   1. first load: runs/ only, the graph's description names the commit; live/ keeps runs/, the result file and a
#      manifest of both; the website hand-over is called (stubbed here; tested by test_publish_website.sh)
#   2. the same runs/ again, and a commit that changes only README.md: nothing to do
#   3. a run whose result file can't be fetched (its tag was never pushed): rejected, graph unchanged
#   4. a failed check: FAIL, graph unchanged
#   5. a new run replaces the graph, previous/ keeps the old one; --rollback brings it back
# The common steps (fetch, gate, parse, load, put back) are tested in depth by test_update_kg.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
[ "${LODAM_TEST:-}" = 1 ] || { echo "refusing: this test writes to Fuseki; set LODAM_TEST=1 (never on production)" >&2; exit 2; }
[ -f .env ] && set -a && . ./.env && set +a
FUSEKI_URL="${FUSEKI_URL:-http://localhost:3030}"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
chmod 755 "$T"   # riot runs in the Fuseki image as UID 9008 (scripts/riot.sh)
export LODAM_ANALYSES_REPO=$T/analyses.git LODAM_ANALYSES_API=file://$T/api LODAM_ANALYSES_RAW=file://$T/raw \
  LODAM_ANALYSES_RELEASES=$T/releases LODAM_LOCK=$T/lock LODAM_PUBLISH_WEBSITE=$T/publish-stub
printf '#!/bin/sh\necho called >> %s/published\n' "$T" > "$T/publish-stub"; chmod +x "$T/publish-stub"
published() { cat "$T/published" 2>/dev/null | grep -c . || true; }
GRAPH=https://lod-am.net/graph/analyses
q() { curl -sS -G -H "Accept: text/csv" --data-urlencode "query=$1" "$FUSEKI_URL/LOD-AM/sparql" | tail -n +2 | tr -d '\r'; }
gcount() { q "SELECT (COUNT(*) AS ?n) WHERE { GRAPH <$GRAPH> { ?s ?p ?o } }"; }
fail() { echo "FAIL $1"; tail -20 "$T/out" 2>/dev/null; exit 1; }
upd() { scripts/update_analyses.sh "$@" > "$T/out" 2>&1; }

run_ttl() { # uuid label: a fictional run record with one result file at its run tag
  cat <<TTL
@prefix prov: <http://www.w3.org/ns/prov#> .
@prefix rdfs: <http://www.w3.org/2000/01/rdf-schema#> .
<https://w3id.org/lod-am/id/run/$1> a prov:Activity ;
    rdfs:label "$2"@en ;
    prov:generated <https://github.com/LOD-AM/analyses/blob/run-$1/results/test/summary.csv> .
TTL
}
result() { mkdir -p "$T/raw/LOD-AM/analyses/run-$1/results/test"; echo "context,value" > "$T/raw/LOD-AM/analyses/run-$1/results/test/summary.csv"; }
U1=11111111-1111-4111-8111-111111111111; U2=22222222-2222-4222-8222-222222222222; U3=33333333-3333-4333-8333-333333333333

git init -q --bare -b main "$T/analyses.git"; git clone -q "$T/analyses.git" "$T/work" 2> /dev/null
mkdir -p "$T/work/runs"; echo "# Run records" > "$T/work/runs/README.md"; echo "# analyses" > "$T/work/README.md"
run_ttl "$U1" "Testrun one" > "$T/work/runs/test-$U1.ttl"; result "$U1"
gc() { git -C "$T/work" add -A; git -C "$T/work" -c user.name=t -c user.email=t@example.invalid commit -qm "$1"
       git -C "$T/work" push -q origin main; git -C "$T/work" rev-parse HEAD; }
checks() { # commit status conclusion
  mkdir -p "$T/api/repos/LOD-AM/analyses/commits/$1"
  printf '{"total_count": 1, "check_runs": [{"name": "r", "status": "%s", "conclusion": %s}]}' "$2" "$3" \
    > "$T/api/repos/LOD-AM/analyses/commits/$1/check-runs"
}
c1=$(gc one); checks "$c1" completed '"success"'
n1=$((3 + 3))   # the run's 3 triples + the graph's description (identifier, modified, source)

# 1. first load
upd || fail "1: first load"
[ "$(gcount)" = "$n1" ] || fail "1: graph has $(gcount) triples, expected $n1"
[ "$(q "ASK { GRAPH <$GRAPH> { <$GRAPH> <http://purl.org/dc/terms/source> <https://github.com/LOD-AM/analyses/tree/$c1/runs> } }")" = true ] \
  || fail "1: description does not name the commit"
[ -s "$T/releases/live/results/run-$U1/results/test/summary.csv" ] || fail "1: result file not in live/results/"
[ "$(cat "$T/releases/live/commit")" = "$c1" ] || fail "1: live/commit"
python3 - "$T/releases/live" "$c1" <<'PY' || fail "1: live/manifest.json"
import hashlib, json, sys
from pathlib import Path
d = Path(sys.argv[1]); m = json.loads((d / "manifest.json").read_text())
names = [f["file"] for f in m["files"]]
assert m["commit"] == sys.argv[2], m["commit"]
assert any(n.startswith("runs/") and n.endswith(".ttl") for n in names) and any(n.startswith("results/run-") for n in names), names
assert not any(n.endswith("README.md") for n in names), names
assert all(hashlib.sha256((d / f["file"]).read_bytes()).hexdigest() == f["sha256"] for f in m["files"])
PY
[ "$(published)" = 1 ] || fail "1: website hand-over not called once ($(published))"
echo "ok 1 first load: runs/ ($n1 triples), description names the commit; live/ has runs, result file, manifest; hand-over called"

# 2. unchanged runs/; a commit outside runs/
upd && grep -q "already live" "$T/out" || fail "2: same runs/ not skipped"
[ "$(published)" = 2 ] || fail "2: unchanged runs/ must still retry the hand-over ($(published))"
echo "more" >> "$T/work/README.md"; c2=$(gc readme-only); checks "$c2" completed '"success"'
upd && grep -q "already live" "$T/out" || fail "2: README-only commit not skipped"
rm "$T/releases/live/manifest.json"   # live/ as the first version of the loader left it (no manifest)
upd || fail "2: reload without a manifest"
! grep -q "already live" "$T/out" && [ -f "$T/releases/live/manifest.json" ] && [ "$(gcount)" = "$n1" ] \
  || fail "2: a live/ without manifest.json must be loaded again"
echo "ok 2 same runs/ and a commit outside runs/: nothing to do; a live/ without its manifest is loaded again"

# 3. a run whose result file isn't there (tag never pushed)
run_ttl "$U2" "Testrun two" > "$T/work/runs/test-$U2.ttl"; c3=$(gc no-tag); checks "$c3" completed '"success"'
upd && fail "3: run without its result file accepted"
grep -q "result file of a run could not be fetched" "$T/out" && [ "$(gcount)" = "$n1" ] || fail "3: message or graph"
echo "ok 3 a result file that can't be fetched: rejected, graph unchanged"

# 4. failed checks
result "$U2"; echo "x" >> "$T/work/runs/README.md"; c4=$(gc tag-pushed); checks "$c4" completed '"failure"'
upd && fail "4: failed checks accepted"
grep -q "checks failed: r" "$T/out" && [ "$(gcount)" = "$n1" ] || fail "4: message or graph"
echo "ok 4 checks failed: FAIL, graph unchanged"

# 5. a new run, then rollback
live_before=$(cat "$T/releases/live/commit")   # c2 since the reload in 2 (same runs/ as c1)
run_ttl "$U3" "Testrun three" > "$T/work/runs/test-$U3.ttl"; result "$U3"; c5=$(gc two-more); checks "$c5" completed '"success"'
upd || fail "5: new runs"
[ "$(gcount)" = "$((n1 + 6))" ] && [ "$(cat "$T/releases/previous/commit")" = "$live_before" ] || fail "5: new runs ($(gcount))"
[ -s "$T/releases/live/results/run-$U3/results/test/summary.csv" ] || fail "5: new result file not in live/"
upd --rollback || fail "5: rollback"
[ "$(gcount)" = "$n1" ] && [ "$(cat "$T/releases/live/commit")" = "$live_before" ] || fail "5: rollback ($(gcount))"
[ ! -e "$T/releases/live/results/run-$U3" ] || fail "5: rollback kept the newer result files in live/"
grep -q "test-$U3" "$T/releases/live/manifest.json" && fail "5: rollback kept the newer run in live/manifest.json"
echo "ok 5 new runs replace the graph; --rollback brings the previous one back, with its result files"
echo "all update_analyses tests passed"
