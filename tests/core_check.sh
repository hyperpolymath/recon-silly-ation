#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
#
# core_check.sh   behaviour of the reconciliation core reference (ADR 0003)
#
# Builds tests/core/CoreCheck.idr against src/core/Recon with the Chez
# backend and runs it: classify and apply on concrete slots, one line per
# case. The proofs live in the types (scripts/check-proofs.sh idris2); this
# checks the behaviour they leave free (which observations are edited, which
# outcome each slot gets). Needs idris2. Exits non-zero on any failure.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
ROOT=$PWD

command -v idris2 >/dev/null || { echo "FAIL: idris2 not found" >&2; exit 1; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
ln -s "$ROOT/src/core/Recon" "$work/Recon"
cp "$ROOT/tests/core/CoreCheck.idr" "$work/"
cd "$work"
if ! idris2 CoreCheck.idr -o core-check >build.log 2>&1; then
  cat build.log >&2
  echo "FAIL: CoreCheck did not build" >&2
  exit 1
fi
./build/exec/core-check
