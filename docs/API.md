# API Reference — Hotte Lab Tools for Proxmox VE

Base path: `/api2/json/nodes/{node}/homelab-tools/`

All endpoints require authentication via PVE ticket or API token.

---

## Index

### `GET /nodes/{node}/homelab-tools`

Returns available sub-endpoints.

**Permissions:** any authenticated user

**Response:**
```json
[
    { "subdir": "storage-status" },
    { "subdir": "storage-reconnect" },
    { "subdir": "backup-status" },
    { "subdir": "backup-kill" }
]
```

---

## Storage Reconnect

### `GET /nodes/{node}/homelab-tools/storage-status`

List mount status of all NFS/CIFS network storages.

**Permissions:** `Datastore.Audit` on `/storage`

**Parameters:** none (besides `node`)

**Response:** Array of storage objects:

| Field | Type | Description |
|-------|------|-------------|
| `storage` | string | Storage ID |
| `type` | string | `nfs` or `cifs` |
| `server` | string | Remote server IP/hostname |
| `share` | string | Remote share/export path |
| `mountpoint` | string | Local mount point |
| `mounted` | boolean | `true` if currently mounted |
| `stale` | boolean | `true` if mount is hung (stat timeout) |
| `enabled` | boolean | `true` if storage is enabled in PVE config |

**Example:**
```json
[
    {
        "storage": "nfs-backup",
        "type": "nfs",
        "server": "10.0.0.5",
        "share": "/mnt/backup",
        "mountpoint": "/mnt/pve/nfs-backup",
        "mounted": true,
        "stale": false,
        "enabled": true
    }
]
```

---

### `POST /nodes/{node}/homelab-tools/storage-reconnect`

Reconnect (unmount + remount) a network storage.

**Permissions:** `Datastore.Allocate` on `/storage`

**Parameters:**

| Parameter | Type | Required | Default | Description |
|-----------|------|----------|---------|-------------|
| `storage` | string | yes | — | Storage ID to reconnect |
| `force` | boolean | no | `false` | Skip active backup check |

**Process:**
1. Check for active backups (skip if `force=true`)
2. Lazy unmount (`umount -l`) to handle stale mounts
3. Wait 1 second
4. Call `PVE::Storage::activate_storage()` to remount
5. Verify mount is active and not stale

**Response:**
```json
{
    "success": true,
    "message": "Storage 'nfs-backup' successfully reconnected."
}
```

**Error responses:**
```json
{
    "success": false,
    "message": "Storage 'nfs-backup' has active backups. Use 'force' to override."
}
```

---

## Backup Force Stop

### `GET /nodes/{node}/homelab-tools/backup-status`

List running/stuck vzdump tasks and guests left with a stale `lock: backup`.

**Permissions:** `Sys.Audit` on `/`

**Detection logic:**
1. Parse `/var/log/pve/tasks/active` for unfinished vzdump UPIDs of this node
2. Fallback: scan `/proc/*/cmdline` for `vzdump` processes (CLI runs)
3. Mark as `stuck` if runtime >1h or the worker process is gone
4. Only if no vzdump task is running: guests on this node whose config has `lock: backup` → `orphan-lock`

**Response:** Array of task objects:

| Field | Type | Description |
|-------|------|-------------|
| `vmid` | integer? | Guest VMID (if identifiable) |
| `vmname` | string? | Guest name from config |
| `vmtype` | string? | `qemu` or `lxc` |
| `upid` | string? | PVE task UPID |
| `pid` | integer? | Linux process ID |
| `starttime` | integer? | Start time (Unix epoch) |
| `status` | string | `running`, `stuck`, or `orphan-lock` |
| `lockfile` | string? | Lock info, e.g. `config lock: backup` (field name kept for compatibility) |

**Example:**
```json
[
    {
        "vmid": 100,
        "vmname": "webserver",
        "vmtype": "qemu",
        "upid": "UPID:pve1:00001234:...:vzdump:100:root@pam:",
        "pid": 4660,
        "starttime": 1740700000,
        "status": "stuck",
        "lockfile": "config lock: backup"
    },
    {
        "vmid": 102,
        "vmname": "mailserver",
        "vmtype": "qemu",
        "status": "orphan-lock",
        "lockfile": "config lock: backup"
    }
]
```

---

### `POST /nodes/{node}/homelab-tools/backup-kill`

Stop, force-kill, or clean up a backup task.

