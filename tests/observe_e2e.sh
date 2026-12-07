#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
#
# observe_e2e.sh   observe v0 on this repository, end to end
#
# The whole chain, on the repository's own HEAD: docudactyl's docs-ingest
# makes the bundle, scripts/deed-facts.sh and scripts/git-authors.sh make the
# other inputs, observe projects them through src/definitions/slots.json.
# Then it checks what this repository must give:
# - the canonical name slot has three observations (deed, README title,
#   forge name) that agree under case folding, with the deed as authority;
# - every file at HEAD has a per-file credit slot with at least one git-log
#   observation, and every credit slot is kind credit, scope per-file;
# - the only gap is the missing attribution field (docudactyl#99);
# - the slot table, the deed facts, the git authors and the output are
#   I-JSON/JCS in the estate file profile (hyperpolymath/ijson-jcs);
# - docudactyl's bundle is I-JSON (ijson-jcs canonicalises it). It is not
#   JCS-serialised, and that is docudactyl's to change, not checked here.
#
# Needs: DOCS_INGEST (docudactyl docs-ingest binary), IJSON_JCS (ijson-jcs
# binary), the observe binary built under src/interface/ffi (zig build), git,
# jq. A full clone: in a shallow one the git authors are partial. Exits
# non-zero on any failure; a missing tool is a failure, never a skip.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
OBSERVE=src/interface/ffi/zig-out/bin/observe
for b in "${DOCS_INGEST:?set DOCS_INGEST}" "${IJSON_JCS:?set IJSON_JCS}" "$OBSERVE"; do
  [ -x "$b" ] || { echo "FAIL: $b is not an executable" >&2; exit 1; }
done
[ "$(git rev-parse --is-shallow-repository)" = false ] || { echo "FAIL: shallow clone; fetch full history" >&2; exit 1; }

w=$(mktemp -d)
trap 'rm -rf "$w"' EXIT
rev=$(git rev-parse HEAD)
git ls-tree -r --name-only HEAD > "$w/files.txt"
"$DOCS_INGEST" --repo hyperpolymath/recon-silly-ation --rev "$rev" --root . --files "$w/files.txt" > "$w/bundle.json"
bash scripts/deed-facts.sh src/definitions/slots.json > "$w/deed.json"
bash scripts/git-authors.sh "$rev" > "$w/authors.json"
# A bad slot table must stop deed-facts.sh, never yield an empty fact list.
printf '{not json' > "$w/bad-table.json"
if bash scripts/deed-facts.sh "$w/bad-table.json" > "$w/bad-facts.json" 2>/dev/null; then
  echo "FAIL deed-facts.sh accepted a malformed slot table"; exit 1
fi
"$OBSERVE" --table src/definitions/slots.json --bundle "$w/bundle.json" --deed "$w/deed.json" --authors "$w/authors.json" > "$w/obs.json"

failed=0
check() { # NAME JQ-EXPR (true to pass)
  if jq -e "$2" "$w/obs.json" >/dev/null; then echo "ok   $1"; else echo "FAIL $1"; failed=1; fi
}
check "canonical name: deed, README title and forge name" \
  '.slots[] | select(.name == "identity.canonical-name") | [.observations[].surface] == ["recon-silly-ation_chora.deed", "README.adoc", "forge:hyperpolymath/recon-silly-ation"]'
check "canonical name: all agree under case folding" \
  '.slots[] | select(.name == "identity.canonical-name") | [.observations[].value | ascii_downcase] | unique | length == 1'
check "canonical name: the deed is the authority" \
  '.slots[] | select(.name == "identity.canonical-name") | .authority == "deed"'
check "every credit slot is per-file credit" \
  '[.slots[] | select(.name | startswith("credit:")) | select(.kind != "credit" or .scope != "per-file")] | length == 0'
check "the only gap is the attribution field (docudactyl#99)" \
  '.gaps == [{"reason": "no docmodel carries an attribution field (docudactyl#99)", "slot": "credit", "source": "docmodel-attribution"}]'
want=$(wc -l < "$w/files.txt")
got=$(jq '[.slots[] | select(.name | startswith("credit:")) | select(any(.observations[]; .surface | startswith("git-log:")))] | length' "$w/obs.json")
if [ "$got" -eq "$want" ]; then echo "ok   a credit slot with git authors for each of the $want files at HEAD"
else echo "FAIL credit slots with git authors: $got, files at HEAD: $want"; failed=1; fi
if "$IJSON_JCS" canon < "$w/bundle.json" > /dev/null 2>"$w/canon.err"; then echo "ok   I-JSON: bundle.json (docudactyl's)"
else echo "FAIL I-JSON: bundle.json: $(cat "$w/canon.err")"; failed=1; fi
for f in src/definitions/slots.json "$w/deed.json" "$w/authors.json" "$w/obs.json"; do
  if out=$("$IJSON_JCS" check --profile estate-file "$f" 2>&1); then echo "ok   JCS: ${f##*/}"
  else echo "FAIL JCS: $out"; failed=1; fi
done
[ "$failed" -eq 0 ] && echo "OBSERVE E2E: PASS" || { echo "OBSERVE E2E: FAIL"; exit 1; }
