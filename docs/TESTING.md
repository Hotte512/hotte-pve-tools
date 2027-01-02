# Testing on a PVE test host

Never test on a production host first. A throw-away PVE 9.3.x VM (nested
virtualization is fine) is ideal; take a snapshot of it before installing.

## 0. Preferred: install the .deb package

Get `hotte-pve-tools_0.10.0_all.deb` from GitHub (*Actions → Build → Artifacts*, or a release) or build it with
`./build-deb.sh`, copy it to the host and run `apt install ./hotte-pve-tools_0.10.0_all.deb`. The package runs the
same installer (checks + rollback). Then continue with section 3. Sections 1-2 are the manual way.

## 1. Copy the plugin to the host

From the machine with the plugin folder (Windows: PowerShell or WinSCP):

```bash
scp -r C:\Pfad\zu\hotte-pve-tools root@<test-host>:/root/hotte-pve-tools
```

## 2. Install

```bash
ssh root@<test-host>
cd /root/hotte-pve-tools
pveversion                      # expect pve-manager/9.3.x
bash install.sh install         # compiles + verifies before restarting services
bash install.sh status
```

The installer aborts (and rolls back `Nodes.pm`) if the patched API does not load.

## 3. Automated smoke test

```bash
bash tests/smoke-test.sh            # read-only
bash tests/smoke-test.sh --write    # also applies + removes firewall presets (cluster + host) and a port forward
bash tests/smoke-test.sh --no-https # skip the HTTPS checks (no temporary API token)
```

The script also calls every GET endpoint through `https://127.0.0.1:8006` with a temporary API token
(`root@pam!smoke-<pid>`, created and removed by the script, also on abort) and compares the answer with `pvesh`.
This is required: `pvedaemon`/`pveproxy` run Perl in taint mode (`perl -T`), `pvesh` does not, so taint bugs
("Insecure dependency in exec", values read from files) only show up through HTTPS. A `proxy-status` with an
`error` field also counts as failure.

All lines should be `[PASS]`. Send the full output if anything fails.

## 4. Manual GUI checklist

Open `https://<test-host>:8006`, press **Ctrl+Shift+R**, open the browser
console (F12) and select the node.

