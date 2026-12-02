#!/bin/bash
# ============================================================
# Hotte Lab Tools for Proxmox VE - smoke test - run as root ON A PVE TEST HOST
#
#   ./tests/smoke-test.sh            read-only checks (safe)
#   ./tests/smoke-test.sh --write    additionally exercises write endpoints
#                                    that are easy to undo: firewall presets
#                                    (cluster + host), a port forward
#
# No credentials needed: pvesh runs as root@pam locally.
# ============================================================

set -uo pipefail

NODE="$(hostname)"
WRITE=0
[[ "${1:-}" == "--write" ]] && WRITE=1

PASS=0; FAIL=0
ok()   { echo -e "\033[0;32m[PASS]\033[0m $1"; PASS=$((PASS+1)); }
bad()  { echo -e "\033[0;31m[FAIL]\033[0m $1"; FAIL=$((FAIL+1)); }
info() { echo -e "\033[0;34m[INFO]\033[0m $1"; }

[[ $EUID -eq 0 ]] || { echo "run as root"; exit 1; }
command -v pvesh >/dev/null || { echo "not a PVE host"; exit 1; }

START_TS="$(date '+%Y-%m-%d %H:%M:%S')"
info "$(pveversion)"
info "node: $NODE"

# ---- 1. installation state ------------------------------------------------
grep -q 'BEGIN pve-homelab-tools' /usr/share/pve-manager/index.html.tpl \
    && ok "index.html.tpl patched" || bad "index.html.tpl not patched"
grep -q 'BEGIN pve-homelab-tools' /usr/share/perl5/PVE/API2/Nodes.pm \
    && ok "Nodes.pm patched" || bad "Nodes.pm not patched"
perl -c /usr/share/perl5/PVE/API2/HomelabTools.pm >/dev/null 2>&1 \
    && ok "HomelabTools.pm compiles" || bad "HomelabTools.pm does not compile"
perl -e 'use PVE::API2::Nodes;' >/dev/null 2>&1 \
    && ok "patched Nodes.pm loads" || bad "patched Nodes.pm does not load"
systemctl is-active -q pveproxy && systemctl is-active -q pvedaemon \
    && ok "pveproxy + pvedaemon running" || bad "pveproxy/pvedaemon not running"

