#!/bin/bash
# Safe Apply test over the HTTPS API (pvedaemon runs in taint mode, pvesh does not).
# Run as root on a TEST host with the plugin installed:  bash tests/safe-apply-test.sh
# Takes about 5 minutes. Changes only harmless things and reverts them:
#   - port forward on the uplink, TCP 18080 -> 10.10.10.250 (non-existing guest)
#   - firewall lockdown for 192.0.2.0/24 (only meant for hosts with the datacenter firewall OFF)
#   - new bridge vmbr99 10.10.99.1/24 without ports (Network Wizard flow)
# Creates a temporary API token (removed on exit). Prints PASS/FAIL per check.
set -u
N=$(hostname -s)
UP=$(ip route show default | awk '{print $5; exit}')
[ -f /etc/pve/firewall/cluster.fw ] && grep -qiE "^enable: *1" /etc/pve/firewall/cluster.fw && { echo "datacenter firewall is enabled - refusing to run the lockdown test"; exit 1; }
TN=claude-safe
pveum user token remove root@pam $TN >/dev/null 2>&1
TOK=$(pveum user token add root@pam $TN --privsep 0 --output-format json | perl -MJSON -0ne 'print decode_json($_)->{value}')
trap 'pveum user token remove root@pam '$TN' >/dev/null 2>&1; rm -f /root/t-interfaces.before /root/t-nat.before /root/t-nft.before /root/t-cluster.fw.before; echo "== token removed"' EXIT
AUTH="Authorization: PVEAPIToken=root@pam!$TN=$TOK"
B=https://127.0.0.1:8006/api2/json/nodes/$N
api() { local m=$1 p=$2; shift 2; curl -sk -X "$m" -H "$AUTH" "$B/$p" "$@"; echo; }
# over the LAN IP: client IP is not loopback (lockdown client check applies)
LANIP=$(ip -4 -o addr show $UP | awk '{print $4}' | cut -d/ -f1)
apil() { local m=$1 p=$2; shift 2; curl -sk -X "$m" -H "$AUTH" "https://$LANIP:8006/api2/json/nodes/$N/$p" "$@"; echo; }
field() { F="$1" perl -MJSON -0ne 'my $d=eval{decode_json($_)}; my $v=$d; for my $k (split /\./, $ENV{F}) { $v = ref($v) eq "ARRAY" ? $v->[$k] : ref($v) eq "HASH" ? $v->{$k} : undef } print defined $v ? (ref $v ? encode_json($v) : $v) : ""'; }
nft18080() { nft list table ip pve_homelab_nat 2>/dev/null | grep 'dport 18080' | grep -vc 'ip daddr'; }
timers() { systemctl list-timers --all --no-legend 'pve-homelab-rollback-*' 2>/dev/null | wc -l; }
dirs() { ls /var/lib/pve-homelab-tools/rollback 2>/dev/null | tr '\n' ' '; }
# snapshots created since the start of this run (older ones from earlier runs may still exist)
newdirs() { ls /var/lib/pve-homelab-tools/rollback 2>/dev/null | awk -v t="$T0" -F- '$1 >= t' | tr '\n' ' '; }
# state of one rollback id in safe-pending
state_of() { api GET homelab-tools/safe-pending | I="$1" perl -MJSON -0ne 'my $d=decode_json($_)->{data}; print join("", map { $_->{state} } grep { $_->{id} eq $ENV{I} } @$d)'; }
fwd_id() { api GET homelab-tools/nat-status | perl -MJSON -0ne 'my $d=decode_json($_)->{data}; print join(" ", map { $_->{id} } grep { $_->{dport} eq "18080" } @{$d->{forwards}})'; }
ok() { echo "PASS $*"; }
bad() { echo "FAIL $*"; }
check() { if [ "$1" = "$2" ]; then ok "$3 ($1)"; else bad "$3 (got '$1', want '$2')"; fi; }

SINCE=$(date '+%Y-%m-%d %H:%M:%S')
T0=$(date +%s)
cp /etc/network/interfaces /root/t-interfaces.before
cp /etc/pve/homelab-tools/nat/$N.json /root/t-nat.before
cp /etc/pve-homelab-tools/nat.nft /root/t-nft.before
cp /etc/pve/firewall/cluster.fw /root/t-cluster.fw.before 2>/dev/null || rm -f /root/t-cluster.fw.before
echo "== start: pending dirs: [$(dirs)] timers: $(timers)"

