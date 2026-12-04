#!/bin/bash
# Static check of PVE/API2/HomelabTools.pm without a PVE host (CI and local):
#   - only ASCII in the module (non-ASCII literals arrive double-encoded in the GUI)
#   - compiles under taint mode (perl -T -c), like in pvedaemon/pveproxy
#   - every API method passes PVE::JSONSchema::validate_method_info (same check PVE runs)
#   - writing methods (POST/PUT/DELETE) are protected, every method has permissions
# Uses the real pve-common sources (pinned commit) and tiny stubs for pve-cluster, pve-access-control
# and pve-storage (tests/stubs). Needs the Perl libraries pve-common uses (see build.yml for the Debian names).
#
# Usage: bash tests/perl-check.sh            (clones pve-common into a temp dir)
#        PVE_COMMON_DIR=/path bash tests/perl-check.sh   (use an existing checkout)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MODULE="$ROOT/PVE/API2/HomelabTools.pm"
# pve-common 9.2.15 (PVE 9.x); bump together with the tested PVE version
PVE_COMMON_REF="${PVE_COMMON_REF:-54925b0ac565c164355f154b7f97d9cc031005cc}"

fail=0
pass() { echo "[PASS] $*"; }
bad()  { echo "[FAIL] $*"; fail=1; }

# 1. ASCII only
if LC_ALL=C grep -nP '[^\x00-\x7F]' "$MODULE" >/tmp/perl-check-ascii.$$ 2>/dev/null; then
    bad "non-ASCII characters in HomelabTools.pm:"; head -5 /tmp/perl-check-ascii.$$
else
    pass "HomelabTools.pm is ASCII only"
fi
rm -f /tmp/perl-check-ascii.$$

# pve-common sources
if [[ -z "${PVE_COMMON_DIR:-}" ]]; then
    PVE_COMMON_DIR="$(mktemp -d)/pve-common"
    git init -q "$PVE_COMMON_DIR"
    git -C "$PVE_COMMON_DIR" fetch -q --depth 1 https://github.com/proxmox/pve-common.git "$PVE_COMMON_REF"
    git -C "$PVE_COMMON_DIR" checkout -q FETCH_HEAD
fi
INC=(-I"$ROOT/tests/stubs" -I"$PVE_COMMON_DIR/src" -I"$ROOT")

# 2. compile under taint mode
if out=$(perl -T "${INC[@]}" -c "$MODULE" 2>&1); then
    pass "perl -T -c"
else
    bad "perl -T -c:"; echo "$out"
fi

# 3. + 4. method schemas and conventions
if out=$(perl -T "${INC[@]}" -e '
    use strict; use warnings;
    use PVE::API2::HomelabTools;
    my $class = "PVE::API2::HomelabTools";
    PVE::RESTHandler::validate_method_schemas();
    my ($n, @err) = (0);
    for my $m (@{ $class->method_attributes() }) {
        $n++;
        my $id = "$m->{method} $m->{path} ($m->{name})";
        push @err, "$id: no permissions" if !$m->{permissions};
        push @err, "$id: writing method is not protected"
            if $m->{method} ne "GET" && !$m->{protected};
    }
    print "$n methods\n";
    if (@err) { print "$_\n" for @err; exit 1; }
' 2>&1); then
    pass "method schemas and conventions: $out"
else
    bad "method schemas / conventions:"; echo "$out"
fi

exit $fail
