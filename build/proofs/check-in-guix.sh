#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Copyright (c) 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
#
# check-in-guix.sh PROVER...   run scripts/check-proofs.sh inside the Guix shell
#
# Run under `guix shell -m build/proofs/manifest.scm` (see channels.scm). It
# prints each tool's version, then makes the Guix standard library Agda's
# default library (Guix's Agda finds libraries through AGDA_LIBDIRS but
# enables none by default), then runs the gate for each prover named. The
# exit status is the number of provers that failed; nothing is skipped.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
# Agda reads and prints Unicode (ℕ, ≡); without a UTF-8 locale it fails with
# "Error when handling error". glibc provides C.UTF-8 without a locale package.
export LC_ALL=C.UTF-8

[ "$#" -gt 0 ] || { echo "usage: $0 PROVER..." >&2; exit 2; }

agda_setup() {
  local lib n
  # -L: in a Guix profile, lib/agda and the library under it are symlinks.
  # The stdlib directory also holds the .agda-lib files of its examples and
  # tests (io, list, ...), so take standard-library.agda-lib by name.
  lib=$(find -L "${GUIX_ENVIRONMENT:?run inside guix shell}/lib/agda" -name 'standard-library.agda-lib')
  n=$(printf '%s' "$lib" | grep -c .)
  [ "$n" -eq 1 ] || { echo "FAIL: expected one standard-library.agda-lib under $GUIX_ENVIRONMENT/lib/agda, found $n" >&2; return 1; }
  AGDA_DIR=$(mktemp -d)
  export AGDA_DIR
  # The gate checks with -W error, and Agda treats interfaces built without it
  # as stale and rechecks the imported library modules. The Guix store is
  # read-only, so it cannot write them there: Agda gets a writable copy of the
  # pinned library instead. The flags stay as the gate sets them; the copy is
  # the same sources, rechecked under them.
  cp -rL "$(dirname "$lib")" "$AGDA_DIR/stdlib"
  chmod -R u+w "$AGDA_DIR/stdlib"
  local copy="$AGDA_DIR/stdlib/$(basename "$lib")"
  # Guix points AGDA_LIBDIRS at the store copy; with both registered the
  # library name is ambiguous, so only the writable copy is registered.
  unset AGDA_LIBDIRS
  printf '%s\n' "$copy" > "$AGDA_DIR/libraries"
  sed -n 's/^name:[[:space:]]*//p' "$copy" > "$AGDA_DIR/defaults"
  echo "agda: standard library $(cat "$AGDA_DIR/defaults") from $lib, checked in a writable copy"
}

failed=0
for p in "$@"; do
  # A prover whose toolchain or setup fails counts as a failure and is not
  # checked; the other provers still run.
  case "$p" in
    idris2) idris2 --version ;;
    agda)   agda --version && agda_setup ;;
    coq)    coqc --version ;;
    lean4)  lean --version ;;
    *) echo "unknown prover: $p" >&2; exit 2 ;;
  esac || { echo "FAIL: $p toolchain or setup" >&2; failed=$((failed + 1)); continue; }
  bash scripts/check-proofs.sh "$p" || failed=$((failed + 1))
  # The Idris2 leg also runs the core reference's behaviour check (ADR 0003).
  if [ "$p" = idris2 ]; then bash tests/core_check.sh || failed=$((failed + 1)); fi
done
exit "$failed"
