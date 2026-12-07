#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
#
# core_check.sh   behaviour of the reconciliation core reference (ADR 0003)
#
# Builds tests/core/CoreCheck.idr against src/core/Recon with the Chez
# backend and runs it: classify and apply on concrete slots, the constraint
# graph's edge and merge validation, one line per case. The proofs live in
# the types (scripts/check-proofs.sh idris2); this checks the behaviour they
# leave free (which observations are edited, which outcome each slot gets).
#
# Then the watched-to-fail half: every file in tests/core/reject/ other than
# Control.idr plants something the types must forbid, and must be rejected
# with a type error (not a missing name, which would prove nothing).
# Control.idr builds the same shapes admissibly and must typecheck.
# Needs idris2. Exits non-zero on any failure.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
ROOT=$PWD

command -v idris2 >/dev/null || { echo "FAIL: idris2 not found" >&2; exit 1; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
ln -s "$ROOT/src/core/Recon" "$work/Recon"
cp "$ROOT/tests/core/CoreCheck.idr" "$work/"
cp "$ROOT"/tests/core/reject/*.idr "$work/"
cd "$work"
if ! idris2 CoreCheck.idr -o core-check >build.log 2>&1; then
  cat build.log >&2
  echo "FAIL: CoreCheck did not build" >&2
  exit 1
fi
./build/exec/core-check

failed=0
# The gate's standard (scripts/check-proofs.sh): idris2 --check can exit 0 on
# a missing import or with holes left, so require no Error: line and ask the
# REPL for holes.
if idris2 --check Control.idr >control.log 2>&1 \
   && ! grep -q '^Error:' control.log \
   && printf ':m\n:q\n' | idris2 --no-banner Control.idr 2>&1 | grep -q 'No holes'; then
  echo "ok   reject control typechecks, no holes"
else
  cat control.log >&2
  echo "FAIL reject control does not typecheck"
  failed=1
fi
for f in "$ROOT"/tests/core/reject/*.idr; do
  m=$(basename "$f")
  [ "$m" = Control.idr ] && continue
  if idris2 --check "$m" >"$m.log" 2>&1; then
    echo "FAIL $m typechecks; the types should forbid it"
    failed=1
  elif grep -q -e 'Undefined name' -e 'Module .* not found' -e 'Parse error' -e "Can't find an implementation" "$m.log"; then
    cat "$m.log" >&2
    echo "FAIL $m was rejected for the wrong reason"
    failed=1
  else
    echo "ok   $m rejected: $(grep -m1 -o -e "Can't solve constraint[^.]*" -e 'Mismatch between[^.]*' "$m.log" || echo 'type error')"
  fi
done
[ "$failed" -eq 0 ] && echo "REJECT: PASS" || { echo "REJECT: FAIL"; exit 1; }
