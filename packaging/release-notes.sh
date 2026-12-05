#!/bin/bash
# Release notes for one version from WHATS-NEW.md (plain language) and CHANGELOG.md (technical).
# Usage: packaging/release-notes.sh <version>   e.g. 0.11.0 or 0.11.0-rc1
# Section lookup per file: "## [<version>]", then "## [<version without -rcN>]", then "## [Unreleased]".
# Optional "## Test status" from TESTING-STATUS.md (what was checked on the test host, what not, request for feedback).
# The plugin splits the result at the headings "## Test status" and "## Technical changes" (keep the headings).
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

ver="${1:?version missing}"
base="${ver%%-*}"
repo="${GITHUB_REPOSITORY:-Hotte512/hotte-pve-tools}"

# print the body of section "## [$2]" of file $1 (up to the next "## [" heading, trailing --- removed)
section() {
    awk -v h="## [$2]" '
        index($0, h) == 1 { f = 1; next }
        f && /^## \[/ { exit }
        f { print }
    ' "$1" | sed -e '/^---$/d' | sed -e :a -e '/^\n*$/{$d;N;ba' -e '}' | sed -e '/./,$!d'
}

pick() {
    local file="$1" s
    for h in "$ver" "$base" "Unreleased"; do
        s="$(section "$file" "$h")"
        if [ -n "$(echo "$s" | tr -d '[:space:]')" ]; then
            echo "$s"
            return
        fi
    done
    echo "(no entry)"
}

tests="$(pick TESTING-STATUS.md)"
if [ "$tests" != "(no entry)" ]; then
    tests="$(printf '## Test status

%s

This is a check on one test host, not proof for production use. Used one of these features? Please tell us whether it worked and in which setup - also if it just worked:
[give test feedback](https://github.com/%s/issues/new?template=test_feedback.yml). Thank you!

' "$tests" "$repo")"
else
    tests=""
fi

cat <<EOF
## What's new

$(pick WHATS-NEW.md)

$tests

## Technical changes

$(pick CHANGELOG.md)

---
Full history: [WHATS-NEW.md](https://github.com/$repo/blob/main/WHATS-NEW.md) · [CHANGELOG.md](https://github.com/$repo/blob/main/CHANGELOG.md) · [Test status](https://github.com/$repo/blob/main/TESTING-STATUS.md)
EOF
