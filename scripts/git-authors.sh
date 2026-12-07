#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
#
# git-authors.sh [REV]   git-authors/v0: who committed to each file at REV
#
# One pass over `git log REV` (default HEAD), following no renames: for each
# file present at REV, the distinct author names of the commits that touched
# that path, in first-seen order (newest first). Prints git-authors/v0 on
# stdout; observe uses it as the per-file credit surface `git-log:<path>`.
# A shallow clone gives only the authors of the history it has; the output
# says nothing about commits it cannot see. Needs git and jq.
set -euo pipefail
rev="$(git rev-parse --verify "${1:-HEAD}^{commit}")"

# The files present at REV, one per line. awk reads them as its first input
# rather than as one -v argument, which Linux caps at 128 KiB.
present="$(mktemp)"
trap 'rm -f "$present"' EXIT
git ls-tree -r --name-only "$rev" > "$present"
if [ ! -s "$present" ]; then  # no files at REV: nothing to credit
  jq -n -S -c --arg rev "$rev" '{schema: "git-authors/v0", rev: $rev, files: []}'
  exit 0
fi

# Records: an author line marked with a sentinel, then file names. A merge
# lists the files it changed against every parent (dense combined diff), so
# whoever resolved a conflict is credited for that file and not for the
# files the merged branch brought in (-m would credit them for those too).
git log --no-renames --diff-merges=dense-combined --format='%x01%an' --name-only "$rev" |
awk '
  NR == FNR { keep[$0] = 1; next }
  /^\001/ { author = substr($0, 2); next }
  $0 == "" { next }
  ($0 in keep) && !((($0) SUBSEP author) in seen) {
    seen[$0, author] = 1
    print $0 "\t" author
  }' "$present" - |
jq -R -s -S -c --arg rev "$rev" '
  split("\n") | map(select(length > 0) | split("\t") | {path: .[0], author: .[1]})
  | reduce .[] as $r ({}; .[$r.path] += [$r.author])
  | to_entries | sort_by(.key) | map({path: .key, authors: .value})
  | {schema: "git-authors/v0", rev: $rev, files: .}'
