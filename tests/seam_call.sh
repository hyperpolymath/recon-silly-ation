#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
#
# seam_call.sh [ZIG_OUT]   ledger row R-9h
#
# Builds tests/seam/SeamCall.idr against src/interface/Abi and runs it twice:
#   - Chez backend, loading the shared library at run time;
#   - RefC backend, compiled with the C header and linked to the static
#     library.
# Needs idris2, a C compiler and GMP headers (RefC), and the library built by
# `zig build` in src/interface/ffi. Exits non-zero if either build or either
# run fails; nothing is skipped.
#
# RefC note: RefC keeps every pointer result in a plain `void *`, so the
# header's `const char *` returns lose their qualifier in its generated code,
# which RefC compiles with -Werror. The header's const is the real contract,
# so that one diagnostic, and only it, is not an error here.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
ROOT=$PWD

OUT=$(cd "${1:-src/interface/ffi/zig-out}" && pwd)
for f in "$OUT/lib/librecon_silly_ation.so" "$OUT/lib/librecon_silly_ation.a" "$OUT/include/recon_silly_ation.h"; do
  [ -f "$f" ] || { echo "FAIL: missing $f (run zig build in src/interface/ffi first)" >&2; exit 1; }
done
command -v idris2 >/dev/null || { echo "FAIL: idris2 not found" >&2; exit 1; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
ln -s "$ROOT/src/interface/Abi" "$work/Abi"
cp "$ROOT/tests/seam/SeamCall.idr" "$work/"
cd "$work"

failed=0
echo "=== Chez backend (shared library) ==="
if idris2 SeamCall.idr -o seam-chez >build-chez.log 2>&1; then
  LD_LIBRARY_PATH="$OUT/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" ./build/exec/seam-chez || failed=$((failed + 1))
else
  cat build-chez.log >&2; echo "FAIL: Chez build" >&2; failed=$((failed + 1))
fi

echo "=== RefC backend (static library, C header) ==="
if IDRIS2_CFLAGS="-I$OUT/include -Wno-error=discarded-qualifiers" \
   IDRIS2_LDFLAGS="-L$OUT/lib" IDRIS2_LDLIBS="-l:librecon_silly_ation.a" \
   idris2 --cg refc SeamCall.idr -o seam-refc >build-refc.log 2>&1; then
  ./build/exec/seam-refc || failed=$((failed + 1))
else
  grep -v ': warning:' build-refc.log | tail -40 >&2; echo "FAIL: RefC build" >&2; failed=$((failed + 1))
fi

if [ "$failed" -eq 0 ]; then echo "PASS: both backends call through the seam"; else echo "FAIL: $failed of 2 backends"; fi
exit "$failed"
