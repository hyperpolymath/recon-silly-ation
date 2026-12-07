#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
#
# deed-facts.sh TABLE [DEED]   deed-facts/v0 for every deed field TABLE names
#
# Reads the slot table (slot-table/v0), and for each source {"from":"deed",
# "clause":C,"key":K} asks scripts/deed-field.sh DEED C K, the estate's one
# shell reader for deeds. Prints deed-facts/v0 on stdout: the deed's path,
# its sha256, and one fact per field the deed states. A field the deed does
# not state is left out, and observe reports it as a gap. DEED defaults to
# the one *_chora.deed in the current directory. Needs jq and sha256sum.
# Exit 2 on a usage error or an unreadable deed.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

[ "$#" -ge 1 ] && [ "$#" -le 2 ] || { echo "usage: $0 TABLE [DEED]" >&2; exit 2; }
table="$1"
deed="${2:-$(bash "$here/deed-field.sh" --find .)}" || { echo "deed-facts: no single *_chora.deed here" >&2; exit 2; }
[ -r "$deed" ] || { echo "deed-facts: cannot read $deed" >&2; exit 2; }
deed="${deed#./}"   # surfaces are repo-relative paths

# Read the table first and fail on a bad one: a jq failure inside a process
# substitution would not stop the loop, and an empty fact list would then
# claim the deed states none of the fields.
wanted="$(jq -r '.slots[].sources[] | select(.from == "deed") | "\(.clause)\u001f\(.key)"' "$table")" ||
  { echo "deed-facts: cannot read the slot table $table" >&2; exit 2; }

facts='[]'
while IFS=$'\x1f' read -r clause key; do
  [ -n "$key" ] || continue
  # Exit 1 from deed-field.sh means the field is absent: leave it out.
  # (The separator is 0x1f, not a tab: read collapses leading whitespace
  # separators, which would drop the empty clause that names the header.)
  if value="$(bash "$here/deed-field.sh" "$deed" "$clause" "$key")"; then
    facts="$(jq -c --arg c "$clause" --arg k "$key" --arg v "$value" '. + [{clause: $c, key: $k, value: $v}]' <<<"$facts")"
  else
    rc=$?
    [ "$rc" -eq 1 ] || { echo "deed-facts: deed-field.sh failed ($rc) on $clause $key" >&2; exit 2; }
  fi
done < <(printf '%s\n' "$wanted" | sort -u)

jq -n -S -c --arg p "$deed" --arg h "$(sha256sum "$deed" | cut -d' ' -f1)" --argjson f "$facts" \
  '{schema: "deed-facts/v0", path: $p, sha256: $h, facts: $f}'
