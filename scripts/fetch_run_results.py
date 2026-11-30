#!/usr/bin/env python3
"""Fetch the result files the analysis runs name (LOD-AM/planning#52).

Usage: scripts/fetch_run_results.py <runs.nt> <outdir>

Every object of prov:generated in <runs.nt> must be a file of LOD-AM/analyses at a run tag:
  https://github.com/LOD-AM/analyses/blob/run-<uuid>/<path>
It is fetched from the raw host at that tag into <outdir>/run-<uuid>/<path>. A tag is fixed, so the
file is the one the run committed. Anything else, or a file that can't be fetched (for example a tag
that was never pushed), fails the whole update: exit 1, and the caller keeps the graph as it is.
LODAM_ANALYSES_RAW (default https://raw.githubusercontent.com) replaces the raw host (tests: file://).
"""
import os
import re
import sys
import urllib.request
from pathlib import Path

GENERATED = "<http://www.w3.org/ns/prov#generated>"
BLOB = re.compile(r"^https://github\.com/LOD-AM/analyses/blob/(run-[0-9a-f-]{36})/((?:[A-Za-z0-9._-]+/)*[A-Za-z0-9._-]+)$")
MAX_BYTES = 20 * 1024 * 1024   # a result file larger than this is refused


def main(nt, outdir):
    raw = os.environ.get("LODAM_ANALYSES_RAW", "https://raw.githubusercontent.com").rstrip("/")
    targets = set()
    for line in Path(nt).read_text(encoding="utf-8").splitlines():
        parts = line.split(" ", 2)
        if len(parts) == 3 and parts[1] == GENERATED:
            iri = parts[2].rstrip(" .").strip("<>")
            m = BLOB.match(iri)
            if not m or ".." in m.group(2).split("/"):
                sys.exit(f"fetch_run_results: FAIL: {iri} is not a file of LOD-AM/analyses at a run tag")
            targets.add(m.groups())
    for tag, path in sorted(targets):
        url = f"{raw}/LOD-AM/analyses/{tag}/{path}"
        dest = Path(outdir) / tag / path
        dest.parent.mkdir(parents=True, exist_ok=True)
        try:
            with urllib.request.urlopen(url, timeout=60) as r:
                data = r.read(MAX_BYTES + 1)
        except Exception as e:  # noqa: BLE001 - any failure rejects the update
            sys.exit(f"fetch_run_results: FAIL: {url}: {e}")
        if len(data) > MAX_BYTES:
            sys.exit(f"fetch_run_results: FAIL: {url} is larger than {MAX_BYTES} bytes")
        dest.write_bytes(data)
        print(f"fetch_run_results: {tag}/{path} ({len(data)} bytes)")
    print(f"fetch_run_results: {len(targets)} result file(s)")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    main(sys.argv[1], sys.argv[2])