echo "== 65 preview"
R=$(api POST homelab-tools/nat-forward -d iface=$UP -d dport=18080 -d to_ip=10.10.10.250 -d preview=1)
echo "$R" | head -c 400; echo
check "$(nft18080)" 0 "preview changes nothing"

echo "== 56 management ports on uplink without force"
R=$(api POST homelab-tools/nat-forward -d iface=$UP -d dport=22 -d to_ip=10.10.10.250 -d rollback=60); echo "$R" | head -c 300; echo
check "$(echo "$R" | field data)" "" "port 22 refused"
R=$(api POST homelab-tools/nat-forward -d iface=$UP -d dport=8000-8010 -d to_ip=10.10.10.250 -d rollback=60); echo "$R" | head -c 300; echo
check "$(echo "$R" | field data)" "" "8000-8010 refused"
check "$(newdirs)" "" "no snapshot left after refusals"

echo "== 52 forward with rollback, let it expire"
R=$(api POST homelab-tools/nat-forward -d iface=$UP -d dport=18080 -d to_ip=10.10.10.250 -d rollback=60 -d comment=safetest)
echo "$R"
ID=$(echo "$R" | field data.rollback.id)
[ -n "$ID" ] && ok "rollback id $ID" || bad "no rollback id"
nft list table ip pve_homelab_nat | grep 18080
check "$(nft18080)" 1 "forward active"
check "$(timers)" 1 "one timer"
P=$(api GET homelab-tools/safe-pending); echo "$P"
check "$(state_of "$ID")" pending "safe-pending shows pending"

echo "== 58 second change while pending"
R=$(api POST homelab-tools/nat-forward -d iface=$UP -d dport=18081 -d to_ip=10.10.10.250 -d rollback=60); echo "$R" | head -c 300; echo
echo "$R" | grep -q 'still waiting for confirmation' && ok "second change refused" || bad "second change not refused"

echo "   waiting 70 s for the automatic rollback ..."
sleep 70
check "$(nft18080)" 0 "forward gone after rollback"
check "$(fwd_id)" "" "forward gone from config"
cmp -s /etc/pve/homelab-tools/nat/$N.json /root/t-nat.before && ok "nat json identical" || bad "nat json differs"
cmp -s /etc/pve-homelab-tools/nat.nft /root/t-nft.before && ok "nat.nft identical" || bad "nat.nft differs"
check "$(timers)" 0 "no timer left"
P=$(api GET homelab-tools/safe-pending); echo "$P"
check "$(state_of "$ID")" reverted "safe-pending shows reverted"
journalctl -t pve-homelab-tools --since "$SINCE" --no-pager -o cat | tail -3

echo "== 54 revert now"
R=$(api POST homelab-tools/nat-forward -d iface=$UP -d dport=18080 -d to_ip=10.10.10.250 -d rollback=60 -d comment=safetest)
ID=$(echo "$R" | field data.rollback.id); echo "id=$ID"
check "$(nft18080)" 1 "forward active"
T=$(date +%s); R=$(api POST homelab-tools/safe-revert -d id=$ID); echo "$R"
echo "   revert took $(( $(date +%s) - T )) s"
check "$(nft18080)" 0 "forward gone at once"
check "$(timers)" 0 "no timer left"
R=$(api POST homelab-tools/safe-confirm -d id=$ID); echo "$R" | head -c 300; echo
check "$(echo "$R" | field data.success)" "" "confirm after revert refused"

echo "== 53 keep changes"
R=$(api POST homelab-tools/nat-forward -d iface=$UP -d dport=18080 -d to_ip=10.10.10.250 -d rollback=60 -d comment=safetest)
ID=$(echo "$R" | field data.rollback.id); echo "id=$ID"
R=$(api POST homelab-tools/safe-confirm -d id=$ID); echo "$R"
check "$(echo "$R" | field data.success)" 1 "confirm ok"
check "$(timers)" 0 "timer stopped"
[ -d /var/lib/pve-homelab-tools/rollback/$ID ] && bad "snapshot dir still there" || ok "snapshot dir deleted"
sleep 65
check "$(nft18080)" 1 "forward still active after 65 s"
for F in $(fwd_id); do api DELETE "homelab-tools/nat-forward?id=$F" | head -c 200; echo; done
check "$(nft18080)" 0 "test forward deleted"
cmp -s /etc/pve/homelab-tools/nat/$N.json /root/t-nat.before && ok "nat json back to start" || bad "nat json differs from start"

