#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Regenerate action pins, then restore license headers displaced by the banner.
# Usage: bash scripts/update-actions-lock.sh [--relock]
set -euo pipefail

if [ "$#" -gt 1 ] || { [ "$#" -eq 1 ] && [ "$1" != --relock ]; }; then
    echo 'Usage: bash scripts/update-actions-lock.sh [--relock]' >&2
    exit 2
fi
cd "$(dirname "${BASH_SOURCE[0]}")/.."
gh actions-lock "$@"

# gh actions-lock prepends its banner above the licence. Where a workflow's
# leading comment block (comment and blank lines) holds exactly one SPDX line
# and the banner, put the SPDX line first, the banner second, then the rest of
# that block in its order, then the body. Other files are left alone.
banner='# This workflow is managed by gh actions-lock.'
for path in .github/workflows/*.yml .github/workflows/*.yaml; do
    [ -f "$path" ] || continue
    awk -v banner="$banner" '
        { line[NR] = $0 }
        END {
            n = NR; h = 0
            while (h < n && (line[h + 1] ~ /^#/ || line[h + 1] ~ /^[[:space:]]*$/)) h++
            spdx = 0; spdx_i = 0; has_banner = 0
            for (i = 1; i <= h; i++) {
                if (index(line[i], "# SPDX-License-Identifier:") == 1) { spdx++; spdx_i = i }
                l = line[i]; sub(/[[:space:]]+$/, "", l)
                if (l == banner) has_banner = 1
            }
            if (spdx != 1 || !has_banner) { for (i = 1; i <= n; i++) print line[i]; exit }
            print line[spdx_i]; print banner
            for (i = 1; i <= h; i++) {
                l = line[i]; sub(/[[:space:]]+$/, "", l)
                if (i != spdx_i && l != banner && line[i] != line[spdx_i]) print line[i]
            }
            for (i = h + 1; i <= n; i++) print line[i]
        }' "$path" > "$path.tmp"
    if cmp -s "$path" "$path.tmp"; then rm -f "$path.tmp"; else mv "$path.tmp" "$path"; fi
done