**Permissions:** `Sys.Modify` on `/`

**Parameters:**

| Parameter | Type | Required | Default | Description |
|-----------|------|----------|---------|-------------|
| `action` | enum | yes | — | `stop`, `kill`, or `clean-locks` |
| `upid` | string | no* | — | Task UPID to target |
| `vmid` | integer | no* | — | VMID to target |
| `force` | boolean | no | `false` | Skip safety checks |

*At least one of `upid` or `vmid` is required.

**Actions:**

#### `stop` — Graceful stop
1. Resolve PID from UPID (verified) or find vzdump process for VMID
2. Send `SIGTERM` (same as "Stop" in the PVE task viewer)
3. Wait up to 10 seconds for process to exit
4. Return error if still alive (suggest "Force Kill")

#### `kill` — Force kill + cleanup
1. Target only the task's worker process (UPID, verified by process start time) or, without UPID, vzdump processes for exactly this VMID — never all backups
2. `SIGKILL` child processes first (tar, zstd, ...), then the worker
3. For VMs: send `backup-cancel` to QEMU (the backup job runs inside QEMU)
4. Remove a stale `lock: backup` with `qm unlock` / `pct unlock`
5. Clean up vzdump temp files from `/var/tmp/`

#### `clean-locks` — Lock cleanup only (no process killing)
1. Refused while any vzdump task runs on the node (unless `force`)
2. Remove `lock: backup` with `qm unlock` / `pct unlock` (other lock types are left alone)

**Response:**
```json
{
    "success": true,
    "message": "Killed PIDs: 4660, 4661, 4662. Cleaned locks: /run/lock/pve-backup-100.lock.",
    "killed_pids": "4660,4661,4662",
    "cleaned_locks": "/run/lock/pve-backup-100.lock"
}
```

---

## Reverse Proxy (NPMplus)

The module drives an **NPMplus · Hotte** instance (github.com/Hotte512/NPMplus) running in its own LXC.
All NPMplus calls run inside the container via `pct exec … curl https://127.0.0.1:<port>/api`, so the NPMplus admin
port never has to be reachable from the PVE host.

Stored data:

| File | Content |
|---|---|
| `/etc/pve/homelab-tools/npmplus.json` | `{ "ctid": <id>, "port": 81 }` |
| `/etc/pve/priv/homelab-tools/npmplus-credentials.json` | NPMplus login (root-only, never returned by the API) |
| `/root/.pve-homelab-tools.cookies` (inside the CT) | NPMplus session cookie, renewed automatically on HTTP 401 |

Use an NPMplus account **without 2FA** – TOTP accounts cannot log in through the API.

### `GET /nodes/{node}/homelab-tools/proxy-status`

| Field | Type | Description |
|---|---|---|
| `configured` | boolean | a CTID is stored |
| `ctid`, `port` | integer | NPMplus container and admin port |
| `exists` | boolean | CT config exists |
| `running` | boolean | CT is running |
| `npmplus_running` | boolean | `GET /api` inside the CT answers |
| `admin_setup` | boolean | NPMplus already has an admin account |
| `credentials_set` | boolean | plugin login is stored |
| `ip` | string | first IPv4 of the CT |
| `installer_ref` | string | default git ref used by `proxy-create-lxc` |

### `POST /nodes/{node}/homelab-tools/proxy-config`

Use an existing NPMplus container and/or store the login. The login is verified against NPMplus before it is saved.

| Parameter | Type | Required | Description |
|---|---|---|---|
| `ctid` | integer | no | container that runs NPMplus |
| `port` | integer | no | admin port inside the CT (default 81) |
| `email`, `password` | string | no | NPMplus login (both together) |

### `GET /nodes/{node}/homelab-tools/proxy-routes`

Lists NPMplus proxy hosts: `id`, `domains`, `forward_scheme`, `forward_host`, `forward_port`, `ssl`, `certificate`,
`ssl_forced`, `enabled`, `online`, `access_lists`, `description`.

### `GET /nodes/{node}/homelab-tools/proxy-access-lists`

Lists NPMplus access lists (`id`, `name`) for the route dialog.

### `POST /nodes/{node}/homelab-tools/proxy-route`

Creates an NPMplus proxy host.

