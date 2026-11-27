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
bash tests/smoke-test.sh --write    # also applies + reverts the 'ssh' firewall preset
```

All lines should be `[PASS]`. Send the full output if anything fails.

## 4. Manual GUI checklist

Open `https://<test-host>:8006`, press **Ctrl+Shift+R**, open the browser
console (F12) and select the node.

| # | Check | Expected |
|---|-------|----------|
| 1 | Node menu | Entries *Network Storage*, *Backup Tasks*, *Single Node*, *Simple Firewall*, *Reverse Proxy* at the end; all native entries still work |
| 2 | Browser console | No errors mentioning `homelab` |
| 3 | Select *Backup Tasks*, reload page (F5) | Same tab is selected again |
| 4 | *Network Storage* | Lists NFS/CIFS storages (empty grid if none) |
| 5 | *Backup Tasks* | Start a backup of a small guest → appears as *Running*; *Stop Task* stops it (task log shows it was interrupted) |
| 6 | *Single Node* | Shows node mode and service table |
| 7 | *Simple Firewall* | Status cards + guest table; applying a preset adds rules under Datacenter → Firewall |
| 8 | *Reverse Proxy* → *Setup → Create NPMplus LXC* (free CTID, storage, bridge, DHCP) | Task log opens, shows the NPMplus installer output, ends with `TASK OK` (takes several minutes); status shows CT running, NPMplus running, "admin not set up" |
| 9 | *Open NPMplus*, create the admin account (no 2FA) | NPMplus UI opens on `https://<ct-ip>:81`; status shows "admin set up" after Refresh |
| 10 | *Setup → NPMplus Login* with a wrong password, then the right one | Wrong: clear error, nothing stored. Right: "Login saved"; `/etc/pve/priv/homelab-tools/npmplus-credentials.json` exists, mode 0600 |
| 11 | *Add Host* `test.example.com` → `http://192.168.1.x:80`, SSL **off** | Host appears in the grid and in the NPMplus UI |
| 12 | *Add Host* with SSL on (domain with real DNS to the proxy) | Certificate is requested (can take a minute); grid shows SSL |
| 13 | *Delete* the test host | Gone from grid and NPMplus UI |
| 14 | Alternative: *Setup → Use existing NPMplus LXC* on an existing NPMplus CT | Status and host list load after entering the login |

Optional backup stress test: start a backup, then *Force Kill* → only that
backup's processes die, `qm config <vmid>` shows no `lock: backup` afterwards.

## 5. Rollback check

```bash
bash install.sh uninstall
grep -c homelab /usr/share/perl5/PVE/API2/Nodes.pm /usr/share/pve-manager/index.html.tpl   # 0 and 0
```

GUI must look like stock PVE after Ctrl+Shift+R.

## 6. After a pve-manager update

`apt dist-upgrade` replaces `Nodes.pm` and `index.html.tpl`; the plugin tabs
disappear but PVE keeps working. Re-run `bash install.sh install`.