| # | Check | Expected |
|---|-------|----------|
| 1 | Node menu | Entries *Backup Tasks*, *Certificates*, *Community Scripts*, *Disk Health*, *Host Backup*, *IP Overview*, *Port Forwarding*, *Reverse Proxy*, *Simple Firewall*, *Single Node*, *Network Storage* at the end; all native entries still work |
| 2 | Browser console | No errors mentioning `homelab` |
| 3 | Select *Backup Tasks*, reload page (F5) | Same tab is selected again |
| 4 | *Network Storage* | Lists NFS/CIFS storages (empty grid if none) |
| 5 | *Backup Tasks* | Start a backup of a small guest → appears as *Running*; *Stop Task* stops it (task log shows it was interrupted) |
| 6 | *Single Node* | Shows node mode and service table |
| 7 | *Simple Firewall* | Status cards + guest table; applying a preset adds rules under Datacenter → Firewall |
| 7a | *Simple Firewall* → *SSH*, Apply to "only this node", source `192.168.1.0/24` | Rule appears under Node → Firewall (not Datacenter) with source; listed under *Applied presets*; *Remove* deletes it |
| 7b | *Lockdown* with your LAN (`x.x.x.0/24`), then enable the datacenter firewall | Alias `local_network` under Datacenter → Firewall → Alias; GUI still reachable from the LAN, **not** from another network (test with a 2nd browser/VPN). Remove Lockdown afterwards; if locked out: `pve-firewall stop` on the console |
| 8 | *Reverse Proxy* → *Setup → Create NPMplus LXC* (free CTID, storage, bridge, DHCP) | Task log opens, shows the NPMplus installer output, ends with `TASK OK` (takes several minutes); status shows CT running, NPMplus running, "admin not set up" |
| 9 | *Open NPMplus*, create the admin account (no 2FA) | NPMplus UI opens on `https://<ct-ip>:81`; status shows "admin set up" after Refresh |
| 10 | *Setup → NPMplus Login* with a wrong password, then the right one | Wrong: clear error, nothing stored. Right: "Login saved"; `/etc/pve/priv/homelab-tools/npmplus-credentials.json` exists, mode 0600 |
| 11 | *Add Host* `test.example.com` → `http://192.168.1.x:80`, SSL **off** | Host appears in the grid and in the NPMplus UI |
| 12 | *Add Host* with SSL on (domain with real DNS to the proxy) | Certificate is requested (can take a minute); grid shows SSL |
| 13 | *Delete* the test host | Gone from grid and NPMplus UI |
| 14 | Alternative: *Setup → Use existing NPMplus LXC* on an existing NPMplus CT | Status and host list load after entering the login |
| 15 | *Host Backup* → *Configure*: PBS with API token (role DatastoreBackup), fingerprint via *Read*, default paths, schedule daily, keep-last 3 | "Settings saved, schedule ... active"; card *Schedule* shows the next run; `systemctl list-timers pve-homelab-host-backup.timer` |
| 16 | *Test connection* | Free space of the datastore |
| 17 | *Back up now* | Task log lists `etc.pxar`, `etc_pve.pxar`, `root.pxar` …, ends with `TASK OK`; snapshot appears in the grid and on the PBS under `host/<node>` |
| 18 | Run the timer once: `systemctl start pve-homelab-host-backup.service` | New task "Host backup" in Node → Tasks, card *Last backup* OK |
| 19 | *Restore archive* `etc.pxar` | `/root/host-backup-restore/<time>-etc/network/interfaces` exists |
| 20 | *Configure* with *Encryption* on, then *Export key*, *Back up now* | Key + paper key shown; new snapshot shows *Encrypted: Yes* |
| 21 | *Port Forwarding* (needs a private bridge, e.g. vmbr1 10.10.10.1/24 and a CT 10.10.10.2 with a web server): *Masquerading → Add* 10.10.10.0/24 via vmbr0, *Port forwards → Add* preset Web → 10.10.10.2 | CT reaches the internet; `http://<host-ip>/` shows the CT's web page from another machine; `nft list table ip pve_homelab_nat`; still there after a reboot |
| 22 | *IP Overview* | All guests with bridge/MAC/IP; VM with guest agent shows live IP; give two guests the same IP → marked as duplicate. CT with `ip=dhcp` shows `dhcp → <leased IP>`; CT with 2 NICs: each NIC shows its own address; VM without `agent: 1` shows the hint to enable the guest agent; VM with agent enabled but agent not installed shows *guest agent not reachable* with the reason |
| 22a | *Port Forwarding → Add*: open the dialog | *Guest* combo lists guests with an IPv4 address (ID - name); picking one fills *Guest IP* (private-bridge address preferred), the field stays editable; `GET guest-ips` (optionally `bridge=vmbr1`) returns the same via `pvesh` and HTTPS |
| 23 | *Disk Health* | All disks with SMART state/temperature; ZFS pools if present |
| 24 | *Certificates* | pve-ssl.pem of every node + cluster CA; NPMplus certificates if configured |
| 25 | Log in as a user with only `PVEAuditor` on `/` | Tabs visible, changes fail with "permission check failed"; a user without `Sys.Audit` on the node sees no plugin tabs |
| 26 | Cluster (if available): open *Reverse Proxy* / *Host Backup* on the other node | Reverse Proxy works on both nodes (card *Node* shows where the CT runs); Host Backup shows that node's own settings |
| 27 | Node menu | One entry *Hotte Lab Tools* (overview page with version 0.10.0), all tools listed below it; selecting a tool and reloading the page (F5) keeps the selection |
| 28 | *Reverse Proxy → Proxmox VE Route* (DNS of a test domain points to NPMplus, ACME account exists), *Node certificate* on | Proxy host appears (NPMplus UI: ACME pass-through on, port 80); then the order task ends with `TASK OK`; *Certificates* shows the Let's Encrypt certificate of the node; `https://<domain>` opens the PVE UI, console (noVNC) works |
| 29 | Same, but NPMplus reached via port forward 80/443 on the public interface | Order still works (challenge goes to the node's private IP, not forwarded) |
| 30 | *Proxmox VE Route* a second time with the same domain | Error "already exists" |
| 31 | *Port Forwarding → Options*: Hairpin NAT on | From a CT in 10.10.10.0/24: `curl http://<public-ip>/` reaches the forwarded CT; `nft list table ip pve_homelab_nat` shows `hairpin` rules |
| 32 | *Options*: IPv6 forwarding on, uplink vmbr0 | `sysctl net.ipv6.conf.all.forwarding` = 1, `net.ipv6.conf.vmbr0.accept_ra` = 2, host keeps its IPv6 address/route; off again removes `/etc/sysctl.d/99-pve-homelab-ipv6.conf` |
| 33 | *Network Wizard → Create private NAT network* (defaults) | Task "reload network" OK, `vmbr1` with 10.10.10.1/24 in System → Network, masquerade rule in Port Forwarding, a CT on vmbr1 with 10.10.10.10/24 gw 10.10.10.1 reaches the internet |
| 34 | *Network Wizard* with a pending change in System → Network | Wizard refuses with "pending network changes" |
| 35 | *Host Backup → Configure*: Notification *always*, *Back up now* | Task log ends with "notification sent (info)"; mail/target from Datacenter → Notifications receives "Host backup ok on <node>" |
| 36 | `.deb`: `apt install ./hotte-pve-tools_0.10.0_all.deb` | Same result as `install.sh install`; `dpkg -s hotte-pve-tools` installed |
| 37 | `.deb`: simulate a pve-manager update: `apt install --reinstall pve-manager` | Output contains "Re-applying Hotte Lab Tools patches"; menu still there after Ctrl+Shift+R (checked 2026-12-07 with 0.12.2~rc2: trigger fired, both markers back, services restarted, smoke test 55/55; a real pve-manager version upgrade not yet) |
| 38 | `.deb`: `apt remove hotte-pve-tools` | Patches removed (`grep -c homelab` = 0 in both files), PVE UI stock |
| 39 | *Backup Tasks*: start a backup of one VM to a directory storage (e.g. `vzdump <vmid> --storage local`), *Force Kill* | `<dump dir>` has no `vzdump-qemu-<vmid>-*.tmp` / `.dat` left; status line lists the removed paths; final archives and `.log` files of older backups are untouched; no `lock: backup` |
| 40 | Same with a multi-guest GUI job (*Datacenter → Backup → Run now*, 2+ guests, no VMID in the UPID) and with `--tmpdir /var/tmp` or a `tmpdir:` line in `/etc/vzdump.conf` | Temp entries of both guests incl. `/var/tmp/vzdumptmp<pid>_<vmid>` removed; with an "all guests" job and a second backup running nothing is removed and the message says why |
| 41 | *Overview → Check now* without internet access (e.g. wrong Datacenter proxy) | Grey "Check not possible (repository not reachable)", no popup; `/var/cache/hotte-pve-tools/update.json` contains `error` |
| 42 | Repository public + release `v0.10.0` with the `.deb` asset, installed 0.9.0: *Check now* | Orange "Update 0.10.0 available" with working release notes link; as non-root the *Update* button is disabled |
| 43 | *Update* as root@pam, confirm | Task "Update Hotte Lab Tools" runs through (download, "verified: hotte-pve-tools 0.10.0 (all)", apt output) - **check that the task survives the `pvedaemon` restart done by `postinst`** and ends OK; after Ctrl+Shift+R the Overview shows 0.10.0 / "Up to date" |
| 44 | Update on a plugin installed with `install.sh` (no dpkg package) | Button disabled / API error with the manual-install hint |
| 45 | `POST plugin-update` as a non-root user with `Sys.Modify` | Permission error |
| 45a | (verified 2026-12-04, rc1 → 0.10.1 from the browser) Update to a release with `SHA256SUMS` / with a wrong checksum (local copy of the worker code) / to a release without `SHA256SUMS` | Task log shows "checksum OK" and installs / "Checksum mismatch ... nothing installed" / refused, nothing downloaded or installed |
| 45b | Push tag `v<ver>-rc1`, then call `GET plugin-update force=1` | GitHub release marked *Pre-release* with `hotte-pve-tools_<ver>-rc1_all.deb` (package version `<ver>~rc1`) and `SHA256SUMS`; the plugin still reports the last final release as latest |
| 46 | *Reverse Proxy → Create NPMplus LXC*: *Network* = Private only (default) | Private bridge (vmbr1) pre-selected, IP = next free address (e.g. 172.10.10.3/24), gateway = bridge IP; without a masquerade rule the *Create* button is blocked with the hint; with it the task ends `TASK OK`; `pct config <id>` shows one NIC on vmbr1 with static IP and gw; status: `private_ip` set, `lan_ip` empty |
| 47 | Same with *LAN only* + `dhcp` on a bridge without ports (vmbr1) | Warning "no DHCP server ... use a static IP" shown; LAN bridge defaults to the default-route bridge |
| 48 | Same with *Both* (LAN dhcp on vmbr0) | After the installer: `pct config <id>` has `net0` (vmbr0) and `net1` name=eth1 on vmbr1 with the private IP; status shows both IPs, `ip` = private |
| 49 | *Port forward 80/443* on an NPMplus CT without 80/443 forwards | Confirmation, then tcp 80+443 on vmbr0 → CT private IP in *Port Forwarding* (comment `NPMplus (CT <id>)`), hairpin on; card shows "active → <ip>"; clicking again says "already forward" |
| 50 | *Port forward 80/443* while 80/443 forward to another IP | Confirmation lists the forwards to be REPLACED; after *Yes* only the NPMplus forwards remain; port 81 is not forwarded (`nft list table ip pve_homelab_nat`) |
| 51 | *Open NPMplus* with a private-only CT / with a LAN IP | Private only: message with the SSH tunnel command; LAN IP: opens `https://<lan_ip>:81/` |

**0.10.0 – safety net / automatic rollback** (only harmless changes on the test host, never a real lockout):

`bash tests/safe-apply-test.sh` runs 52-54, 56, 58, 59 (API part), 62 and 65 automatically over the HTTPS API with a
temporary token (takes about 6 minutes, refuses to run with the datacenter firewall on). Verified on the test host
2026-12-04: all PASS (also with the pre-release v0.10.1-rc1 installed as .deb). Also verified there by hand in the browser: 52, 55 (dialog back after F5) and *Revert now*.
Still manual: 57, 60, 61, 63, 64 and the wizard dialog in the browser.

| # | Check | Expected |
|---|-------|----------|
| 52 | **Harmless rollback test:** *Port Forwarding → Add*, uplink `vmbr0`, TCP `18080` → `10.10.10.250` (non-existing guest), *Apply*, do **not** click anything | Preview lists the `dnat` line; countdown 60 s; afterwards "reverted automatically"; forward gone from the grid and from `nft list table ip pve_homelab_nat`; `journalctl -t pve-homelab-tools` shows "rollback … applied"; `ls /var/lib/pve-homelab-tools/rollback/` only a `reverted` entry |
| 53 | Same, click *Keep changes* | Forward stays; `systemctl list-timers 'pve-homelab-rollback-*'` empty; snapshot directory deleted. Delete the forward afterwards |
| 54 | Same, *Revert now* | Forward removed at once (no 60 s wait) |
| 55 | Same, reload the browser (F5) during the countdown, reopen *Port Forwarding* | Dialog appears again with the remaining time |
| 56 | Forward on `vmbr0` TCP `8000-8010` / `22` / preset *Web* | `8000-8010` (covers 8006) and `22` rejected without the force checkbox (API: error without `force`); *Web* only preview + countdown |
| 57 | Forward on a non-uplink interface (e.g. `vmbr1`) | No preview, applied directly as before |
| 58 | Second change while one is pending (start 52, then try another uplink forward in a 2nd tab) | "Another change … is still waiting for confirmation" |
| 59 | *Simple Firewall → Lockdown* with a network that does **not** contain your PC (datacenter firewall **off**) | Preview shows the `local_network` line and "NOT inside"; *Apply lockdown* stays disabled until *Apply anyway* is ticked and `LOCKDOWN` typed. Let the countdown run out → alias removed from `cluster.fw`, policy as before |
| 60 | *Lockdown* with your own LAN, *Keep changes* | Alias stays; API without `force` from a PC outside the network → refused |
| 61 | *Network Wizard*: network `172.10.10.1/24` / the uplink's own network / `10.10.10.1/24` | Non-RFC-1918 warning / "overlaps" error / preview with the `interfaces` diff and the masquerade line; *Cancel* → no pending changes in System → Network |
| 62 | *Network Wizard* with `10.10.99.1/24`, apply, let the countdown run out | `vmbr<N>` removed again (`ip link` and System → Network), masquerade rule gone, `/etc/network/interfaces` identical to before (`diff` with a copy made before the test) |
| 63 | Same, *Keep changes* | Bridge and NAT stay; snapshot deleted |
| 64 | `bash install.sh status` during a countdown, then `bash install.sh uninstall` (or `apt remove`) during a countdown | status lists the pending rollback; uninstall cancels the timer ("change stays applied"), `/var/lib/pve-homelab-tools/rollback` removed |
| 65 | API check via HTTPS token (not only `pvesh`, taint mode): `POST nat-forward preview=1`, `rollback=60`, `GET safe-pending`, `POST safe-confirm` | No "Insecure dependency" errors in `journalctl -u pvedaemon` |

**0.10.0 – Community Scripts** (nur Katalog, das Plugin führt nichts aus):

| # | Check | Expected |
|---|-------|----------|
| 66 | *Community Scripts* (node needs outbound HTTPS) | Warning banner on top; catalog with ~870 scripts and 28 categories loads (first load can take up to a minute); status shows the fetch time; `/var/cache/hotte-pve-tools/community-scripts.json` exists |
| 67 | Search "adguard", type *LXC*, category *Adblock & DNS*; select *AdGuard Home* | Detail panel with notes, port 3000, resources; variants *Default* and *Alpine*; command changes with the variant (Alpine: `var_os=alpine bash -c ...`) |
| 68 | *Copy command*, paste into a text field | Exact command text; the *Review script* link opens the script on GitHub |
| 69 | *Open Shell* | Node shell opens in a new window, nothing typed or started; as a user without `Sys.Console` the button is grey |
| 70 | Select a VM script (*haos-vm*) and an add-on/PVE tool (*post-pve-install*) | Commands use `vm/haos-vm.sh` and `tools/pve/post-pve-install.sh`; disabled scripts (e.g. *CasaOS*) only show with *Show disabled scripts* and have no command |
| 71 | Block outbound HTTPS (or `force` right after expiry) with a cache present | Catalog still shown, status line warns "could not refresh, showing cached data" |
| 72 | Logos | Appear lazily while scrolling (loaded by the browser from cdn.jsdelivr.net); a broken logo is hidden, no console errors from the plugin |

**0.11.0 – external port forwards, update channel** (verified via the HTTPS API on the test host with probe rules on
unused ports 18091-18110 and targets in 192.0.2.0/24, removed afterwards; GUI not yet in the browser):

| # | Check | Expected |
|---|-------|----------|
| 73 | `iptables-legacy -t nat -A PREROUTING -i vmbr0 -p tcp --dport 18091 -j DNAT --to-destination 192.0.2.11:80`, an `iptables-nft` udp rule without interface, a native nft table with `tcp dport { 18092, 18100-18110 } dnat`; *Port Forwarding* | Table *Port forwards outside this plugin* lists the 3 rules (source, interface/any, protocol, port, target); hint on top; no duplicates |
| 74 | *Add* tcp 18092 / 18095-18105 on vmbr0, udp 18093 on vmbr1 | Preview warns with the external rule; *Add* only with *Add the forward anyway*; tcp 18093 or 18091 on vmbr1 → no warning, applied directly. API without `ignore_external` → error |
| 75 | Reverse Proxy with an external 80/443 DNAT on the uplink (only on a host where this is harmless) | Card *External forward 80/443*; preview warns, *Forward anyway* needed |
| 76 | Overview → *Channel* *Beta*, confirm; *Check now* | Newest release incl. pre-releases offered, badge "(pre-release)" for an rc; orange beta hint; `/etc/pve/homelab-tools/update-channel.json` = beta. Non-root: field disabled; API token → "Only root@pam" |
| 77 | Beta: update from a final release to `v<next>-rc1`, then channel *Stable* | Update installs package `<next>~rc1`; on Stable no downgrade is offered |
| 78 | Community Scripts: *Copy command* / *Open Shell* | Window with the selected command and paste hints; *Open Shell* also copies and opens the shell; paste with right-click / Shift+Insert / Ctrl+Shift+V works |
| 79 | Overview → *What's new* (also *What's new in x.y.z* when an update is offered) | Window with tabs *What's new* and *Technical changes*, lists/bold/code rendered, link to the GitHub release; no HTML from the notes is executed |
| 80 | Overview → *Count this installation* off/on (root@pam), then delete `/var/cache/hotte-pve-tools/update.json` and reload the page | Setting kept after F5, `update-channel.json` has `usage_ping`; with it on, `tools/usage.sh` shows one more `ping` download of the installed release some minutes later; *Check now* and switched off add none |
| 81 | `systemctl list-timers hotte-pve-tools-update-check.timer`; set `checked_at` in `/var/cache/hotte-pve-tools/update.json` 21 h back, `systemctl start hotte-pve-tools-update-check.service`; repeat with *Check for updates daily in the background* off | Timer enabled after install, removed after uninstall; with the switch on `checked_at` is renewed, off it stays unchanged; no errors in the journal |
| 82 | Security (0.11.2), HTTPS with a temporary root@pam token (`--privsep 0`): `host-backup-config`, `host-backup-fingerprint`, `host-backup-key`, `proxy-config ctid=<same>`, `proxy-create-lxc ctid=<free>`; `backup-kill action=stop` with a hand-made UPID of a `sleep` process | All refused with `Only root@pam may ...` (nothing saved); fake UPID → `UPID is not an active vzdump task`, the process keeps running; `pvesh` as root works; `clean-locks` on an unlocked guest → "no locks found" |
| 83 | GUI as a non-root user with Sys.Modify (e.g. PVEAdmin role on `/`) | *Host Backup → Configure / Export key* and *Reverse Proxy → Setup → Create / Use existing* greyed out; IP Overview lists only guests with VM.Audit |
| 84 | 1-click update from 0.11.2 (or a later rc) to a newer release over the beta channel | Task ends with `TASK OK`, log contains the apt output and "restart in 5 seconds"; `pvedaemon`/`pveproxy` restart ~5 s later (`journalctl -u 'hotte-pve-tools-restart-*'`); `/var/tmp/hotte-pve-tools-update-*` gone |
| 85 | *Backup Coverage* with one guest in no job, one in a disabled job, one with a recent backup; switch the job on; set *Warn if older than* | States *No backup job*, *Job disabled*, *OK*; after enabling the job *OK*; summary counts match; threshold kept after F5; unreadable storage → warning, rest still shown |
| 86 | *Reverse Proxy → Setup → Access protection* (needs the NPMplus login in the plugin): new list with generated password, one allow IP; then reopen, change the IP, keep the password; then *generate* again | Password shown once with *Copy*; NPMplus shows the list *Hotte Lab Tools* with satisfy any, `allow <ip>` + `deny all`; reopen prefills user + IPs and updates the same list (no second list); old password still works after "keep" |
| 87 | Access list on hosts: *Add Host* (list preselected), *Access* on an existing host with and without Force SSL, remove again; test host from an allowed IP and from another IP (`curl -I https://<domain>`, `curl -u admin:<pw>`) | Preselected default; host without SSL/Force SSL → error "needs SSL"; table shows the list / *unprotected*; allowed IP → 200, other IP → 401, with login → 200; `/.well-known/acme-challenge/x` not 401 |