# ---- 2. GUI files are served ---------------------------------------------
for f in /usr/share/pve-manager/js/homelab/*.js; do
    name="$(basename "$f")"
    code="$(curl -sk -o /dev/null -w '%{http_code}' "https://127.0.0.1:8006/pve2/js/homelab/${name}")"
    [[ "$code" == "200" ]] && ok "served: $name" || bad "not served ($code): $name"
    if command -v node >/dev/null; then
        node --check "$f" 2>/dev/null && ok "JS syntax: $name" || bad "JS syntax: $name"
    fi
done
curl -sk https://127.0.0.1:8006/ | grep -q '/pve2/js/homelab/00-HomelabCommon.js' \
    && ok "index page includes plugin scripts" || bad "index page does not include plugin scripts"

# ---- 3. read-only API endpoints ------------------------------------------
api_get() {
    local path="$1"
    local out
    if out="$(pvesh get "/nodes/${NODE}/homelab-tools${path}" --output-format json 2>&1)"; then
        ok "GET homelab-tools${path}"
        echo "$out" | head -c 300 | sed 's/^/        /'; echo
    else
        bad "GET homelab-tools${path}: $out"
    fi
}
ls /usr/share/pve-manager/templates/default/homelab-host-backup-*.hbs >/dev/null 2>&1 \
    && ok "notification templates installed" || bad "notification templates missing"
if dpkg-query -W -f='${Status}' hotte-pve-tools 2>/dev/null | grep -q 'ok installed'; then
    info "installed as package hotte-pve-tools $(dpkg-query -W -f='${Version}' hotte-pve-tools)"
fi
api_get ""
api_get "/storage-status"
api_get "/backup-status"
api_get "/single-node-status"
api_get "/firewall-overview"
api_get "/proxy-status"
api_get "/host-backup-status"
api_get "/nat-status"
api_get "/ip-overview"
api_get "/disk-health"
api_get "/certificates"
if [[ -f "/etc/pve/homelab-tools/host-backup/${NODE}.json" ]]; then
    api_get "/host-backup-snapshots"
else
    info "no host backup configured: skipping host-backup-snapshots"
fi
command -v proxmox-backup-client >/dev/null && ok "proxmox-backup-client installed" || bad "proxmox-backup-client missing"
command -v nft >/dev/null && ok "nft installed" || bad "nft missing (needed for Port Forwarding)"
command -v smartctl >/dev/null && ok "smartctl installed" || bad "smartctl missing (needed for Disk Health)"
# NPMplus calls need a configured CT + stored login; skip otherwise
if [[ -s /etc/pve/priv/homelab-tools/npmplus-credentials.json ]]; then
    api_get "/proxy-routes"
    api_get "/proxy-access-lists"
else
    info "no NPMplus login stored: skipping proxy-routes / proxy-access-lists"
fi

# ---- 4. optional write tests ---------------------------------------------
if [[ $WRITE -eq 1 ]]; then
    info "write tests: firewall preset 'ssh' (adds 1 rule to cluster.fw, removed again)"
    cp -a /etc/pve/firewall/cluster.fw /root/cluster.fw.before-smoke 2>/dev/null || true
    if pvesh create "/nodes/${NODE}/homelab-tools/firewall-preset" --preset ssh >/dev/null 2>&1; then
        grep -q 'homelab-preset:ssh' /etc/pve/firewall/cluster.fw \
            && ok "firewall preset written" || bad "firewall preset not found in cluster.fw"
        # second call must not add duplicates
        pvesh create "/nodes/${NODE}/homelab-tools/firewall-preset" --preset ssh >/dev/null 2>&1
        [[ "$(grep -c 'SSH (homelab-preset:ssh)' /etc/pve/firewall/cluster.fw)" == "1" ]] \
            && ok "firewall preset idempotent" || bad "firewall preset duplicated"
        # remove via API
        pvesh delete "/nodes/${NODE}/homelab-tools/firewall-preset" --preset ssh >/dev/null 2>&1
        grep -q 'homelab-preset:ssh' /etc/pve/firewall/cluster.fw \
            && bad "firewall preset not removed" || ok "firewall preset removed via API"
        # undo
        if [[ -f /root/cluster.fw.before-smoke ]]; then
            cp /root/cluster.fw.before-smoke /etc/pve/firewall/cluster.fw
        else
            sed -i '/homelab-preset:ssh/d' /etc/pve/firewall/cluster.fw
        fi
        info "cluster.fw restored"
    else
        bad "firewall preset call failed"
    fi

    info "write tests: host preset 'ping' in host.fw (removed again)"
    if pvesh create "/nodes/${NODE}/homelab-tools/firewall-preset" --preset ping --scope host >/dev/null 2>&1 \
        && grep -q 'homelab-preset:ping' "/etc/pve/nodes/${NODE}/host.fw"; then
        ok "host.fw preset written"
        pvesh delete "/nodes/${NODE}/homelab-tools/firewall-preset" --preset ping --scope host >/dev/null 2>&1
        grep -q 'homelab-preset:ping' "/etc/pve/nodes/${NODE}/host.fw" && bad "host.fw preset not removed" || ok "host.fw preset removed"
    else
        bad "host.fw preset call failed"
    fi

    info "write tests: port forward 18080 -> 192.0.2.10:80 (TEST-NET, removed again)"
    iface="$(ip -4 route show default | awk '{print $5; exit}')"
    if out="$(pvesh create "/nodes/${NODE}/homelab-tools/nat-forward" --iface "${iface:-vmbr0}" --proto tcp --dport 18080 \
            --to_ip 192.0.2.10 --to_port 80 --comment smoke-test 2>&1)"; then
        nft list table ip pve_homelab_nat | grep -q 'dport 18080' && ok "nat rule loaded" || bad "nat rule not in nftables"
        id="$(pvesh get "/nodes/${NODE}/homelab-tools/nat-status" --output-format json \
            | perl -MJSON -e 'my $d = decode_json(<STDIN>); print((grep { $_->{dport} eq "18080" } @{$d->{forwards}})[0]->{id} // "")')"
        if [[ -n "$id" ]] && pvesh delete "/nodes/${NODE}/homelab-tools/nat-forward" --id "$id" >/dev/null 2>&1; then
            ok "nat rule removed"
        else
            bad "nat rule could not be removed (id '$id')"
        fi
    else
        bad "nat-forward failed: $out"
    fi
else
    info "write tests skipped (use --write)"
fi

# ---- 5. errors in the service logs since start ----------------------------
errs="$(journalctl -u pveproxy -u pvedaemon --since "$START_TS" --no-pager 2>/dev/null | grep -iE 'homelab|HomelabTools|error' || true)"
if [[ -z "$errs" ]]; then
    ok "no errors in pveproxy/pvedaemon log"
else
    bad "log entries:"; echo "$errs" | sed 's/^/        /'
fi

echo
echo "passed: $PASS  failed: $FAIL"
[[ $FAIL -eq 0 ]]
