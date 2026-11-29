# Testing on a PVE test host

Never test on a production host first. A throw-away PVE 9.3.x VM (nested
virtualization is fine) is ideal; take a snapshot of it before installing.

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
```

All lines should be `[PASS]`. Send the full output if anything fails.

## 4. Manual GUI checklist

Open `https://<test-host>:8006`, press **Ctrl+Shift+R**, open the browser
console (F12) and select the node.

| # | Check | Expected |
|---|-------|----------|
| 1 | Node menu | Entries *Backup Tasks*, *Certificates*, *Disk Health*, *Host Backup*, *IP Overview*, *Port Forwarding*, *Reverse Proxy*, *Simple Firewall*, *Single Node*, *Network Storage* at the end; all native entries still work |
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
| 22 | *IP Overview* | All guests with bridge/MAC/IP; VM with guest agent shows live IP; give two guests the same IP → marked as duplicate |
| 23 | *Disk Health* | All disks with SMART state/temperature; ZFS pools if present |
| 24 | *Certificates* | pve-ssl.pem of every node + cluster CA; NPMplus certificates if configured |
| 25 | Log in as a user with only `PVEAuditor` on `/` | Tabs visible, changes fail with "permission check failed"; a user without `Sys.Audit` on the node sees no plugin tabs |
| 26 | Cluster (if available): open *Reverse Proxy* / *Host Backup* on the other node | Reverse Proxy works on both nodes (card *Node* shows where the CT runs); Host Backup shows that node's own settings |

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

`apt dist-upgrade` replaces `Nodes.pm` and `index.html.tpl`; the plugin tabs
disappear but PVE keeps working. Re-run `bash install.sh install`.
