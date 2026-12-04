#!/bin/bash
# Rough usage count: downloads of the release asset "ping" per release (the plugin downloads it once a day
# per node with the automatic update check, unless "Count this installation" is switched off).
# Needs bash and the GitHub CLI (gh, logged in with "gh auth login"); on Windows run it in Git Bash.
# Usage: tools/usage.sh [state-file]
#   With a state file, the change since the last run is shown and the state is updated.
# Limits: an estimate only. Cluster nodes count individually, offline hosts and hosts with the
# count switched off are missing, a node counts at most about once a day (more with frequent restarts
# of the overview page after the cache expired). Downloads per day ~ active nodes.
set -euo pipefail
repo="${GITHUB_REPOSITORY:-Hotte512/hotte-pve-tools}"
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
