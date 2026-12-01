#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
#
# check-seam-symbols.sh [ZIG_OUT]   ledger rows R-9f and R-9g
#
# The ABI seam is a bijection when four lists of function names are the same
# set:
#   1. the symbols Abi/Foreign.idr binds   (%foreign "C:<sym>,...")
#   2. the functions the C header declares (zig-out/include/recon_silly_ation.h)
#   3. the shared library's defined dynamic symbols (nm -D, built artefact)
#   4. the static library's defined global text symbols (nm, built artefact)
# Lists 3 and 4 come from the built library, not its source text, so a
# symbol the build drops or renames is caught. Run after `zig build` in
# src/interface/ffi; ZIG_OUT defaults to src/interface/ffi/zig-out.
# Prints each list's size and every difference; exits 1 on any difference
# or missing input.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

OUT=${1:-src/interface/ffi/zig-out}
HDR=$OUT/include/recon_silly_ation.h
SO=$OUT/lib/librecon_silly_ation.so
AR=$OUT/lib/librecon_silly_ation.a
PREFIX=recon_silly_ation_

for f in src/interface/Abi/Foreign.idr "$HDR" "$SO" "$AR"; do
  [ -f "$f" ] || { echo "FAIL: missing $f (run zig build in src/interface/ffi first)" >&2; exit 1; }
done
command -v nm >/dev/null || { echo "FAIL: nm not found" >&2; exit 1; }

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

grep -ho '%foreign "C:[A-Za-z0-9_]*,' src/interface/Abi/*.idr \
  | sed -e 's/.*C://' -e 's/,$//' | sort -u > "$tmp/idris"
# A declaration is a line that names a prefixed function followed by "(".
grep -o "\b${PREFIX}[a-z_]*[[:space:]]*(" "$HDR" \
  | sed -e 's/[[:space:]]*($//' | sort -u > "$tmp/header"
nm -D --defined-only "$SO" | awk -v p="$PREFIX" '$2 == "T" && index($3, p) == 1 { print $3 }' | sort -u > "$tmp/shared"
nm --defined-only "$AR" 2>/dev/null | awk -v p="$PREFIX" '$2 == "T" && index($3, p) == 1 { print $3 }' | sort -u > "$tmp/static"

fail=0
for name in idris header shared static; do
  n=$(grep -c . "$tmp/$name" || true)
  echo "$name: $n symbols"
  [ "$n" -gt 0 ] || { echo "FAIL: no $name symbols found" >&2; fail=1; }
done
for name in header shared static; do
  if ! d=$(diff "$tmp/idris" "$tmp/$name"); then
    echo "FAIL: Idris2 bindings and $name differ (< bound only, > $name only):" >&2
    printf '%s\n' "$d" | grep '^[<>]' | sed 's/^/    /' >&2
    fail=1
  fi
done
if [ "$fail" -eq 0 ]; then
  echo "PASS: the seam is a bijection ($(grep -c . "$tmp/idris") functions bound, declared and exported by both libraries)"
fi
exit "$fail"
