# Hotte Lab Tools for Proxmox VE

Repository/package name: `hotte-pve-tools`. An independent project, not affiliated with Proxmox Server Solutions GmbH.

**HomeLab convenience tools for Proxmox VE 9.x** — a GUI plugin collection for single-node and small-cluster setups.

> **Version 0.7.0** · PVE 9.x (code checked against pve-manager 9.3.1; host test pending, see [docs/TESTING.md](docs/TESTING.md)) · [CHANGELOG](CHANGELOG.md)

---

## Modules

| Module | Version | Status | Description |
|--------|---------|--------|-------------|
| [Storage Reconnect](#-storage-reconnect) | 0.1.0 | ✅ Active | Reconnect SMB/NFS shares from GUI |
| [Backup Force Stop](#-backup-force-stop) | 0.2.0 | ✅ Active | Kill hanging backups + cleanup locks |
| [Single Node Mode](#-single-node-mode) | 0.3.0 | ✅ Active | Cluster/quorum status, disable HA services |
| [Simple Firewall](#-simple-firewall) | 0.4.0 | ✅ Active | Preset-based firewall rules + overview |
| [Reverse Proxy](#-reverse-proxy-manager) | 0.7.0 | ✅ Active | NPMplus LXC + proxy host GUI |
| Port Forwarding | — | 🔲 Planned | NAT/DNAT rules for VMs |
| Hetzner Network | — | 🔲 Planned | Hetzner IP/vSwitch wizard |

---

## Installation

```bash
# Download & extract
tar xzf hotte-pve-tools-v0.7.0.tar.gz
cd hotte-pve-tools

# Install (as root)
bash install.sh install

# Reload browser (Ctrl+Shift+R)
```

### Uninstall

```bash
bash install.sh uninstall
```

Removes only the marked plugin blocks from the PVE files and the plugin files; data in `/etc/pve/homelab-tools/` is kept.
User manual (German): [docs/HANDBUCH.md](docs/HANDBUCH.md).

### After PVE updates

PVE updates may overwrite patched files. Re-run `bash install.sh install` after upgrading.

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
  - Cleans up vzdump temporary files (`.tmp`, `.dat`, `.log.tmp`) from `/var/tmp/`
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
- **Proxy hosts** — list, add, delete; Let's Encrypt certificate (HTTP challenge), force HTTPS, access lists
- **Login stays on the host** — stored root-only in `/etc/pve/priv/homelab-tools/`, never sent to the browser;
  API calls run inside the container, the admin port need not be reachable from the host
- **Open NPMplus** — button opens the full NPMplus UI for everything else (certificates, streams, settings)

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
| `POST` | `/nodes/{node}/homelab-tools/proxy-route` | Add a proxy host |
| `DELETE` | `/nodes/{node}/homelab-tools/proxy-route` | Delete a proxy host |
| `POST` | `/nodes/{node}/homelab-tools/proxy-create-lxc` | Create NPMplus LXC (task) |

---

## 🔥 Simple Firewall

Adds a **"Simple Firewall"** tab to the node view — a simplified interface for PVE's built-in firewall.

### Features

- **Status Dashboard** — shows Datacenter/Host firewall enabled state + backend (iptables vs nftables)
- **Lockout Warning** — prominent banner if DC firewall is disabled (or warns before enabling without rules)
- **8 Quick Presets** — one-click rule sets that append to `/etc/pve/firewall/cluster.fw`
- **Guest Overview** — table of all VMs/CTs showing firewall on/off, rule count, inbound policy
- **Duplicate Detection** — presets are tagged; re-applying the same preset does nothing
- **Safe by Design** — only adds ACCEPT rules, never changes policies, never deletes rules

### Presets

| Preset | Ports Opened | Use Case |
|--------|-------------|----------|
| **Web Server** | 80, 443 | HTTP/HTTPS services |
| **SSH** | 22 | Remote shell access |
| **Mail Server** | 25, 587, 993, 995 | SMTP + IMAP + POP3 |
| **DNS** | 53 (TCP+UDP) | DNS resolver/server |
| **Database** | 3306, 5432 | MySQL + PostgreSQL |
| **Monitoring** | 3000, 9090, 9100 | Grafana + Prometheus + Node Exporter |
| **PVE Access** | 8006, 22, 3128 | PVE GUI + SSH + SPICE |
| **Lockdown** | 8006 only | Minimal access |

All preset rules are tagged with `# (homelab-preset:<id>)` comments for easy identification.

### GUI Layout

```
┌─────────────────────────────────────────────────────────────┐
│  Node: pve1  │  Simple Firewall                             │
├──────────────┼──────────────────────────────────────────────┤
│ ...          │ [↻ Refresh]                                   │
│ ▶ Simple     │──────────────────────────────────────────────│
│   Firewall   │ ┌──────────┐ ┌──────────┐ ┌──────────┐      │
│              │ │ DC: ✅ On │ │Host: ✅On│ │ nftables │      │
│              │ └──────────┘ └──────────┘ └──────────┘      │
│              │──────────────────────────────────────────────│
│              │ Quick Presets                                 │
│              │ ┌──────────┐ ┌──────────┐ ┌──────────┐ ┌───┐│
│              │ │🌐 Web    │ │🔑 SSH   │ │📧 Mail  │ │DNS││
│              │ │ 80+443   │ │ 22      │ │ 25+587..│ │53 ││
│              │ └──────────┘ └──────────┘ └──────────┘ └───┘│
│              │ ┌──────────┐ ┌──────────┐ ┌──────────┐ ┌───┐│
│              │ │💾 DB     │ │📊 Mon   │ │🔒 PVE   │ │🛡️ ││
│              │ │ 3306+5432│ │ 3000+.. │ │ 8006+.. │ │LCK││
│              │ └──────────┘ └──────────┘ └──────────┘ └───┘│
│              │──────────────────────────────────────────────│
│              │ Guest Firewall Status                         │
│              │ VMID│Name     │Type│Firewall│Rules│Policy In │
│              │ 100 │webproxy │ VM │ 🛡️ On  │  3  │ DROP     │
│              │ 101 │pihole   │ CT │ 🛡️ On  │  2  │ ACCEPT   │
│              │ 102 │nas      │ VM │ 🛡️ Off │  0  │ ACCEPT   │
└──────────────┴──────────────────────────────────────────────┘
```

### How It Works

The Simple Firewall does **not** replace PVE's built-in firewall. It:

1. **Reads** status from `/etc/pve/firewall/cluster.fw`, `host.fw`, and `<vmid>.fw`
2. **Appends** preset rules to the `[RULES]` section of `cluster.fw`
3. Rules are immediately picked up by `pve-firewall` or `proxmox-firewall`
4. **Never** modifies policies, never deletes existing rules
5. Tagged rules can be manually removed by editing `cluster.fw`

### API Endpoints

| Method | Path | Description |
|--------|------|-------------|
| `GET` | `/nodes/{node}/homelab-tools/firewall-overview` | DC/host status, backend, guest firewall states |
| `POST` | `/nodes/{node}/homelab-tools/firewall-preset` | Apply preset (`preset`: webserver, ssh, mail, dns, database, monitoring, pveaccess, lockdown) |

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

## Architecture

### File Structure

```
hotte-pve-tools/
├── metadata.json               # Plugin metadata & module registry
├── install.sh                  # Install/uninstall script
├── README.md                   # This file
├── CHANGELOG.md                # Version history
├── docs/
│   └── API.md                  # REST API reference
├── PVE/
│   └── API2/
│       └── HomelabTools.pm     # Perl REST API (all endpoints)
└── www/
    ├── StorageReconnect.js     # ExtJS panel: Network Storage
    ├── BackupForceStop.js      # ExtJS panel: Backup Tasks
    ├── SingleNodeMode.js       # ExtJS panel: Single Node status
    ├── SimpleFirewall.js       # ExtJS panel: Simple Firewall + presets
    └── ReverseProxy.js         # ExtJS panel: Reverse Proxy Manager
```

### How It Works

**Backend** — `HomelabTools.pm` registers REST endpoints using `PVE::RESTHandler`. It uses PVE's own libraries (`PVE::Storage`, `PVE::Tools`) for storage operations and directly inspects `/proc`, `/run/lock`, and PVE config files for backup task management.

**Frontend** — ExtJS 7 panels registered via `Ext.define` overrides on `PVE.node.Config`. Each module adds a new tab to the node view. Communication with the backend uses `Proxmox.Utils.API2Request()`.

**Installation** — `install.sh` patches two PVE files:
1. `/usr/share/pve-manager/index.html.tpl` — adds `<script>` tags for our JS files
2. `/usr/share/perl5/PVE/API2/Nodes.pm` — registers the API sub-path

Both files are backed up with `.distrib` suffixes for clean rollback.

---

## Compatibility

| PVE Version | Status |
|-------------|--------|
| 9.1.x | ✅ Tested |
| 9.0.x | ✅ Should work |
| 8.x | ⚠️ Untested (installer warns) |

---

## ⚠️ Disclaimer

This plugin modifies PVE system files. It creates backups and can be cleanly uninstalled, but:

- PVE updates may overwrite patched files — re-run `install.sh` after upgrades
- Test on a non-production system first
- Not affiliated with Proxmox Server Solutions GmbH

## License

AGPL-3.0-or-later (compatible with Proxmox VE's license)