| Parameter | Type | Required | Description |
|---|---|---|---|
| `domains` | string | yes | domain(s), comma or space separated |
| `forward_scheme` | `http` \| `https` | no | default `http` |
| `forward_host` | string | yes | upstream host name or IP (IPv6 in brackets) |
| `forward_port` | integer | yes | upstream port |
| `ssl` | boolean | no | default 1: request a new Let's Encrypt certificate (HTTP challenge); not allowed for wildcard domains |
| `ssl_forced` | boolean | no | redirect HTTP → HTTPS |
| `access_list_id` | integer | no | NPMplus access list |
| `description` | string | no | shown in NPMplus |

Requesting a certificate can take up to a few minutes; DNS of the domain must already point to the proxy.

### `DELETE /nodes/{node}/homelab-tools/proxy-route`

| Parameter | Type | Required | Description |
|---|---|---|---|
| `id` | integer | yes | proxy host ID (its certificate stays in NPMplus) |

### `POST /nodes/{node}/homelab-tools/proxy-create-lxc`

Creates a new container with NPMplus as a PVE worker task (`homelabnpm`) and **returns the task UPID**.
Downloads `install/proxmox.sh` and `install/install.sh` from `raw.githubusercontent.com/Hotte512/NPMplus/<ref>/` and
runs `proxmox.sh` with `NONINTERACTIVE=1`. Afterwards the CTID is stored; the admin account is created once in the
NPMplus web UI (`https://<ct-ip>:81`), then the login is entered with `proxy-config`.

| Parameter | Type | Required | Default | Description |
|---|---|---|---|---|
| `ctid` | integer | yes | – | new CT ID (must be free) |
| `hostname` | string | no | `npmplus-hotte` | |
| `os` | `alpine` \| `debian` | no | `alpine` | |
| `storage` | string | no | `local-lvm` | rootfs storage |
| `template-storage` | string | no | `local` | |
| `bridge` | string | no | `vmbr0` | |
| `vlan` | integer | no | – | |
| `ip` | string | no | `dhcp` | IPv4/CIDR or `dhcp` |
| `gateway` | string | static IP | – | |
| `acme-email` | string | no | – | Let's Encrypt e-mail |
| `crowdsec`, `unifi-guard` | boolean | no | 0 | optional components of the installer |
| `auto-update` | boolean | no | 1 | daily image updates in the CT |
| `installer-ref` | string | no | pinned commit | git commit/branch of the installer |

The container is unprivileged, starts on boot, and gets the installer's default size (cores/RAM/disk).
Permissions: `Sys.Modify` on `/` and `VM.Allocate` on `/vms/{ctid}`.

---

## Simple Firewall

### `GET /nodes/{node}/homelab-tools/firewall-overview`

Get firewall status overview: datacenter/host enabled state, backend type, per-guest firewall status.

**Permissions:** `Sys.Audit` on `/`

**Detection method:**
1. Parse `/etc/pve/firewall/cluster.fw` for `enable: 1` in `[OPTIONS]`
2. Parse `/etc/pve/nodes/<node>/host.fw` for `enable: 1` and `nftables: 1`
4. Scan `/etc/pve/qemu-server/*.conf` + `/etc/pve/lxc/*.conf` for `firewall=1`
5. Parse `/etc/pve/firewall/<vmid>.fw` for rule counts and policy_in

**Response:**

| Field | Type | Description |
|-------|------|-------------|
| `datacenter_enabled` | boolean | DC-level firewall enabled |
| `host_enabled` | boolean | Host-level firewall enabled |
| `backend` | string | `iptables` or `nftables` |
| `guests` | array | Guest firewall info (see below) |

**Guest object:**

| Field | Type | Description |
|-------|------|-------------|
| `vmid` | integer | VM/CT ID |
| `name` | string | Guest hostname |
| `type` | string | `qemu` or `lxc` |
| `firewall_enabled` | boolean | Firewall enabled on any NIC |
| `rule_count` | integer | Rules in `<vmid>.fw` |
| `policy_in` | string | Inbound policy: `ACCEPT`, `DROP`, `REJECT` |

**Example:**
```json
{
    "datacenter_enabled": true,
    "host_enabled": true,
    "backend": "nftables",
    "guests": [
        {
            "vmid": 100,
            "name": "webproxy",
            "type": "qemu",
            "firewall_enabled": true,
            "rule_count": 3,
            "policy_in": "DROP"
        },
        {
            "vmid": 101,
            "name": "pihole",
            "type": "lxc",
            "firewall_enabled": true,
            "rule_count": 2,
            "policy_in": "ACCEPT"
        }
    ]
}
```

