# Hotte Lab Tools for Proxmox VE

Repository/package name: `hotte-pve-tools`. An independent project, not affiliated with Proxmox Server Solutions GmbH.

**HomeLab convenience tools for Proxmox VE 9.x** — a GUI plugin collection for single-node and small-cluster setups.

> **Version 0.12.0** · PVE 9.x (code checked against pve-manager 9.3.1; partly tested on a PVE 9.3.1 test host, see [docs/TESTING.md](docs/TESTING.md)) · [What's new](WHATS-NEW.md) · [CHANGELOG](CHANGELOG.md)

> [!WARNING]
> **Alpha software.** This is an early version. Features, API and stored data may change without notice, and most
> functions have only been tested on a single test host. Do not use it on production systems without a tested backup
> and console access to the host. See the Disclaimer at the end of this page.

> [!NOTE]
> **Written with AI assistance.** Large parts of the code and documentation were written with an AI coding assistant
> (Claude by Anthropic) and reviewed and tested by the maintainer. AI-generated code can contain mistakes that are not
> obvious - please review changes before you rely on them, and report problems as GitHub issues.

![Hotte Lab Tools overview in the Proxmox VE node menu](docs/screenshots/overview.png)

---

## Modules

| Module | Version | Status | Description |
|--------|---------|--------|-------------|
| [Storage Reconnect](#-storage-reconnect) | 0.1.0 | ✅ Active | Reconnect SMB/NFS shares from GUI |
| [Backup Force Stop](#-backup-force-stop) | 0.2.0 | ✅ Active | Kill hanging backups + cleanup locks |
| [Single Node Mode](#-single-node-mode) | 0.3.0 | ✅ Active | Cluster/quorum status, disable HA services |
| [Simple Firewall](#-simple-firewall) | 0.4.0 | ✅ Active | Preset-based firewall rules + overview |
| [IP Overview](#-ip-overview-disk-health-certificates) | 0.8.0 | ✅ Active | All guest/host IPs, duplicate detection |
| [Disk Health](#-ip-overview-disk-health-certificates) | 0.8.0 | ✅ Active | SMART + ZFS pool summary |
| [Certificates](#-ip-overview-disk-health-certificates) | 0.8.0 | ✅ Active | Expiry of PVE and NPMplus certificates |
| [Reverse Proxy](#-reverse-proxy-manager) | 0.9.0 | ✅ Active | NPMplus LXC + proxy host GUI, PVE route with ACME pass-through for the node certificate |
| [Host Backup](#-host-backup-pbs) | 0.9.0 | ✅ Active | Host paths to Proxmox Backup Server, scheduled, PVE notifications |
| [Port Forwarding](#-port-forwarding--nat) | 0.9.0 | ✅ Active | DNAT/masquerade for guests (nftables), presets, hairpin NAT, IPv6 forwarding, 1:1 NAT and routing of additional public IPs; shows forwards set up outside the plugin (iptables/nftables) and warns about overlaps |
| [Network Wizard](#-port-forwarding--nat) | 0.9.0 | ✅ Active | Private NAT network for hosted servers (e.g. Hetzner) in one step |
| Plugin update | 0.10.0 | ✅ Active | Update check against GitHub Releases + 1-click update of the .deb on the Overview page; channel *Stable* or *Beta (pre-releases)* |
| [Community Scripts](#-community-scripts) | 0.10.0 | ✅ Active | Scripts index of community-scripts.org (credited; optional GitHub file list): copy the install command, open the node shell (nothing is run for you) |
| [Login Protection](#-ip-overview-disk-health-certificates) | 0.12.0 | 🆕 New | fail2ban for the PVE login (port 8006) and SSH: install, settings, banned addresses, failed logins |
| [Backup Coverage](#-ip-overview-disk-health-certificates) | 0.12.0 | 🆕 New | Guests without backup job, only in disabled jobs, never backed up or with old backups |
| [Scheduled Tasks](#-ip-overview-disk-health-certificates) | 0.14.0 | 🆕 New | All cron jobs and systemd timers with next run; edit the crontab of root with preview, warnings, two confirmations and backup |
| [DNS Aliases](#-ip-overview-disk-health-certificates) | 0.14.0 | 🆕 New | Firewall aliases that follow a DNS name (dyndns), checked every 5 minutes |

All tools are grouped under one node menu entry **Hotte Lab Tools**.
Tabs are only shown to users with the matching privilege (`Sys.Audit` on the node, `Datastore.Audit` for storage).
In a cluster install the plugin on **every** node: node-local endpoints are forwarded to the selected node.

**Updates:** the *Hotte Lab Tools* overview page shows the installed version and checks the GitHub Releases (at most once a day; grey "check not possible" when GitHub is not reachable). Only final releases are offered, unless the channel is set to *Beta (pre-releases)* (root@pam, for test hosts). *Update* (root only, .deb installation only) downloads and installs the release package on the selected node - repeat per cluster node, then reload the browser (Ctrl+Shift+R).

---

## Screenshots

| | |
|---|---|
| ![Reverse Proxy](docs/screenshots/reverse-proxy.png)<br>Reverse Proxy (NPMplus) | ![Port Forwarding](docs/screenshots/port-forwarding.png)<br>Port Forwarding |
| ![IP Overview](docs/screenshots/ip-overview.png)<br>IP Overview | ![Community Scripts](docs/screenshots/community-scripts.png)<br>Community Scripts |
| ![Simple Firewall](docs/screenshots/simple-firewall.png)<br>Simple Firewall | ![Network Wizard](docs/screenshots/network-wizard.png)<br>Network Wizard |
| ![Single Node](docs/screenshots/single-node.png)<br>Single Node | ![Disk Health](docs/screenshots/disk-health.png)<br>Disk Health |
| ![Host Backup](docs/screenshots/host-backup.png)<br>Host Backup | ![Certificates](docs/screenshots/certificates.png)<br>Certificates |
| ![Login Protection](docs/screenshots/login-protection.png)<br>Login Protection | ![Backup Coverage](docs/screenshots/backup-coverage.png)<br>Backup Coverage |
| ![Backup Tasks](docs/screenshots/backup-tasks.png)<br>Backup Tasks | ![Network Storage](docs/screenshots/storage-reconnect.png)<br>Network Storage |
| ![Scheduled Tasks](docs/screenshots/scheduled-tasks.png)<br>Scheduled Tasks | ![DNS Aliases](docs/screenshots/dns-aliases.png)<br>DNS Aliases |

More pictures and a description of every tab: [docs/MANUAL.md](docs/MANUAL.md) (German: [docs/HANDBUCH.md](docs/HANDBUCH.md)).
On a Hetzner dedicated server: step-by-step guide [docs/HETZNER.md](docs/HETZNER.md).

---

## Installation

**Recommended: Debian package** (re-applies the patches automatically after pve-manager updates):

```bash
# On the PVE host as root. Use the version of the latest release:
# https://github.com/Hotte512/hotte-pve-tools/releases/latest
cd /tmp
wget https://github.com/Hotte512/hotte-pve-tools/releases/download/v0.13.0/hotte-pve-tools_0.13.0_all.deb
apt install ./hotte-pve-tools_0.13.0_all.deb
# Reload the browser (Ctrl+Shift+R)
```

In the PVE web shell the connection ends when the services restart; the installation still finishes, just reload the page.

Download to `/tmp`, not `/root`: apt reads local packages as the user `_apt`, which cannot read `/root`. From
`/root` the installation still works, apt only shows the notice *Download is performed unsandboxed as root*.

Later updates: *Hotte Lab Tools → Update* in the GUI (root@pam), or install the new `.deb` the same way.
You can also build the package yourself with `./build-deb.sh` (file in `dist/`).

**Manual:**

```bash
cd hotte-pve-tools
bash install.sh install     # as root
```

### Uninstall

```bash
apt remove hotte-pve-tools      # package
bash install.sh uninstall       # manual install
```

Removes only the marked plugin blocks from the PVE files and the plugin files; data in `/etc/pve/homelab-tools/` is kept.
User manual: [docs/MANUAL.md](docs/MANUAL.md) (German: [docs/HANDBUCH.md](docs/HANDBUCH.md)). The plugin also shows the
manual of the installed version in a window (*Hotte Lab Tools → User manual*).

### Anonymous usage count

Once a day the automatic update check downloads a 1-byte file (`ping`) from the GitHub release of the installed
version, so the author can roughly see how many installations exist (GitHub counts asset downloads). No ID, host name
or configuration is sent. Switch it off on the overview page (*Count this installation*, root@pam, applies to the
whole cluster). It is an estimate: every cluster node counts, offline hosts don't.

A systemd timer (`hotte-pve-tools-update-check.timer`) runs the update check once a day, also when nobody opens the
overview page; switch it off there (*Check for updates daily in the background*).

**Connection to GitHub:** the update check, the update and the usage count connect to GitHub. Like with every
download, GitHub sees the host's IP address and the time (GitHub's privacy statement applies). The author gets no IP
addresses, only the download count per release - and these counts are public (GitHub API).

### After PVE updates

pve-manager updates replace the patched files. The package patches them again automatically (dpkg trigger);
after a manual install re-run `bash install.sh install`.

---

## 🔌 Storage Reconnect

Adds a **"Network Storage"** tab to the node view.

### Features

- **Live status** of all NFS/CIFS storages (Connected / Disconnected / Stale)
- **Stale detection** via `stat()` with 3-second timeout — detects hung NFS/CIFS mounts
- **Reconnect** — safely unmounts and remounts via `PVE::Storage::activate_storage()`
- **Force Reconnect** — lazy unmount (`umount -l`) for stale mounts, then remount
- **Safety checks** — warns when storage has active backup tasks running
- **Auto-refresh** every 30 seconds

### GUI Layout

```
┌─────────────────────────────────────────────────────────────┐
│  Node: pve1  │  Network Storage                             │
├──────────────┼──────────────────────────────────────────────┤
│ ...          │ [🔄 Reconnect] [⚡ Force] [↻ Refresh]        │
│ ▶ Network    │──────────────────────────────────────────────│
│   Storage    │ Storage  │ Type │ Server    │ Share  │ Status │
│              │──────────┼──────┼───────────┼────────┼────────│
│              │ backup   │ NFS  │ 10.0.0.5  │ /bkp   │ ✅ OK  │
│              │ media    │ CIFS │ 10.0.0.10 │ media  │ ⚠ Stale│
│              │ isos     │ NFS  │ 10.0.0.5  │ /iso   │ ❌ Down│
└──────────────┴──────────────────────────────────────────────┘
```

### API Endpoints

| Method | Path | Description |
|--------|------|-------------|
| `GET` | `/nodes/{node}/homelab-tools/storage-status` | Mount status of all NFS/CIFS storages |
| `POST` | `/nodes/{node}/homelab-tools/storage-reconnect` | Reconnect a storage (`storage`, `force`) |

---

## 🔌 Backup Force Stop

Adds a **"Backup Tasks"** tab to the node view.

### Features

- **Running tasks** — lists all active vzdump backup processes
- **Stuck detection** — marks tasks running >1 hour or with dead processes as "Stuck"
- **Orphan lock detection** — finds guests left with `lock: backup` while no backup runs
- **Stop Task** — graceful SIGTERM with 10-second wait
- **Force Kill** — SIGKILL the process tree (parent + children like tar, zstd), then:
  - Cancels the QEMU backup job and removes a stale `lock: backup` (`qm/pct unlock`)
  - Removes leftover vzdump temp files (`vzdump-*-<vmid>-*.tmp` directories, partial `.dat` archives) from the target storage's dump directory, `--tmpdir` and `/var/tmp` - also for multi-guest jobs; never final archives or logs
- **Clean Locks** — remove a stale `lock: backup` without killing any process
- **Color-coded runtime**: normal (<10m), orange (>10m), red (>1h)
- **Auto-refresh** every 10 seconds
- **Confirmation dialog** for destructive actions

### GUI Layout

```
┌─────────────────────────────────────────────────────────────┐
│  Node: pve1  │  Backup Tasks                                │
├──────────────┼──────────────────────────────────────────────┤
│ ...          │ [⏹ Stop] [💀 Force Kill] [🧹 Clean] [↻]     │
│ ▶ Backup     │──────────────────────────────────────────────│
│   Tasks      │ VMID │ Name    │ Type │ PID  │ Runtime│Status│
│              │──────┼─────────┼──────┼──────┼────────┼──────│
│              │ 100  │ websvr  │ VM   │ 4521 │ 2h 15m │ 🔴   │
│              │ 101  │ db-main │ CT   │ 4530 │ 5m 30s │ 🔵   │
│              │ 102  │ mail    │ VM   │  -   │   -    │ 🟠   │
└──────────────┴──────────────────────────────────────────────┘

🔴 Stuck (running >1h or dead process)
🔵 Running (normal)
🟠 Orphan Lock (`lock: backup` without running backup)
```

### API Endpoints

| Method | Path | Description |
|--------|------|-------------|
| `GET` | `/nodes/{node}/homelab-tools/backup-status` | List active/stuck tasks + orphan locks |
| `POST` | `/nodes/{node}/homelab-tools/backup-kill` | Stop/kill/clean actions (`action`, `upid`/`vmid`, `force`) |

### Backup Kill Actions

| Action | Signal | Lock Cleanup | Config Unlock | Tmp Cleanup |
|--------|--------|:------------:|:-------------:|:-----------:|
| `stop` | SIGTERM | ❌ | ❌ | ❌ |
| `kill` | SIGKILL | ✅ | ✅ | ✅ |
| `clean-locks` | — | ✅ | ✅ | ❌ |

---

## 🔄 Reverse Proxy Manager

Manages **NPMplus · Hotte** ([github.com/Hotte512/NPMplus](https://github.com/Hotte512/NPMplus)) running in its own LXC.
The plugin can create the container with the project's installer and then manages proxy hosts from the PVE GUI.

### Architecture

```
Internet → Port 80/443 → NPMplus LXC → Internal VMs/CTs
                         ┌────────────────────────────┐
  PVE GUI Tab ──API──→   │  HomelabTools.pm           │
                         │  • pct exec <ct> curl      │
                         │    https://127.0.0.1:81/api│
                         └────────────────────────────┘
```

### Features

- **LXC setup as PVE task** — runs `install/proxmox.sh` of the NPMplus project (pinned commit, Alpine or Debian),
  output in the task log
- **Use an existing NPMplus LXC** — just pick the container
- **Proxy hosts** — list, add, delete; Let's Encrypt certificate (HTTP challenge), force HTTPS, access lists;
  target picked from the guests of the node or typed in
- **Access protection** — one click sets up an NPMplus access list "IP or password": a random password (shown once)
  plus optional fixed IPs that need no login; preselected for new proxy hosts, unprotected hosts are marked
- **Login stays on the host** — stored root-only in `/etc/pve/priv/homelab-tools/`, never sent to the browser;
  API calls run inside the container, the admin port need not be reachable from the host
- **Open NPMplus** — button opens the full NPMplus UI for everything else (certificates, streams, settings);
  optional *Forward admin UI (port 81)* with preview, 60 s rollback and a clear warning (needs password + 2FA)
- **Proxmox VE Route** — proxy host for the web UI of the node (8006) with NPMplus · Hotte *ACME pass-through*:
  NPMplus answers its own http-01 challenges, the rest goes to port 80 of the node, so the node can order its own
  Let's Encrypt certificate (PVE ACME standalone) while NPMplus owns ports 80/443. The GUI also sets the domain in
  the node's ACME config and orders the certificate.

### First setup

1. *Setup → Create NPMplus LXC* (or *Use existing NPMplus LXC*).
2. Open NPMplus (`https://<ct-ip>:81`) and create the admin account.
3. *Setup → NPMplus Login*: enter that login (an account **without 2FA**).

### API Endpoints

| Method | Path | Description |
|--------|------|-------------|
| `GET` | `/nodes/{node}/homelab-tools/proxy-status` | LXC + NPMplus status |
| `POST` | `/nodes/{node}/homelab-tools/proxy-config` | Set CT and/or login |
| `GET` | `/nodes/{node}/homelab-tools/proxy-routes` | List proxy hosts |
| `GET` | `/nodes/{node}/homelab-tools/proxy-access-lists` | List access lists |
| `POST` | `/nodes/{node}/homelab-tools/proxy-access-protection` | Create/update the default access protection list |
| `POST` | `/nodes/{node}/homelab-tools/proxy-route-access` | Set/remove the access list of a proxy host |
| `POST` | `/nodes/{node}/homelab-tools/proxy-route` | Add a proxy host |
| `DELETE` | `/nodes/{node}/homelab-tools/proxy-route` | Delete a proxy host |
| `POST` | `/nodes/{node}/homelab-tools/proxy-create-lxc` | Create NPMplus LXC (task) |
| `POST` | `/nodes/{node}/homelab-tools/proxy-pve-route` | Proxy host for the PVE UI with ACME pass-through |

---

## 🔥 Simple Firewall

Adds a **"Simple Firewall"** tab to the node view — a simplified interface for PVE's built-in firewall.

### Features

- **Status Dashboard** — Datacenter/host firewall state, input policy, management network, backend (iptables/nftables)
- **Presets for all nodes or one node** — rules go to `cluster.fw` (all nodes) or `host.fw` of the selected node
- **Source restriction** — optional "only from" (IP, CIDR or `+ipset`) per preset
- **Lockdown** — management access (8006, 22, 3128, VNC, migration) only from one network
- **Remove presets** — list of applied presets with a *Remove* link
- **Guest Overview** — table of all VMs/CTs showing firewall on/off, rule count, inbound policy
- **Duplicate Detection** — identical rule lines are not added twice

### Presets

| Preset | Ports | Notes |
|--------|-------|-------|
| **Web Server / Reverse Proxy** | 80, 443 | |
| **SSH** | 22 | |
| **Mail Server** | 25, 587, 993, 995 | |
| **DNS** | 53 TCP+UDP | |
| **Database** | 3306, 5432 | |
| **Monitoring** | 3000, 9090, 9100 | |
| **PVE Access** | 8006, 22, 3128, 5900-5999 | |
| **Cluster network** | Corosync 5405-5412/udp, 22, 8006, 3128, 60000-60050 | source required |
| **Backup Server** | 8007 | |
| **Ping** | ICMP echo (macro `Ping`) | |
| **WireGuard** | 51820/udp | |
| **Lockdown** | — | cluster only, source required |

Rules are tagged `# <label> (homelab-preset:<id>)`. PVE keeps rule comments when it rewrites the file, so the tag is
used to detect and remove preset rules.

### How Lockdown works

PVE always allows the management ports from the `management` ipset, and it always adds the alias `local_network`
(auto-detected otherwise) to that ipset. Lockdown sets `local_network` in `cluster.fw` to the given network (tagged
comment) and sets `policy_in: DROP` if it was `ACCEPT` (the previous value is restored on removal). An existing
`local_network` alias that was not created by the plugin is never overwritten. Presets that open 22/8006 to everyone
(*SSH*, *PVE Access* without source) undo the effect — remove them or give them a source.

**Safety net (0.10.0):** the GUI shows the resulting `cluster.fw` lines and your IP address as seen by the host,
refuses a network that does not contain it (unless forced), requires typing `LOCKDOWN` and applies it with a
60-second automatic rollback (see *Port Forwarding / NAT → Safety net*).

### API Endpoints

| Method | Path | Description |
|--------|------|-------------|
| `GET` | `/nodes/{node}/homelab-tools/firewall-overview` | Status, presets, applied presets, guest firewall states |
| `POST` | `/nodes/{node}/homelab-tools/firewall-preset` | Apply preset (`preset`, `scope` cluster\|host, `source`) |
| `DELETE` | `/nodes/{node}/homelab-tools/firewall-preset` | Remove preset (`preset`, `scope`) |

---

## 💾 Host Backup (PBS)

Backs up host files with `proxmox-backup-client` (preinstalled on PVE) as backup type `host` to a Proxmox Backup Server.

- **Paths**: suggestions (`/etc` incl. `/etc/network/interfaces`, `/etc/pve`, `/root`, `/var/spool/cron`,
  `/usr/local`, …) plus any additional absolute paths. Each path becomes its own `.pxar` archive — mount points
  inside a path are not followed, therefore `/etc/pve` (pmxcfs) is a separate archive.
- **Schedule** managed by the plugin: systemd timer `pve-homelab-host-backup.timer` (calendar syntax,
  `Persistent=true`), which calls `pvesh create /nodes/<node>/homelab-tools/host-backup-run` — scheduled runs appear in
  the PVE task log like manual runs.
- **Credentials**: password or API token secret in `/etc/pve/priv/homelab-tools/host-backup-<node>.json` (root only),
  passed to the client via `PBS_PASSWORD` (never in argv). Optional certificate fingerprint (*Read* button shows the
  fingerprint for comparison with the PBS dashboard).
- **Encryption** (optional): key created with `--kdf none`, stored root-only in `/etc/pve/priv`, *Export key* shows the
  key and a paper key.
- **Retention** (optional): `prune` with keep-last/daily/weekly/monthly/yearly after each backup (needs
  `Datastore.Prune`); otherwise use a prune job on the PBS.
- **Snapshots** list, **Restore archive** into `/root/host-backup-restore/<time>-<archive>` (never over the live system),
  **Test connection**.

| Method | Path | Description |
|--------|------|-------------|
| `GET` | `host-backup-status` | Settings (no secrets), timer, last result |
| `POST` | `host-backup-config` | Save settings + apply timer |
| `POST` | `host-backup-test` | Datastore status with the stored settings |
| `GET` | `host-backup-fingerprint` | Read PBS certificate fingerprint |
| `POST` | `host-backup-run` | Backup now (task) |
| `GET` | `host-backup-snapshots` | Snapshots of this node |
| `POST` | `host-backup-restore` | Restore one archive (task) |
| `GET` | `host-backup-key` | Export encryption key |

---

## 🔀 Port Forwarding / NAT

For guests on a private bridge (e.g. `vmbr1` with `10.10.10.1/24`) behind one public IP.

- **Port forwards** (DNAT): incoming interface, TCP/UDP/both, port or range, target IP and port.
  Presets: Web (80+443), SSH 2222→22, WireGuard 51820/udp, Plex 32400, Minecraft 25565.
- **Masquerading** (SNAT): private network → outgoing interface.
- **Additional public IPv4 (0.12.0)**, e.g. a Hetzner additional IP or subnet routed to the host: **1:1 NAT** (all
  ports of the address go to one guest, which also leaves with it) or **routing** (`/32` to `/24` routed to a private
  bridge, the guest uses the public address itself; route re-applied by an if-up hook).
- **Options:** hairpin NAT (guests reach forwards via the public IP) and IPv6 forwarding (routed, `accept_ra=2` on the
  uplink).
- **Network Wizard** tab: creates the private bridge (next free `vmbrN`, IPv4 + optional IPv6) via the PVE network
  API, reloads the network and sets up masquerading/hairpin/IPv6 in one step. Refuses while other network changes
  are pending. Existing interfaces are never changed.
- Rules live in an own nftables table `ip pve_homelab_nat` (never touches the PVE firewall tables), generated into
  `/etc/pve-homelab-tools/nat.nft`, checked with `nft -c` before they are loaded, and loaded at boot by
  `pve-homelab-nat.service`. `net.ipv4.ip_forward=1` is set via `/etc/sysctl.d/99-pve-homelab-nat.conf`.
- Config per node: `/etc/pve/homelab-tools/nat/<node>.json`.
- **Safety net (0.10.0)** for the Network Wizard, firewall Lockdown and port forwards on the uplink (default route):
  preview of the changes, second confirmation, then a 60-second countdown "Keep these changes?". Without *Keep* the
  host restores the snapshot itself (`/var/lib/pve-homelab-tools/rollback/<id>/`, transient systemd timer outside
  pvedaemon/pveproxy) – also when the browser lost the connection. Management ports of the host (TCP 22, 8006, 3128,
  5900-5999, 60000-60050) are not forwarded on the uplink without `force`. The wizard rejects networks overlapping an
  existing interface and warns about non-private (non-RFC-1918) networks.

| Method | Path | Description |
|--------|------|-------------|
| `GET` | `nat-status` | Rules, applied state, host interfaces, presets |
| `POST` / `PUT` / `DELETE` | `nat-forward` | Add (fields or `preset`, optional `sources`) / change allowed sources / delete (`id`) |
| `GET` / `POST` | `my-addresses` | Stored fixed addresses of the admin (offered in source and access fields) |
| `POST` / `DELETE` | `nat-masquerade` | Add / delete (`id`) |

---

## 📋 IP Overview, Disk Health, Certificates

- **IP Overview** — every NIC of every guest on the node: bridge, VLAN, MAC, configured IP (CT `ip=`, cloud-init
  `ipconfigN`), live IPs (QEMU guest agent / `lxc-info`), host addresses; addresses used twice are marked.
  `GET ip-overview`
- **Disk Health** — SMART health, temperature, power-on hours, wearout, reallocated/pending sectors, NVMe media
  errors (`smartctl -n standby`, sleeping disks are not woken up) and ZFS pool health/scrub. `GET disk-health`
- **Certificates** — expiry of `pve-ssl.pem` / `pveproxy-ssl.pem` of all cluster nodes, the cluster CA and all
  NPMplus certificates. `GET certificates`
- **Backup Coverage** — per guest: in an enabled backup job?, newest backup over all backup storages (also manual
  ones), age, count, verify state; warns about guests without job, only in disabled jobs, never backed up or older
  than N days. GUI only, native PVE API with the rights of the logged-in user.
- **Login Protection** — fail2ban per node: one-click install from the Debian repositories, bans after repeated
  failed logins to the PVE GUI/API (port 8006, read from the pvedaemon journal) and SSH, never bans private networks,
  *my addresses* and the NPMplus container (optional settings), banned addresses with unban, failed logins of the
  last 24 hours. `GET`/`POST login-protection`, `POST login-protection-install`, `POST login-protection-unban`
- **Scheduled Tasks** — all cron jobs (system files, user crontabs, `cron.daily` & co.) and systemd timers with the next
  run. Only root@pam can change jobs, and only in the crontab of root: preview with the next runs and warnings, two
  confirmations, automatic backup. `GET cron-jobs`, `POST cron-job`
- **DNS Aliases** — the PVE firewall takes only addresses; this ties a datacenter alias to a DNS name (e.g. dyndns) and
  updates it every 5 minutes. On DNS errors the last address stays. `GET dns-aliases`, `POST`/`DELETE dns-alias`

---

## 📚 Community Scripts

Adds a **"Community Scripts"** tab: a searchable catalog of the [community-scripts/ProxmoxVE](https://community-scripts.org)
project (LXC, VM, add-on and PVE-tool scripts). Filter by text and type, see OS, resources and details read from the
script header and **copy the install command**. *Open Shell* opens the
node shell (needs `Sys.Console`) so you can paste and run it.

- **The plugin never runs a script.** Third-party scripts run as root on the host: read them first (the tab links the
  script), take a backup. Not affiliated with the community-scripts project.
- Default source: the **scripts index of [community-scripts.org](https://community-scripts.org)**
  (`/api/scripts-index`, MIT), which the maintainers offer for integrations - please credit them, the tab does. It has
  names, types, status (disabled scripts are marked) and resources, **no descriptions, notes or default logins** (the
  project closed its full catalog API on 2026-12-19). Selecting a script reads its file from GitHub (never run) and
  shows OS, web interface address, privileged/unprivileged, architecture, tags, author and links, plus a short
  description from the app's own GitHub page (marked as such). Logos are guessed from the name, missing ones are hidden.
- Optional source **GitHub file list** (toolbar switch, remembered in the browser): names, types and install commands
  from the file list of the GitHub repository - no resources or disabled flags.
- Index, GitHub list and script details are cached for 24 hours per node (`/var/cache/hotte-pve-tools/`) and only refreshed when the tab is
  opened after that or on *Refresh catalog* (script details: 7 days) - no background job. The node needs outbound HTTPS. The copied command
  always downloads the current script from the repository when you run it. Your browser loads the small logos directly
  from `cdn.jsdelivr.net` (hotlinked, lazy).
- `GET community-scripts[?force=1][&source=index|github]`, `GET community-scripts-details?type=&slug=`

---

## 🔌 Single Node Mode

Adds a **"Single Node"** tab to the node view.

### Features

- **Auto-detection** — queries `pvecm status` to determine single-node vs cluster
- **Service dashboard** — shows status of cluster-related services with recommendations
- **Disable HA** — one-click disable of `pve-ha-crm` + `pve-ha-lrm` (not needed on single node)
- **Enable HA** — re-enable when joining a cluster later
- **Contextual tips** — different advice for single-node vs 2-node cluster setups
- **Quorum display** — for clustered nodes: expected votes, total votes, quorate status

### Services & Recommendations

| Service | Single Node | Cluster |
|---------|-------------|---------|
| `corosync` | Not running (no action needed) | Required |
| `pve-ha-crm` | **Disable** (saves resources) | Required for HA |
| `pve-ha-lrm` | **Disable** (saves resources) | Required for HA |
| `pve-firewall` | Optional (disable if external FW) | Optional |
| `spiceproxy` | Optional (disable if noVNC only) | Optional |

### GUI Layout

```
┌─────────────────────────────────────────────────────────────┐
│  Node: pve1  │  Single Node                                 │
├──────────────┼──────────────────────────────────────────────┤
│ ...          │ [⏻ Disable HA] [▶ Enable HA] [↻ Refresh]     │
│ ▶ Single     │──────────────────────────────────────────────│
│   Node       │  🖥️  Single Node (no cluster)                │
│              │      pve1                                     │
│              │──────────────────────────────────────────────│
│              │  Cluster Services                             │
│              │  Service        │ Status   │ Recommendation   │
│              │  corosync       │ Inactive │ ℹ No action      │
│              │  pve-ha-crm    │ Active   │ ⚠ Disable        │
│              │  pve-ha-lrm    │ Active   │ ⚠ Disable        │
│              │  pve-firewall  │ Active   │ ℹ Optional       │
│              │──────────────────────────────────────────────│
│              │  ℹ Single Node Tips                          │
│              │  • HA services not needed, can be disabled    │
│              │  • Corosync not running — no action needed    │
│              │  • No quorum issues on single node            │
└──────────────┴──────────────────────────────────────────────┘
```

### API Endpoints

| Method | Path | Description |
|--------|------|-------------|
| `GET` | `/nodes/{node}/homelab-tools/single-node-status` | Node/cluster status + service recommendations |
| `POST` | `/nodes/{node}/homelab-tools/single-node-apply` | Disable/enable HA services (`action`: `disable-ha` or `enable-ha`) |

---

## Contributing

Testing, bug reports and pull requests are welcome, see [CONTRIBUTING.md](CONTRIBUTING.md).

---

## Architecture

### File Structure

```
hotte-pve-tools/
├── metadata.json               # Plugin metadata & module registry
├── install.sh                  # Install/uninstall/repatch script
├── build-deb.sh                # Builds dist/hotte-pve-tools_<version>_all.deb
├── packaging/debian/           # control, postinst, prerm, triggers (re-patch after pve-manager updates)
├── packaging/release-notes.sh  # Release text from WHATS-NEW, TESTING-STATUS and CHANGELOG
├── templates/                  # PVE notification templates (host backup)
├── .github/workflows/build.yml # CI: syntax checks, .deb artifact, release on v* tags (v*-rcN = pre-release)
├── .github/workflows/usage-stats.yml # daily download counters -> branch usage-stats (tools/usage.sh --daily)
├── README.md                   # This file
├── CHANGELOG.md                # Version history
├── WHATS-NEW.md                # Version history in plain language (shown in the plugin)
├── TESTING-STATUS.md           # Per version: what was checked on the test host, what was not
├── .github/ISSUE_TEMPLATE/     # Issue forms: bug report, test feedback
├── docs/
│   ├── API.md                  # REST API reference
│   ├── MANUAL.md               # User manual (English)
│   ├── HANDBUCH.md             # User manual (German)
│   ├── HETZNER.md              # Guide: Hetzner dedicated server (English)
│   └── TESTING.md              # Test guide for a PVE test host
├── tests/
│   ├── smoke-test.sh           # Automated smoke test (run on the host)
│   ├── safe-apply-test.sh      # Safe apply / rollback test over HTTPS (harmless changes, on the host)
│   └── perl-check.sh           # CI: taint check, API schemas, permissions (with stubs, no PVE needed)
├── tools/
│   └── usage.sh                # Download counts of the release asset "ping" (rough usage count)
├── PVE/
│   └── API2/
│       └── HomelabTools.pm     # Perl REST API (all endpoints)
└── www/
    ├── 00-HomelabCommon.js     # Shared helpers (tab registration, dialogs) - loads first
    ├── StorageReconnect.js     # ExtJS panel: Network Storage
    ├── BackupForceStop.js      # ExtJS panel: Backup Tasks
    ├── SingleNodeMode.js       # ExtJS panel: Single Node status
    ├── SimpleFirewall.js       # ExtJS panel: Simple Firewall + presets
    ├── ReverseProxy.js         # ExtJS panel: Reverse Proxy Manager
    ├── HostBackup.js           # ExtJS panel: Host Backup (PBS)
    ├── PortForwarding.js       # ExtJS panel: Port Forwarding / NAT
    ├── NetworkWizard.js        # ExtJS panel: Network Wizard (private NAT network)
    ├── IpOverview.js           # ExtJS panel: IP Overview
    ├── DiskHealth.js           # ExtJS panel: Disk Health
    ├── Certificates.js         # ExtJS panel: Certificates
    ├── BackupCoverage.js       # ExtJS panel: Backup Coverage (GUI only)
    ├── ScheduledTasks.js       # ExtJS panel: Scheduled Tasks (cron, timers)
    ├── DnsAliases.js           # ExtJS panel: DNS Aliases (firewall aliases follow DNS names)
    ├── LoginProtection.js      # ExtJS panel: Login Protection (fail2ban)
    └── CommunityScripts.js     # ExtJS panel: Community Scripts catalog
```

### How It Works

**Backend** — `HomelabTools.pm` registers REST endpoints using `PVE::RESTHandler`. It uses PVE's own libraries (`PVE::Storage`, `PVE::Tools`) for storage operations and directly inspects `/proc`, `/run/lock`, and PVE config files for backup task management.

**Frontend** — ExtJS 7 panels registered via `Ext.define` overrides on `PVE.node.Config`. Each module adds a new tab to the node view. Communication with the backend uses `Proxmox.Utils.API2Request()`.

**Installation** — `install.sh` patches two PVE files:
1. `/usr/share/pve-manager/index.html.tpl` — adds `<script>` tags for our JS files
2. `/usr/share/perl5/PVE/API2/Nodes.pm` — registers the API sub-path

Both patches are marked blocks; uninstall removes only these blocks. Calls that need root (`pct`, `smartctl`, `nft`,
`/etc/pve/priv`) are `protected` and run in `pvedaemon`; node-local calls use `proxyto => 'node'`.

---

## Feedback and testing

Before a release, new features are only tried on the author's **single test host** (one node, harmless test
settings, no production use) - that is no guarantee, and many setups were never tried.
[TESTING-STATUS.md](TESTING-STATUS.md) lists per version what was checked there and what was **not checked at all** -
if you use a feature, please [tell us whether it worked](https://github.com/Hotte512/hotte-pve-tools/issues/new?template=test_feedback.yml),
also if it just worked. Problems: [report a problem](https://github.com/Hotte512/hotte-pve-tools/issues/new?template=bug_report.yml).
The overview page in the plugin has buttons for both (with your plugin and Proxmox VE version filled in). Questions and ideas: [Discussions](https://github.com/Hotte512/hotte-pve-tools/discussions). Security
problems: please report them privately via *Security → Report a vulnerability*, not as a public issue.

## Compatibility

| PVE Version | Status |
|-------------|--------|
| 9.3.x | ✅ Checked on one test host (9.3.1), not every module - see [TESTING-STATUS.md](TESTING-STATUS.md) |
| 9.0.x - 9.2.x | ❔ Should work, not checked with the current version |
| 8.x | ⚠️ Untested (installer warns) |

---

## ⚠️ Disclaimer

**Alpha status.** This software is in an early stage of development and has not been tested on many systems.

**AI assistance.** Parts of the code and documentation were created with the help of AI (Claude by Anthropic).
Everything was reviewed by the maintainer, but errors cannot be ruled out.

**Free, non-commercial community project.** This software is provided free of charge as a private hobby project,
without any commercial interest, paid support or service agreement.

**No warranty, limitation of liability.** This software is provided "as is", without warranty of any kind, express
or implied, including but not limited to fitness for a particular purpose (see sections 15 and 16 of the
[AGPL-3.0](LICENSE)). To the extent permitted by law, the authors are not liable for any damage resulting from
its use, in particular data loss, downtime, lost network access to the host (firewall, network or NAT changes),
or damage caused by third-party software installed through it (NPMplus, community scripts). Liability for intent
and gross negligence and mandatory statutory liability remain unaffected. You use it at your own risk.

This plugin modifies PVE system files and runs commands as root. It creates backups and can be cleanly
uninstalled, but:

- Make a backup or snapshot of the host before installing and before larger changes
- Keep console access (IPMI, KVM, provider rescue console) when you change firewall, network or port forwards
- PVE updates may overwrite patched files - the .deb re-patches automatically, otherwise re-run `install.sh`
- Test on a non-production system first
- Not affiliated with Proxmox Server Solutions GmbH; "Proxmox" is a trademark of Proxmox Server Solutions GmbH
- Not affiliated with the community-scripts project or the NPMplus project

## License

AGPL-3.0-or-later (compatible with Proxmox VE's license)
