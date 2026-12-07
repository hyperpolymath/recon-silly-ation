#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
#
# git_authors_test.sh   scripts/git-authors.sh on planted repositories
#
# 1. A merge whose author resolved a conflict in f.txt: that author is
#    credited for f.txt, and not for h.txt, which the merged branch brought
#    in (the dense combined diff; -m would credit them for it).
# 2. A tree whose file list exceeds the 128 KiB cap on one argv string: the
#    script still runs and lists every file.
# Needs git and jq. Exits non-zero on any failure.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
SCRIPT="$PWD/scripts/git-authors.sh"
w=$(mktemp -d)
trap 'rm -rf "$w"' EXIT
failed=0
check() { if [ "$2" = true ]; then echo "ok   $1"; else echo "FAIL $1"; failed=1; fi; }
g() { git -c user.name="$1" -c user.email=test@example.invalid -c commit.gpgsign=false "${@:2}"; }

r="$w/merge"; git init -q "$r"; cd "$r"
echo a > f.txt; echo b > g.txt; g Alice add .; g Alice commit -qm base
g Alice checkout -qb feat; echo feat > f.txt; echo h > h.txt; g Bob add .; g Bob commit -qm feat
g Alice checkout -q -; echo main > f.txt; g Alice commit -qam main
g Carol merge -q feat >/dev/null 2>&1 || true
echo resolved > f.txt; g Carol add f.txt; g Carol commit -qm "merge feat, resolve f.txt"
out=$(bash "$SCRIPT")
check "the conflict resolver is credited for the resolved file" \
  "$(jq '.files[] | select(.path == "f.txt") | .authors | index("Carol") != null' <<<"$out")"
check "the merger is not credited for the merged branch's files" \
  "$(jq '.files[] | select(.path == "h.txt") | .authors == ["Bob"]' <<<"$out")"
check "every file at HEAD is listed" "$(jq '[.files[].path] == ["f.txt", "g.txt", "h.txt"]' <<<"$out")"

r="$w/big"; git init -q "$r"; cd "$r"
long=$(printf 'd%.0s' $(seq 1 120))
for i in $(seq 1 1500); do mkdir -p "$long"; echo "$i" > "$long/file-$i.txt"; done
g Dana add .; g Dana commit -qm many
bytes=$(git ls-tree -r --name-only HEAD | wc -c)
out=$(bash "$SCRIPT")
check "a file list of $bytes bytes (over 131072) is read in full" \
  "$(jq '.files | length == 1500' <<<"$out")"

r="$w/empty"; git init -q "$r"; cd "$r"; g Erin commit -q --allow-empty -m empty
check "a revision with no files gives an empty list" "$(bash "$SCRIPT" | jq '.files == []')"

[ "$failed" -eq 0 ] && echo "GIT AUTHORS: PASS" || { echo "GIT AUTHORS: FAIL"; exit 1; }
