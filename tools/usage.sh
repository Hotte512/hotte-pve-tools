#!/bin/bash
# Rough usage count: downloads of the release asset "ping" per release (the plugin downloads it once a day
# per node with the automatic update check, unless "Count this installation" is switched off).
# Needs bash and the GitHub CLI (gh, logged in with "gh auth login"); on Windows run it in Git Bash.
# Usage: tools/usage.sh [state-file]
#   With a state file, the change since the last run is shown and the state is updated.
# Limits: an estimate only. Cluster nodes count individually, offline hosts and hosts with the
# count switched off are missing, a node counts at most about once a day (more with frequent restarts
# of the overview page after the cache expired). Downloads per day ~ active nodes.
#
# Usage: tools/usage.sh --daily [days]
#   Pings and .deb downloads per day (all releases together), from usage.csv on the branch
#   "usage-stats" (written once a day by .github/workflows/usage-stats.yml), plus a row "now".
#   Pings per day ~ nodes that ran the plugin that day.
set -euo pipefail
repo="${GITHUB_REPOSITORY:-Hotte512/hotte-pve-tools}"

if [ "${1:-}" = "--daily" ]; then
    days="${2:-14}"
    [[ "$days" =~ ^[0-9]+$ ]] || { echo "days must be a number" >&2; exit 1; }
    csv="$(gh api -H 'Accept: application/vnd.github.raw' "repos/$repo/contents/usage.csv?ref=usage-stats")" || {
        echo "No usage.csv on branch usage-stats yet (workflow 'Usage stats' has not run)." >&2; exit 1; }
    now="$(gh api --paginate "repos/$repo/releases" \
        --jq '.[] | "now,\(.tag_name),\((.assets[] | select(.name == "ping") | .download_count) // 0),\((.assets[] | select(.name | endswith(".deb")) | .download_count) // 0)"')"
    printf '%s\n%s\n' "$csv" "$now" | awk -F, -v days="$days" '
        NR == 1 || NF < 4 { next }
        { if (!($1 in seen)) { seen[$1] = 1; order[++n] = $1 }; p[$1] += $3; d[$1] += $4 }
        END {
            printf "%-12s %8s %8s %10s %8s\n", "DATE (UTC)", "PINGS", "+/DAY", "DEB-DL", "+/DAY"
            start = (n > days + 1) ? n - days : 1
            for (i = start; i <= n; i++) {
                k = order[i]
                dp = (i > 1) ? p[k] - p[order[i-1]] : "-"
                dd = (i > 1) ? d[k] - d[order[i-1]] : "-"
                printf "%-12s %8d %8s %10d %8s\n", k, p[k], dp, d[k], dd
            }
            print "Rows are taken at about 03:17 UTC; \"now\" counts from the last row until now."
        }'
    exit 0
fi

state="${1:-}"

data="$(gh api --paginate "repos/$repo/releases" \
    --jq '.[] | [.tag_name, ((.assets[] | select(.name == "ping") | .download_count) // 0), ((.assets[] | select(.name | endswith(".deb")) | .download_count) // 0)] | @tsv')"

declare -A prev=()
if [ -n "$state" ] && [ -f "$state" ]; then
    while IFS=$'\t' read -r tag count; do prev["$tag"]="$count"; done < <(grep -v '^#' "$state")
    echo "Changes since $(sed -n 's/^# //p' "$state" | head -1)"
fi

printf '%-16s %8s %8s %8s\n' RELEASE PINGS DELTA DEB-DL
total=0; delta_total=0
while IFS=$'\t' read -r tag pings debs; do
    [ -n "$tag" ] || continue
    delta=""
    if [ -n "${prev[$tag]+x}" ]; then delta=$((pings - prev[$tag])); delta_total=$((delta_total + delta)); fi
    printf '%-16s %8s %8s %8s\n' "$tag" "$pings" "${delta:--}" "$debs"
    total=$((total + pings))
done <<< "$data"
printf '%-16s %8s %8s\n' TOTAL "$total" "$( [ ${#prev[@]} -gt 0 ] && echo "$delta_total" || echo -)"

if [ -n "$state" ]; then
    { echo "# $(date -u +%Y-%m-%dT%H:%MZ)"; awk -F'\t' 'NF { print $1 "\t" $2 }' <<< "$data"; } > "$state"
fi
