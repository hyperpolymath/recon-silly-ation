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

# Records: an author line marked with a NUL-free sentinel, then file names.
git log --no-renames --format='%x01%an' --name-only "$rev" |
awk -v present="$(git ls-tree -r --name-only "$rev" | tr '\n' '\001')" '
  BEGIN { n = split(present, ps, "\001"); for (i = 1; i <= n; i++) if (ps[i] != "") keep[ps[i]] = 1 }
  /^\001/ { author = substr($0, 2); next }
  $0 == "" { next }
  ($0 in keep) && !((($0) SUBSEP author) in seen) {
    seen[$0, author] = 1
    print $0 "\t" author
  }' |
jq -R -s -S -c --arg rev "$rev" '
  split("\n") | map(select(length > 0) | split("\t") | {path: .[0], author: .[1]})
  | reduce .[] as $r ({}; .[$r.path] += [$r.author])
  | to_entries | sort_by(.key) | map({path: .key, authors: .value})
  | {schema: "git-authors/v0", rev: $rev, files: .}'