echo "== 59 firewall lockdown (datacenter firewall off, cluster.fw absent: $( [ -f /etc/pve/firewall/cluster.fw ] && echo present || echo absent ))"
R=$(apil POST homelab-tools/firewall-preset -d preset=lockdown -d scope=cluster -d source=192.0.2.0/24 -d preview=1); echo "$R" | head -c 500; echo
R=$(apil POST homelab-tools/firewall-preset -d preset=lockdown -d scope=cluster -d source=192.0.2.0/24 -d rollback=60); echo "$R" | head -c 300; echo
check "$(echo "$R" | field data.success)" "" "lockdown outside own network refused without force"
R=$(apil POST homelab-tools/firewall-preset -d preset=lockdown -d scope=cluster -d source=192.0.2.0/24 -d rollback=60 -d force=1); echo "$R"
ID=$(echo "$R" | field data.rollback.id); echo "id=$ID"
[ -f /etc/pve/firewall/cluster.fw ] && ok "cluster.fw written" || bad "cluster.fw missing"
grep -c local_network /etc/pve/firewall/cluster.fw 2>/dev/null
echo "   waiting 70 s ..."
sleep 70
if [ -f /root/t-cluster.fw.before ]; then cmp -s /etc/pve/firewall/cluster.fw /root/t-cluster.fw.before && ok "cluster.fw restored" || bad "cluster.fw differs"; else [ -f /etc/pve/firewall/cluster.fw ] && bad "cluster.fw still there" || ok "cluster.fw removed again"; fi
ls -la /etc/pve/homelab-tools/firewall-state.json 2>&1 | tail -1
check "$(timers)" 0 "no timer left"

echo "== 62 network wizard flow, let it expire"
R=$(api POST homelab-tools/safe-begin -d kind=network -d timeout=180 -d description=safetest-network); echo "$R"
ID=$(echo "$R" | field data.id)
R=$(api POST network -d iface=vmbr99 -d type=bridge -d cidr=10.10.99.1/24 -d autostart=1 -d comments=safetest); echo "$R"
R=$(api PUT network); echo "$R"
UPID=$(echo "$R" | field data)
for i in $(seq 1 30); do S=$(api GET "tasks/$(perl -MURI::Escape -e 'print uri_escape($ARGV[0])' "$UPID")/status" | field data.status); [ "$S" = stopped ] && break; sleep 2; done
echo "   reload task: $S $(api GET "tasks/$(perl -MURI::Escape -e 'print uri_escape($ARGV[0])' "$UPID")/status" | field data.exitstatus)"
ip -br addr show vmbr99 2>&1
R=$(api POST homelab-tools/safe-arm -d id=$ID -d timeout=60); echo "$R"
echo "   waiting 75 s ..."
sleep 75
ip link show vmbr99 >/dev/null 2>&1 && bad "vmbr99 still exists" || ok "vmbr99 removed"
cmp -s /etc/network/interfaces /root/t-interfaces.before && ok "interfaces identical" || { bad "interfaces differ"; diff /root/t-interfaces.before /etc/network/interfaces; }
[ -f /etc/network/interfaces.new ] && bad "interfaces.new left" || ok "no interfaces.new"
check "$(timers)" 0 "no timer left"
ip -br addr | grep -v '^veth\|^tap\|^fw'

echo "== taint / errors in daemons"
journalctl -u pvedaemon -u pveproxy --since "$SINCE" --no-pager -o cat | grep -iE 'insecure|homelab|error' | grep -v 'authentication failure' | tail -10
SUF=$(ls /var/lib/pve-homelab-tools/rollback | sed 's/.*-//')
echo "== id suffixes: $(echo $SUF) duplicates: [$(echo "$SUF" | sort | uniq -d | tr '\n' ' ')]"
echo "== end: dirs [$(dirs)] timers $(timers)"