---

### `POST /nodes/{node}/homelab-tools/firewall-preset`

Apply a firewall rule preset. Appends tagged rules to `/etc/pve/firewall/cluster.fw`.

**Permissions:** `Sys.Modify` on `/`

**Parameters:**

| Parameter | Type | Required | Values |
|-----------|------|----------|--------|
| `preset` | enum | yes | `webserver`, `ssh`, `mail`, `dns`, `database`, `monitoring`, `pveaccess`, `lockdown` |

**Preset details:**

| Preset | Rules Added |
|--------|-------------|
| `webserver` | IN ACCEPT tcp 80, 443 |
| `ssh` | IN ACCEPT tcp 22 |
| `mail` | IN ACCEPT tcp 25, 587, 993, 995 |
| `dns` | IN ACCEPT tcp 53, udp 53 |
| `database` | IN ACCEPT tcp 3306, 5432 |
| `monitoring` | IN ACCEPT tcp 3000, 9090, 9100 |
| `pveaccess` | IN ACCEPT tcp 8006, 22, 3128 |
| `lockdown` | IN ACCEPT tcp 8006 |

**Behavior:**
- Rules appended to `[RULES]` section with comment tag `(homelab-preset:<id>)`
- Duplicate detection: if tag already exists, no rules added
- Creates `cluster.fw` and `[RULES]` section if missing
- Does NOT enable firewall or change policies

**Response:**
```json
{
    "success": true,
    "message": "Preset 'Web Server' applied: 2 rule(s) added.",
    "rules_added": 2
}
```

---

## Single Node Mode

### `GET /nodes/{node}/homelab-tools/single-node-status`

Get node/cluster detection, service status, and recommendations.

**Permissions:** `Sys.Audit` on `/`

**Detection method:**
1. Check if `/etc/corosync/corosync.conf` exists (clustered or not)
2. Run `pvecm status` to get node count, quorum status, vote counts
3. Query `systemctl is-active/is-enabled` for each relevant service

**Response:**

| Field | Type | Description |
|-------|------|-------------|
| `hostname` | string | Node hostname |
| `node_count` | integer | Number of nodes (1 = single node) |
| `quorate` | boolean | Whether cluster has quorum |
| `expected_votes` | integer | Expected vote count |
| `total_votes` | integer | Current total votes |
| `services` | array | Service status objects (see below) |

**Service object:**

| Field | Type | Description |
|-------|------|-------------|
| `name` | string | systemd service name |
| `active` | boolean | Currently running |
| `enabled` | boolean | Enabled for auto-start |
| `recommendation` | string | `disable`, `keep`, `optional`, `ok` |
| `recommendation_text` | string | Human-readable recommendation |

**Example:**
```json
{
    "hostname": "pve1",
    "node_count": 1,
    "quorate": true,
    "expected_votes": 0,
    "total_votes": 0,
    "services": [
        {
            "name": "corosync",
            "active": false,
            "enabled": true,
            "recommendation": "ok",
            "recommendation_text": "Not running without cluster config (no action needed)"
        },
        {
            "name": "pve-ha-crm",
            "active": true,
            "enabled": true,
            "recommendation": "disable",
            "recommendation_text": "Not needed on single node — can be disabled to reduce overhead"
        }
    ]
}
```

---

### `POST /nodes/{node}/homelab-tools/single-node-apply`

Disable or re-enable HA services.

**Permissions:** `Sys.Modify` on `/`

**Parameters:**

| Parameter | Type | Required | Description |
|-----------|------|----------|-------------|
| `action` | enum | yes | `disable-ha` or `enable-ha` |

**Actions:**

| Action | Effect |
|--------|--------|
| `disable-ha` | `systemctl disable --now pve-ha-crm pve-ha-lrm` |
| `enable-ha` | `systemctl enable --now pve-ha-crm pve-ha-lrm` |

**Response:**
```json
{
    "success": true,
    "message": "pve-ha-crm: disabled and stopped. pve-ha-lrm: disabled and stopped."
}
```

---

## Error Handling

All endpoints return standard PVE API error format on failure:

```json
{
    "status": 500,
    "message": "Storage 'xyz' not found.",
    "data": null
}
```

Permission errors return HTTP 403. Authentication errors return HTTP 401.