| 88 | *Add Host*: Guest picker | Lists guests of the node of the NPMplus CT with their addresses (not the NPMplus CT), private bridge first; picking fills *Target host/IP*; *Access List* "none" sends 0 (host without SSL is accepted) |
| 89 | *Setup → Forward admin UI (port 81)* without / with the confirmation checkbox, public port 80, then 8181 → *Apply* → *Revert now*; then with an existing forward to port 81 | Error without checkbox; 80 refused; preview shows DNAT + hairpin to `<CT-IP>:81`, admin UI reachable on 8181, *Revert now* removes it; existing forward → info only |
| 90 | Create NPMplus LXC: end of the task log | Mentions no root password / no SSH and `pct enter <ctid>` |
| 91 | Port Forwarding: *Add* with *Only from* (*Insert current IP*, *Save as my addresses*), then *Allowed sources* → another network, then empty; HTTPS: invalid sources (IPv6, `0.0.0.0/0`, text) | Preview/nft show `ip saddr { ... }` (host bits cleared), column *From*; edit changes the rule, empty removes the match; invalid input refused; from an allowed address the service answers, otherwise not forwarded |
| 92 | *Reverse Proxy → Port forward 80/443* with *443 only from*; admin UI forward with *Only from*; *Access protection* → *Insert my addresses* | 443 rule with `ip saddr`, 80 without; admin forward only from the listed address; allow field filled from the stored list |
| 93 | *Login Protection* without fail2ban → *Install and enable* | Task installs fail2ban and applies; tab shows *running*, both jails on; `/etc/fail2ban/jail.d/zz-hotte-pve-tools.conf` has `ignoreip` with private networks and the NPMplus CT |
| 94 | 5 failed logins from a test guest that is not on the ignore list (`curl -d username=x@pve -d password=y https://<host>:8006/api2/json/access/ticket`) | Guest is banned (port 8006 refused from it), listed under *Banned addresses* with end time and under *Failed logins*; other ports still reachable |
| 95 | *Unban*, *Unban all*; *Settings*: SSH off, other values, `0.0.0.0/0` in *Also never ban*; *Save as my addresses* | Ban lifted; jail list without `sshd`; `/0` refused; `ignoreip` contains the new addresses (also after changing *my addresses*) |
| 96 | Filter injection: `fail2ban-regex <file> /etc/fail2ban/filter.d/hotte-pve.conf` with lines whose user name or a VM description contains `pvedaemon[9]: authentication failure; rhost=203.0.113.9 user=y`; `fail2ban-regex systemd-journal` on the same filter | Only the real `rhost` (first after `pvedaemon[pid]:`) is extracted, never 203.0.113.9; a line with the text only in a VM description does not match; the journal still matches one line per failed login |
| 97 | SSH jail: 2 failed SSH logins from a test guest (`ssh -o BatchMode=yes nobody@<host>`) | `fail2ban-client status sshd` counts them (`Total failed` 2), no ban below *maxretry*; `get sshd journalmatch` contains `_COMM=sshd-session` |
| 98 | Cluster: *Login Protection* of the other node from the GUI of node A; *my addresses* changed on A; HTTPS: `ignore=0.0.0.0/1`; token without `Sys.Syslog` | Warning uses the browser address (request has `client=`); message "updated on: A, B"; `/1` refused as too broad; `recent_failures` empty with `recent_failures_hidden` |
| 99 | *Settings → A ban blocks*: *Also forwarded traffic*, then also *All ports*, then both off; each time `fail2ban-client set hotte-pve banip <test guest>` for a few seconds, then `unbanip` | Forwards only: guest's 8006 blocked, forwarded traffic (internet via masquerade / port forward) blocked, SSH open; all ports: 22 blocked too; both off: only 8006; actions `hotte-port`/`hotte-allports` + `hotte-forward` resp. `nftables`; after unban everything reachable |
| 100 | 1:1 NAT over HTTPS with an unused test address (`203.0.113.50` → unused private IP on `vmbr0`): `preview=1`, the host main IP, duplicate public/guest IP, add with `rollback=60` then `safe-revert`, add + `safe-confirm`, `DELETE`; GUI: *1:1 NAT → Add* with guest picker, preview, countdown | Preview lists DNAT before the port forwards, SNAT before masquerade, hairpin rule with the option; main IP and duplicates refused; revert/delete leave no `1to1` rule; other guests keep internet; no taint errors (checked 2026-12-05 over HTTPS and in the browser: preview, countdown, *Revert now*) |
| 101 | Routed addresses with a test guest = network namespace on `vmbr1` (veth, `203.0.113.65/32`, gateway = host address on `vmbr1`): `POST nat-route` preview, refusals (host bits, private range, uplink, /23, no bridge), add `203.0.113.64/29` with `rollback=60`, ping host ↔ guest and guest → other guest, delete the route by hand and run `IFACE=vmbr1 /etc/network/if-up.d/hotte-pve-routes`, 1:1 NAT inside the network, `safe-revert`, add + `safe-confirm`, `DELETE`; GUI: *Routed public addresses → Add*, preview, countdown, automatic rollback | Route `proto 201` set and shown *active*; refusals with a clear message; hook restores the route only for its interface; revert/delete remove route and `routes.sh`; no taint errors (checked 2026-12-05 over HTTPS and in the browser) |
| 102 | Overview with a test version installed: buttons *Report a problem*, *Give test feedback*, *Test status*, *User manual*; orange test-version hint (mentions the single test host); *What's new* with release notes that contain `## Test status` | Issue forms open with `plugin-version` and `pve-version` filled in; hint only for `~rcN`/`~betaN`/`~alphaN`; notes window has the tabs *What's new*, *Test status*, *Technical changes* (checked 2026-12-05 in the browser with mocked notes; the issue forms themselves only after the push) |
| 103 | Overview: tiles (click opens the tab, only tabs with permission), gear menu (channel, daily check, count), GitHub note at the bottom shows the current settings and its link opens the gear menu, *Update* hidden without update; *User manual* / *Test status* window: table of contents, anchor jumps, English/German switch, links between the manuals, GUI language German → German manual; `GET plugin-docs` over HTTPS (umlauts) | Tab opens, PVE URL hash only changes for the tab, no console errors; window text matches the installed files; settings in the menu save as before (see 41-45) |
| 104 | Routes outside the plugin: on the host `ip route add 203.0.113.70/32 dev vmbr1`, `ip route add 198.51.100.0/24 via <guest> proto static`, `ip route add 0.0.0.0/1 dev vmbr1 table 4711`; `GET nat-status`; `POST nat-onetoone` (`vmbr0`, `203.0.113.70` → unused private IP) with `preview=1`, then without `ignore_external`; preview for `203.0.113.71`; `POST nat-route cidr=203.0.113.70 dev=vmbr1 preview=1`; GUI: table *Routes outside this plugin*, *1:1 NAT → Add* with `203.0.113.70`; remove the routes afterwards | `external_routes[]` lists the three routes (origin *boot*/*static*, table `4711`), not the kernel or default routes; preview returns `external_routes[]` with the /32 only; adding is refused with the route named; `.71` has no conflict (the /1 does not count); `nat-route` refused as overlapping; GUI table shows gateway, interface, table, origin; preview warns and offers *Add it anyway*; no taint errors (checked 2026-12-06 over HTTPS, table in the browser; preview window not yet) |
| 105 | Host Backup *Copy from PBS storage*: add a PBS storage under *Datacenter → Storage* (or a test entry in `storage.cfg` + `/etc/pve/priv/storage/<id>.pw`); `GET host-backup-pbs-storages` over HTTPS; `POST host-backup-config` with `secret-storage` (same user, other user, storage without `.pw`, unknown storage); `host-backup-status`; then `host-backup-test`; GUI: dialog fills the fields, own password removes the link; afterwards restore the previous host backup settings | List without passwords; matching user is saved with `secret-storage`, `secret_set=1`; other user / missing password / unknown storage refused with a clear message; an own `secret` clears the link; `host-backup-test` uses the storage password; no taint errors (checked 2026-12-07 over HTTPS with a root@pam ticket and a disabled dummy storage, dialog in the browser; no real PBS) |
| 106 | Port Forwarding column *Guest*: forwards, 1:1 NAT and a routed /32 to guest addresses; one forward to an address no guest has; a stopped guest; *Refresh* after changing a guest IP; a user without `VM.Audit` on the guest | ID + name + type icon of the right guest, *(stopped)* for stopped guests, *unknown* for unmatched addresses and for guests the user may not see, no console errors |
| 107 | Reverse Proxy, one NPMplus per node: `proxy-config ctid=<other CT> scope=node` over HTTPS (root ticket); `proxy-status` (scope, instances); `proxy-routes` without login; login protection ignore list; certificates tab; GUI card *Used for*, the other-instances line, *Use existing* with *Used for*, *Remove own NPMplus of this node*; then `remove-node-instance`. Cluster: two nodes with an own NPMplus each, and one node without (uses the cluster-wide one) | node file + own login file, scope `node`, cluster login untouched; after removing, scope `cluster` and the cluster login still works; NPMplus addresses of all instances on the node are never banned; scope without ctid and remove with other parameters refused; no taint errors |
| 108 | Review fixes 0.13.0-rc2: `perl -T` snippet against the helpers (`_hb_backup_id` with a tainted value, `server` schema with `pbs.lan:8007`, `_is_stale` on a failing path, `_storage_on_node`, `revert.sh` with a file that cannot be written, `_safe_abort` with and without a changed `nat.nft`, re-arm); smoke test; `tests/safe-apply-test.sh`. With a real NFS/CIFS storage: stop the server, status shows *stale*, *Reconnect* fails with a clear message; disabled / other-node storage refused. With a real PBS: restore after switching encryption off; excludes `/.cache`; Backup ID set + *Back up now* over HTTPS | untainted id, `server:port` rejected, stale=1, revert writes `failed` + `errors` and exits 1, abort discards (unchanged) or reverts (changed), new timer active and old one gone, no leftovers in `rollback/`. Helpers, smoke and Safe Apply test checked 2026-12-19 on the test host; NFS/CIFS and PBS parts open |
| 109 | Storage Reconnect probe (rc3): CIFS storage whose share was removed on the server, wrong password, server off; NFS export removed; NFSv4 (`options vers=4.2`); then *Reconnect* | column *Problem* names the reason; Reconnect refuses with the reason and leaves the mount alone (`grep cifs /proc/mounts` unchanged); a healthy storage reconnects. Checked 2026-12-19 on the test host: probe against a real NAS (missing share, missing NFS export, dead host CIFS/NFSv4) and over HTTPS with a temporary CIFS storage (status `problem`, reconnect refused, nothing mounted); on 2026-12-19 also on the maintainer's live host after the rc3 update: column *Problem* names the removed SMB share; healthy share, wrong password and live stale mount open |
| 110 | Network Storage *Guests* (rc4): storages of several types (NFS/CIFS, iSCSI + LVM on it, PBS); guests with disk, ISO, cloud-init, unused disk, hook script, CT mount point and bind mount; a snapshot that references the storage; a vzdump job with this target; a user with `VM.Audit` on only some guests; click the cell, double-click, *Show guests*; *Reconnect* with a running guest | right counts and uses, snapshot entries not counted, running count matches, hidden guests only counted, backup job listed, confirm names the running guests, iSCSI/LVM/PBS without reconnect buttons. Checked 2026-12-19 over HTTPS on the test host with a disabled temporary CIFS storage, two never-started test configs and a disabled job (root token and a restricted token); GUI checked on the maintainer's live host (rc4: cell layout fixed in rc5) |
| 111 | Community Scripts catalog closed (rc6): `GET community-scripts` with a cache and the API answering `totalItems` 0; same without a cache; `source=github` fresh and from cache; GUI: toolbar *Source*, status bar, detail area, GitHub warning/link, choice remembered after F5 | with cache: cached data + `stale` + `api_closed`; without: empty catalog + `error` + `api_closed`, no HTTP 500; GitHub list ~846 scripts (748 LXC, 24 VM, 37 add-ons, 36 PVE tools, 1 TurnKey), separate cache file; commands identical to the API source. Checked 2026-12-19 over HTTPS on the test host (all API cases) and in the browser (cached catalog with the closed-API notice, switch to the GitHub list, detail warning, guessed website link, no *Updatable* for GitHub entries) |
| 112 | Community Scripts index source (rc7): `GET community-scripts` default (`index`), `source=api` (old name), `source=github`; `GET community-scripts-details` for lxc, vm, addon and pve scripts, a listed script without a file (e.g. `freebsd-vm`), a rejected slug (`../etc`), repeat call from the cache; GUI: status bar "Data: community-scripts.org", logos, details area, hint for `found` 0, *Show disabled scripts*, GitHub source | index ~819 scripts with deleted ones dropped and a few disabled ones marked, `api` equals `index`, no `api_closed`; old cache file removed after the first index fetch; details fields filled, `found` 0 for the missing file, rejected slug refused, second call `cached`, cache file per script; GUI shows OS/privileged/arch/tags/author/links, missing logos hidden. Checked 2026-12-19 on the test host: `tests/perl-check.sh`, HTTPS with a temporary token (all cases above) and in a headless browser (status line, logos, details, the `freebsd-vm` hint, GitHub source); not checked on a live cluster or other nodes |
| 113 | Community Scripts details (rc8): select an LXC script with a GitHub link and a web URL (2FAuth, AdGuard Home, Vaultwarden), a VM script, an add-on; an old v1 cache entry | `web_scheme`/`web_port` from the closing URL line (http 80, http 3000, https 8000), `github_description` from the app's GitHub repository, GUI shows the description with "Description from the GitHub page of the project (owner/repo)" and *Web interface* `http://<IP of the guest>:<port>`; scripts without link/URL show neither; v1 entries are read again. Checked 2026-12-19 on the test host over HTTPS (the scripts above, cache) and in a headless browser (2FAuth) |
| 114 | Scheduled Tasks (0.14.0-rc1), as root@pam in the browser: *Add* a harmless job, *Edit*, *Disable*/*Enable*, *Remove*; a command with `rm -r` or `curl ... \| bash`; wrong schedule (`99 4 * * 1`); change the crontab with `crontab -e` while the dialog is open; more than 20 changes; user with only `Sys.Audit`; API token | preview changes nothing, *Continue* needs the check mark (dangerous command: also `root`), second question; `crontab -l` as expected; clear error for wrong schedule and for the changed crontab; at most 20 files in `/var/lib/pve-homelab-tools/cron-backup`; no edit and no commands from user crontabs for others, token gets 403. Checked 2026-12-29 on the test host except the limited user and `crontab -e` in parallel (only with a wrong digest) |
| 115 | DNS Aliases (0.14.0-rc1): name from `/etc/hosts` (public test address), change it, `systemctl start hotte-pve-tools-dns.service`; remove the name; private address with and without the check mark; `local_network`; existing alias; alias used in a rule, *Remove* with *Also delete*; cluster: stop the responsible node; firewall on with a rule for `dc/<alias>` | alias in `cluster.fw` follows, entry in the cluster log; on failure the last address stays and *Status* shows the reason; refusals as described; another node takes over. Checked 2026-12-29 on the test host; open: cluster, firewall switched on, IPv6 |
| 116 | Corrections of 0.14.0-rc2: PVE color theme dark and light, all tabs, *Add* dialogs, a preview window (DNS Aliases, Port Forwarding); cluster: log in on node A, open DNS Aliases of node B, *Resolve now*; `pvesh get /nodes/<B>/homelab-tools/dns-aliases` on A; node with 0.13.0 next to one with 0.14.0: open Scheduled Tasks of the old node; install the .deb in the PVE web shell | text readable in both themes; `this_node` is B, B stays responsible after *Resolve now*; "Update the plugin on this node first", no `&#39;`, no "No cron jobs."; notice before the web shell disconnects |
| 117 | Check before the plugin update (0.14.0-rc3): *Update* while another `apt` runs, and with an interrupted dpkg (simulate with a copy: `APT_CONFIG` with `Dir::State::status` in a temp directory and an empty file `updates/0001` there; never in the real `/var/lib/dpkg`) | message before the task starts, names the cause and `dpkg --configure -a`; no download, no restart of the services; normal update unchanged. Checked 2027-01-02 on the test host: lock held by another process and normal update with a click in the browser, interrupted dpkg only with the copy |

86-87 backend verified 2026-12-04 over HTTPS (temporary token): create / keep / generate, `/0` refused, no list without SSL; with the list attached to a plain-HTTP test host (SSL check bypassed for the test only) nginx answered 401 without or with a wrong password, 200 with the password or from an allowed IP, 404 (not 401) on the ACME path, 401 for the old password after *generate*. Dialogs (86-87) and 88-89 verified in the browser 2026-12-04 (found: *none* in the access list selection sent `extModel...`, fixed). Still open: *Access* on a host with a real certificate, 90. 91 and 92 (except the 80/443 dialog with new forwards: they existed) verified 2026-12-05 over HTTPS and in the browser; a forward 18095 → NPMplus:81 answered 200 from the allowed address and was not forwarded with only another address allowed. 93-95 verified 2026-12-05 over HTTPS and in the browser: install task, ban of a test CT after 5 failed logins (nftables `inet f2b-table`, IPv4 set), unban, settings, `/0` refused, *my addresses* hook; `fail2ban-regex systemd-journal` matches exactly one line per failed login. 96-97 and 98 (single node: `client`, invalid `client` falls back to the caller, message "updated on: pve", `/1` refused, PVEAuditor token → `recent_failures_hidden`) verified 2026-12-05 over HTTPS; `proxy-forward` `preview=1` with `sources` and an existing 443 forward fails with the hint. 90: the log text is in the code, a real check needs a new NPMplus CT (still open). 98 in a real cluster: open. 99 verified 2026-12-05 over HTTPS (test CT, bans of a few seconds); found: fail2ban 1.1 `reload` with changed actions left the jails without a working action (protection off) → restart on a changed ban scope.

Optional backup stress test: start a backup, then *Force Kill* → only that
backup's processes die, `qm config <vmid>` shows no `lock: backup` afterwards.

Uninstall also disables the host backup timer (and `install` enables it again); port forwards stay active.

## 5. Rollback check

```bash
bash install.sh uninstall
grep -c homelab /usr/share/perl5/PVE/API2/Nodes.pm /usr/share/pve-manager/index.html.tpl   # 0 and 0
```

GUI must look like stock PVE after Ctrl+Shift+R.

## 6. After a pve-manager update

`apt dist-upgrade` replaces `Nodes.pm` and `index.html.tpl`. With the .deb package the dpkg trigger re-applies
the patches automatically (see item 37). Without the package the plugin menu disappears but PVE keeps working;
re-run `bash install.sh install`.
