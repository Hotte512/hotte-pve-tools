# API Reference — Hotte Lab Tools for Proxmox VE

Base path: `/api2/json/nodes/{node}/homelab-tools/`

All endpoints require authentication via PVE ticket or API token.

**root@pam only (since 0.11.2):** actions that effectively give root on the host are refused for every other user and
for all API tokens (tokens are never `root@pam`), even with the listed privilege: `host-backup-config`,
`host-backup-fingerprint`, `host-backup-pbs-storages`, `host-backup-key`, `proxy-create-lxc`, `proxy-config` with `ctid`/`port`,
`plugin-update`, `plugin-update-channel`. Error: HTTP 403 `Only root@pam may ...` (before 0.11.3: HTTP 500).

**Node-local endpoints** (`storage-*`, `backup-*`, `single-node-*`, `firewall-overview`) are forwarded to `{node}`
(`proxyto`) since 0.11.2; before, they acted on the node that served the GUI.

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

**`storage-status` (since 0.13.0):** all network/SAN storages of the node (nfs, cifs, cephfs, glusterfs, iscsi,
iscsidirect, rbd, zfs, pbs, lvm with `base`/`shared`). Extra fields per storage: `reconnect` (bool, nfs/cifs only;
`mounted`/`stale`/`problem` only for those), `guests[]` = `{ vmid, node, type, name, template, uses[] }` (current
guest configs of the cluster, filtered by `VM.Audit`), `guests_hidden` (count of the others), `backup_jobs[]` =
`{ id, enabled, schedule, comment }` (vzdump jobs in `jobs.cfg` with this `storage`).

### `POST /nodes/{node}/homelab-tools/storage-reconnect`

Reconnect (unmount + remount) a network storage.

**Permissions:** `Datastore.Allocate` on `/storage/{storage}`. Only `nfs`/`cifs` (`reconnect=1` in `storage-status`). Refused for disabled storages and storages restricted
to other nodes (`storage-status` does not list the latter). Before unmounting, the share is checked like PVE's
`check_connection` (CIFS `smbclient`, NFS `showmount`/TCP 2049); if it is not usable, `success=0` with the reason
and nothing is unmounted. `storage-status` (protected since 0.13.0) returns `problem` (text) for enabled storages
that are not mounted or stale. Unmount errors are returned; `stale` = `stat -f` hangs
or fails (ESTALE, EHOSTDOWN, ...).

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

**Permissions:** `Sys.Modify` on `/`; removing a guest lock (`kill` with a VMID, `clean-locks`) also needs
`VM.Config.Options` on `/vms/{vmid}`. A `upid` must be listed as an active vzdump task in `/var/log/pve/tasks/active`
and its PID must be a vzdump process, otherwise the call fails (nothing is killed).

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
5. Remove leftover vzdump temp files (also for multi-guest jobs). Before killing, the plugin reads storage, `--dumpdir`, `--tmpdir` and the guest list (or `--all`) from the process command line, the task log line "starting new backup job: vzdump ..." and `/etc/vzdump.conf`; the storage is resolved to its backup directory (directory storages; PBS: local tmpdir only), plus `/var/tmp`. Only these exact names are removed: `vzdump-(qemu|lxc)-<vmid>-<YYYY_MM_DD-HH_MM_SS>.tmp` (directory), `...dat` (partial archive) and `vzdumptmp<pid>_<vmid>` (directory), and only if modified after the task start. Final archives and logs are never touched. For `--all` jobs nothing is removed while another vzdump process runs.

#### `clean-locks` — Lock cleanup only (no process killing)
1. Refused while any vzdump task runs on the node (unless `force`)
2. Remove `lock: backup` with `qm unlock` / `pct unlock` (other lock types are left alone)

**Response:**
```json
{
    "success": true,
    "message": "Killed PIDs: 4660, 4661, 4662. Cleaned locks: /run/lock/pve-backup-100.lock.",
    "killed_pids": "4660,4661,4662",
    "cleaned_locks": "/run/lock/pve-backup-100.lock",
    "cleaned_files": ["/var/lib/vz/dump/vzdump-qemu-100-2026_12_03-10_00_00.tmp", "/var/lib/vz/dump/vzdump-qemu-100-2026_12_03-10_00_00.dat"]
}
```

`cleaned_files` (array of paths) is only filled by `kill`.

---

## Reverse Proxy (NPMplus)

The module drives an **NPMplus · Hotte** instance (github.com/Hotte512/NPMplus) running in its own LXC.
All NPMplus calls run inside the container via `pct exec … curl https://127.0.0.1:<port>/api`, so the NPMplus admin
port never has to be reachable from the PVE host.

Stored data:

| File | Content |
|---|---|
| `/etc/pve/homelab-tools/npmplus.json` | `{ "ctid": <id>, "port": 81 }` of the cluster-wide instance |
| `/etc/pve/homelab-tools/npmplus/<node>.json` | same, own instance of a node (since 0.13.0) |
| `/etc/pve/priv/homelab-tools/npmplus-credentials.json` | NPMplus login of the cluster-wide instance (root-only, never returned by the API) |
| `/etc/pve/priv/homelab-tools/npmplus-credentials-<node>.json` | NPMplus login of the own instance of a node |
| `/root/.pve-homelab-tools.cookies` (inside the CT) | NPMplus session cookie, renewed automatically on HTTP 401 |

Use an NPMplus account **without 2FA** – TOTP accounts cannot log in through the API.

**Instances (since 0.13.0):** a node uses its own NPMplus if `npmplus/<node>.json` has a `ctid`, otherwise the
cluster-wide one. `{node}` of the path selects the instance (also after the call was forwarded). Each instance has its
own login, default access list and proxy hosts.

**Cluster:** all proxy endpoints except `proxy-create-lxc` are forwarded (`proxyto_callback`) to the node that runs
the NPMplus CT of the instance (or the CT given as `ctid`), so the tab works on every node where the plugin is installed.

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
| `ip` | string | best address for port forwards: the IPv4 of the CT on a private bridge if it has a NIC there, otherwise `lan_ip` |
| `lan_ip` | string | IPv4 on a non-private (LAN) bridge (eth0 preferred); empty for a private-only CT |
| `private_ip`, `private_bridge` | string | IPv4 and bridge of the CT's NIC on a private bridge (no physical ports, or the bridge chosen at setup); empty if none |
| `forward` | object | state of the tcp 80/443 forwards to `ip` on the default-route interface: `state` = `active` \| `missing` \| `conflict` \| `unavailable`, `iface`, `to_ip`, `conflicts[]` (`id`, `proto`, `dport`, `to_ip`, `to_port`), `external[]` (texts of DNAT rules outside the plugin that also catch tcp 80/443 there, see `nat-status`), `reason` (unavailable) |
| `installer_ref` | string | default git ref used by `proxy-create-lxc` |
| `owner_node` | string | node the NPMplus CT runs on |
| `scope` | string | instance that serves `{node}`: `node` (its own), `cluster` (the cluster-wide one), empty if none |
| `scope_node` | string | `{node}` as resolved (`localhost` = the node name) |
| `cluster_ctid` | integer | CT of the cluster-wide instance (null if none) |
| `instances` | array | all configured instances: `scope`, `node` (empty for cluster-wide), `ctid`, `owner_node` |
| `error` | string | only if the state could not be determined (`pct status`, IP lookup, NPMplus health check); also logged to the journal |

### `POST /nodes/{node}/homelab-tools/proxy-config`

Use an existing NPMplus container and/or store the login. The login is verified against NPMplus before it is saved.
Changing `ctid` or `port` is **root@pam only**; when the container changes, the stored login is deleted (it is never
sent into another container).

| Parameter | Type | Required | Description |
|---|---|---|---|
| `ctid` | integer | no | container that runs NPMplus |
| `port` | integer | no | admin port inside the CT (default 81) |
| `email`, `password` | string | no | NPMplus login (both together), stored for the instance that serves `{node}` |
| `scope` | `node` \| `cluster` | no | with `ctid`/`port`: set the own instance of `{node}` or the cluster-wide one. Default: the instance that serves `{node}` now |
| `remove-node-instance` | boolean | no | forget the own instance of `{node}` (config + login; the CT is not touched). Alone only, root@pam only |

### `GET /nodes/{node}/homelab-tools/proxy-routes`

Lists NPMplus proxy hosts: `id`, `domains`, `forward_scheme`, `forward_host`, `forward_port`, `ssl`, `certificate`,
`ssl_forced`, `enabled`, `online`, `access_lists` (names), `access_list_id` (first list, 0 = none), `description`.

### `GET /nodes/{node}/homelab-tools/proxy-access-lists`

Lists NPMplus access lists: `id`, `name`, `default` (1 = the list stored as default for new proxy hosts),
`satisfy_any`, `users` (user names), `allow` (addresses with directive `allow`), `hosts` (number of proxy hosts).

### `POST /nodes/{node}/homelab-tools/proxy-access-protection` — `Sys.Modify` on `/`

Creates or updates the access list used as protection for new proxy hosts: **IP or password**. Addresses in
`allow` pass without login, everybody else needs user + password (HTTP basic auth). Technically: `satisfy any`,
`allow <address>` per entry and a final `deny all` (without it nginx would let everybody in); without `allow` only
the password applies. `pass_auth` is off (the `Authorization` header is not passed to the app). ACME challenges
(`/.well-known/acme-challenge/`) stay reachable.

| Parameter | Type | Required | Description |
|---|---|---|---|
| `id` | integer | no | list to update; default: the stored default list if it still exists, else a new list |
| `name` | string | no | default `Hotte Lab Tools` |
| `username` | string | no | `[A-Za-z0-9._@-]{1,64}`, default `admin`; replaces the users of the list |
| `password` | string | no | 12-72 characters; omitted: generated for a new list or user, kept for an existing user |
| `new-password` | boolean | no | generate a new password for an existing user |
| `allow` | string | no | IPv4/IPv6 addresses or CIDR networks (no `/0`), max. 32, comma/space/newline separated |
| `default` | boolean | no | default 1: store the list as default (`npmplus.json` `default_access_list_id`) |

Returns `id`, `name`, `username`, `allow`, `message` and, **only if generated**, `password` (once; NPMplus stores
a hash, the plugin nothing).

### `POST /nodes/{node}/homelab-tools/proxy-route-access` — `Sys.Modify` on `/`

Sets or removes the access list of an existing proxy host (`id`, `access_list_id`, 0 = none). Setting a list
requires a certificate and *Force SSL* on the host, otherwise the password would travel in clear text.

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
| `access_list_id` | integer | no | NPMplus access list; requires `ssl` and `ssl_forced` |
| `description` | string | no | shown in NPMplus |

Requesting a certificate can take up to a few minutes; DNS of the domain must already point to the proxy.

### `DELETE /nodes/{node}/homelab-tools/proxy-route`

| Parameter | Type | Required | Description |
|---|---|---|---|
| `id` | integer | yes | proxy host ID (its certificate stays in NPMplus) |

### `POST /nodes/{node}/homelab-tools/proxy-create-lxc`

Creates a new container with NPMplus as a PVE worker task (`homelabnpm`) and **returns the task UPID**.
**root@pam only** (the installer from GitHub runs as root on the host).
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
| `network` | `private` \| `lan` \| `both` | no | `lan` | `lan`: one NIC from `bridge`/`vlan`/`ip`/`gateway` (old behaviour). `private`: one NIC on `private_bridge` with static `private_ip`, gateway = bridge address; `bridge`/`vlan`/`ip`/`gateway` are ignored; needs a masquerade rule for the subnet (the installer needs internet). `both`: LAN NIC as `eth0` for the install, then `pct set -net1 name=eth1,bridge=<private_bridge>,ip=<private_ip>` after the installer |
| `private_bridge` | string | `private`/`both` | – | bridge with an IPv4 address on the node (gateway of the private network) |
| `private_ip` | string | `private`/`both` | – | static IPv4/CIDR inside the bridge subnet, not in use (host interfaces, static `ip=` of all guest configs) |
| `acme-email` | string | no | – | Let's Encrypt e-mail |
| `crowdsec`, `unifi-guard` | boolean | no | 0 | optional components of the installer |
| `auto-update` | boolean | no | 1 | daily image updates in the CT |
| `installer-ref` | string | no | pinned commit | git commit/branch of the installer |
| `scope` | `node` \| `cluster` | no | `cluster` | store the new CT as the own NPMplus of `{node}` or as the cluster-wide one (replaces a previous cluster-wide one) |

The container is unprivileged, starts on boot, and gets the installer's default size (cores/RAM/disk).
The call runs on `{node}` (`proxyto => node`); the CT is created there. After a successful install `npmplus.json`
additionally stores `network`, `private_bridge`, `private_ip`.
Permissions: `Sys.Modify` on `/` and `VM.Allocate` on `/vms/{ctid}`.

### `GET /nodes/{node}/homelab-tools/proxy-network`

Bridges of the node as network choices for `proxy-create-lxc`. Needs `Sys.Audit` on `/nodes/{node}`.

| Field | Description |
|---|---|
| `bridges[]` | `name`, `ips`, `address`, `cidr` (first IPv4 of the bridge), `ports` (number of non-guest ports), `private` (no ports), `default_route`, `masquerade[]` (rules covering the bridge subnet), `internet` (a masquerade rule exists), `gateway` (= `address`), `suggested_ip` (next free `a.b.c.d/len`, private bridges only) |
| `default_bridge` | bridge with the default route (LAN choice) |
| `private_bridge` | suggested private bridge: first private one with masquerade, else the first private one |

### `POST /nodes/{node}/homelab-tools/proxy-forward`

One click: forwards **tcp 80 and 443** of the default-route interface of the node to the NPMplus CT (`ip` of
`proxy-status`, i.e. its private IP if it has one) and enables hairpin NAT. Uses the same internal NAT functions and
lock as `nat-forward` (comment `NPMplus (CT <id>)`); port 81 (admin UI) is never forwarded. Forwarded to the node of
the NPMplus CT. Needs `Sys.Modify` on `/`.

| Parameter | Type | Required | Default | Description |
|---|---|---|---|---|
| `replace` | boolean | no | 0 | remove existing 80/443 forwards of that interface that point elsewhere; without it they are an error listing them (`Port 80/443 on vmbr0 already forwards elsewhere: tcp/80 -> 10.0.0.5. Use replace to overwrite.`) |
| `preview` | boolean | no | 0 | dry run: returns the nftables `rules` that would be added and the `replaced` forwards, changes nothing |
| `rollback` | integer | no | 0 | revert automatically after 30-600 s unless confirmed with `safe-confirm` (same safety net as `nat-forward` on the uplink; the GUI uses 60) |
| `ignore_external` | boolean | no | 0 | forward although a DNAT rule outside the plugin catches tcp 80/443 on that interface (that rule is not changed); without it this is an error. The preview returns them as `external[]` |
| `sources` | string | no | | allowed source IPv4 addresses/networks for the **443** forward (see `nat-forward`); port 80 stays open for Let's Encrypt and the redirect. Only for a new 443 forward: if it exists already the call fails (change it with `PUT nat-forward`). Does not restrict the hairpin rule (internal networks) or IPv6 |

Returns `{ success, message, iface, to_ip, added, replaced[] }`. Calling it again when everything is in place adds
nothing (`added` = 0).

### `POST /nodes/{node}/homelab-tools/proxy-pve-route`

Creates an NPMplus proxy host for the PVE web UI of a node: `https://<domain>` → `https://<target>:8006`, with the
NPMplus · Hotte option **ACME pass-through** (`npmplus_acme_passthrough`): NPMplus answers its own http-01
challenges, all other tokens go to `http://<target>:<acme-port>`. So the node can order its own Let's Encrypt
certificate (PVE ACME, standalone plugin on port 80) although ports 80/443 belong to NPMplus. Request buffering is
disabled for ISO uploads. Refuses a second proxy host with the same domain. Forwarded to the NPMplus node.

| Parameter | Type | Required | Default | Description |
|---|---|---|---|---|
| `domain` | string | yes | – | e.g. `pve.example.com` (DNS must point to NPMplus) |
| `target` | IPv4 | yes | – | node IP as seen from the NPMplus CT |
| `target-node` | string | no | – | only used for the description |
| `pve-port` | integer | no | 8006 | |
| `acme-port` | integer | no | 80 | |
| `ssl` | boolean | no | 1 | Let's Encrypt certificate for NPMplus too, force HTTPS |
| `access_list_id` | integer | no | – | does not apply to the ACME path |

The GUI then uses the native API of the node (as *Node → Certificates → ACME*): `PUT /nodes/{node}/config`
(`acme: account=<account>,domains=<…;domain>`) and `POST /nodes/{node}/certificates/acme/certificate` (task).

---

## Simple Firewall

### `GET /nodes/{node}/homelab-tools/firewall-overview`

**Permissions:** `Sys.Audit` on `/`

| Field | Type | Description |
|---|---|---|
| `datacenter_enabled` | boolean | `enable: 1` in cluster.fw |
| `host_enabled` | boolean | host firewall of this node (on unless `enable: 0` in host.fw) |
| `backend` | string | `iptables` or `nftables` (`nftables: 1` in host.fw) |
| `policy_in` | string | cluster input policy (default `DROP`) |
| `management_net` | string | value of the `local_network` alias, empty = auto-detected |
| `presets` | array | `{ id, name, ports, need_source, cluster_only }` |
| `applied` | object | `{ cluster: { <preset>: <count> }, host: { ... } }` |
| `guests` | array | `{ vmid, name, type, firewall_enabled, rule_count, policy_in }` |

### `POST /nodes/{node}/homelab-tools/firewall-preset`

**Permissions:** `Sys.Modify` on `/` (protected)

| Parameter | Type | Required | Description |
|---|---|---|---|
| `preset` | enum | yes | `webserver`, `ssh`, `mail`, `dns`, `database`, `monitoring`, `pveaccess`, `cluster`, `pbs`, `ping`, `wireguard`, `lockdown` |
| `scope` | enum | no | `cluster` (default, cluster.fw) or `host` (host.fw of `{node}`); `lockdown` is always cluster |
| `source` | string | for `cluster`, `lockdown` | IP, CIDR or `+ipset` the rules are limited to |
| `preview` | boolean | no | change nothing, return `{ preview: 1, file, changes[] }` (lines that would be written); for `lockdown` also `client_ip`, `client_in_source` |
| `force` | boolean | no | `lockdown` only: apply although the requesting client IP is not inside `source` |
| `rollback` | integer | no | `lockdown` only: 0 (default) or 30-600 s – automatic rollback unless confirmed with `safe-confirm` (see *Safe apply*) |

**Lockdown client check:** the request is refused (unless `force`) if the IP address of the client
(`RPCEnvironment::get_client_ip`, pveproxy passes the browser address to pvedaemon in the `PVEClientIP` header) is not
inside `source`. Requests without client IP (`pvesh` on the host) and from localhost are always allowed. Behind a
reverse proxy the address of the proxy is checked – which is also the address the firewall sees.
The endpoint has no `proxyto`: it runs on the node that received the request, the rollback snapshot is stored there
(`rollback.node` in the response).

Rules are inserted at the top of `[RULES]` under the cluster/host firewall lock, tagged
`# <label> (homelab-preset:<id>)`; identical lines are skipped. `lockdown` writes
`local_network <source> # management network (homelab-preset:lockdown)` into `[ALIASES]` and sets
`policy_in: DROP` (previous value saved in `/etc/pve/homelab-tools/firewall-state.json`). It refuses to overwrite a
`local_network` alias not created by the plugin.

**Response:** `{ success, message, rules_added, rollback? }` – `rollback` is `{ id, node, expires, timeout, remaining }`
when `rollback` was set.

### `DELETE /nodes/{node}/homelab-tools/firewall-preset`

Removes every line tagged with the preset (rules, header comments, the lockdown alias) from cluster.fw or host.fw;
for `lockdown` the saved `policy_in` is restored. Parameters `preset`, `scope`.

**Response:** `{ success, removed, message }`

---

## Host Backup (PBS)

Per node. All endpoints use `proxyto => 'node'`; the status/snapshot calls are `protected` because they read
`/etc/pve/priv`.

| File | Content |
|---|---|
| `/etc/pve/homelab-tools/host-backup/<node>.json` | settings (no secrets) |
| `/etc/pve/priv/homelab-tools/host-backup-<node>.json` | `{ secret }` password or API token secret (0600) |
| `/etc/pve/priv/storage/<storage>.pw` | read only, with `secret-storage`: password of a PBS storage of PVE |
| `/etc/pve/priv/homelab-tools/host-backup-<node>.key` | encryption key (optional) |
| `/etc/systemd/system/pve-homelab-host-backup.{service,timer}` | schedule (node-local) |
| `/var/lib/pve-homelab-tools/host-backup-last.json` | result of the last run |

### `GET host-backup-status` — `Sys.Audit` on `/nodes/{node}`

`{ configured, client_installed, client_version, config, repository, backup_id, secret_set, key_present, archives[],
suggested_paths[], default_excludes[], timer_active, next_run, last_trigger, last }` (times as epoch seconds).

### `POST host-backup-config` — root@pam only (decides which host files go to which server)

Full replace of the settings; optional values that are omitted are cleared, `secret` is kept if omitted.

| Parameter | Type | Required | Description |
|---|---|---|---|
| `server` | string | yes | PBS host name / IP |
| `port` | integer | no | default 8007 |
| `datastore` | string | yes | |
| `namespace` | string | no | |
| `username` | string | yes | `user@realm` or API token `user@realm!token` |
| `secret` | string | first save | password / token secret |
| `secret-storage` | storage ID | no | use the stored password of this PBS storage instead of an own secret; `username` must match the storage, the password is read at every run (a changed storage password is picked up); ignored if `secret` is given |
| `fingerprint` | string | no | SHA-256 `AA:BB:…` (self-signed PBS) |
| `backup-id` | string | no | default: node name |
| `paths` | string | yes | absolute paths, comma/newline separated (max 50, no spaces) |
| `excludes` | string | no | pxar exclude patterns |
| `encrypt` | boolean | no | client-side encryption, key is created on first save |
| `schedule_enabled`, `schedule` | boolean, string | no | systemd calendar event, validated with `systemd-analyze calendar` |
| `notify` | `failure` \| `always` \| `never` | no | PVE notification after a run (default `failure`, also warnings) |
| `keep-last/daily/weekly/monthly/yearly` | integer | no | prune after each backup |

### `POST host-backup-test` — `Sys.Audit`

Runs `proxmox-backup-client status`. **Response:** `{ success, message, total, used, avail }`

### `GET host-backup-pbs-storages` — root@pam only

PBS storages of *Datacenter → Storage* for the *Copy from PBS storage* field: `[{ storage, server, port, datastore,
namespace, username, fingerprint, disabled, password_set, encrypted }]`. Never returns passwords or keys.

### `GET host-backup-fingerprint` — root@pam only

Parameters `server`, `port`. Reads the certificate fingerprint without verifying it: `{ fingerprint }`.

### `POST host-backup-run` — `Sys.Modify`

Worker task `homelabhostbackup` (UPID). `proxmox-backup-client backup <name>.pxar:<path> … --backup-type host
--backup-id <id> [--ns] [--keyfile|--crypt-mode none] [--exclude …]`, then `prune` if retention is set.
Missing paths are skipped with a warning. Also called by the timer via `pvesh`.
Afterwards a notification is sent through the PVE notification system (`PVE::Notify`, template
`homelab-host-backup`, fields `type=homelab-host-backup`, `hostname=<node>`), depending on `notify`.

### `GET host-backup-snapshots` — `Sys.Audit`

`[{ snapshot, time, size, archives[], encrypted, protected, verified, comment }]`, newest first.

### `POST host-backup-restore` — `Sys.Modify`

Parameters `snapshot` (`host/<id>/<RFC3339 time>`), `archive` (`<name>.pxar`). Worker task `homelabhostrestore`,
restores into `/var/lib/pve-homelab-tools/host-backup-restore/<time>-<name>` (must not exist; removed again if the
restore fails). The key file is passed whenever it exists.

### `GET host-backup-key` — root@pam only, protected

`{ key, paperkey }`.

---

## Port Forwarding / NAT

Per node (`proxyto => 'node'`, protected). Config `/etc/pve/homelab-tools/nat/<node>.json`; rules in nftables table
`ip pve_homelab_nat` (`/etc/pve-homelab-tools/nat.nft`, loaded by `pve-homelab-nat.service`). Every change is
checked with `nft -c` and only saved if it applies.

### `GET nat-status` — `Sys.Audit`

`{ forwards[], onetoone[], routes[], masquerade[], applied, nft_installed, ip_forward, interfaces[{ name, ips[], default_route }], presets[],
hairpin, ipv6_forward, ipv6_uplink, ipv6_forward_active, external[], external_errors[], external_routes[], external_routes_error }`

`external[]` lists **DNAT rules outside the plugin** (read only, never changed): IPv4 `nat` table of
`iptables-legacy-save` and `iptables-nft-save` (e.g. `post-up iptables -t nat ...` lines in `/etc/network/interfaces`;
chain `OUTPUT` skipped) and native nftables tables other than `ip pve_homelab_nat` (rules with a `dnat` statement, chains
with hook `output` skipped, iptables-nft compat rules read via iptables-nft-save only). Each entry:
`{ source, iface, proto, dport, to, rule }`; an empty `iface`/`proto`/`dport` means "any" (also for negated matches).
`external_errors[]` names sources that could not be read. Two DNAT rules for the same port both hook into prerouting
at priority `dstnat`: only one takes effect, which one is not predictable.

`external_routes[]` lists **IPv4 routes outside the plugin** (read only, current state from `ip -j -4 route show table all`):
unicast routes except `proto kernel` (interface networks), the plugin's own `proto 201`, the default route and table
`local`, e.g. `up ip route add 203.0.113.8/29 dev vmbr1` in `/etc/network/interfaces` (`proto boot`). Each entry:
`{ dst, via, dev, table, proto }` (`dst` always with prefix), max. 200. Routes of an interface that is down are missing.
`external_routes_error` is set if the routes could not be read.

### `POST nat-forward` — `Sys.Modify`

| Parameter | Type | Required | Description |
|---|---|---|---|
| `iface` | string | yes | incoming interface |
| `to_ip` | string | yes | target IPv4 |
| `preset` | enum | no | `web`, `ssh`, `wireguard`, `plex`, `minecraft` (replaces proto/dport/to_port) |
| `proto` | enum | no | `tcp` (default), `udp`, `both` |
| `dport` | string | without preset | port or range `60000-60010` |
| `to_port` | integer | no | default: same port (not with a range) |
| `comment` | string | no | |
| `sources` | string | no | allowed source IPv4 addresses or networks, comma/space separated, max. 32 (no IPv6, no `/0`; host bits are cleared). Empty: from everywhere. Stored as `sources[]` in the forward (`nat-status`), rule `iifname <if> ip saddr { ... } ...`. The hairpin rule (internal networks via the public IP) is not restricted. Other senders are not forwarded and reach the host itself on that port |
| `preview` | boolean | no | dry run: `{ preview: 1, rules[], uplink, critical[], external[], message }` – the nftables lines that would be added (incl. hairpin), nothing is saved |
| `force` | boolean | no | allow management ports on the uplink (see below) |
| `ignore_external` | boolean | no | add the forward although a DNAT rule outside the plugin catches the same port (interface, protocol and port overlap, `+`/`*` interface wildcards honored); without it this is an error. The preview returns the overlapping rules as `external[]` |
| `rollback` | integer | no | 0 (default) or 30-600 s: automatic rollback unless confirmed with `safe-confirm`; the response then contains `rollback: { id, node, expires, timeout, remaining }` |

On the **uplink** (the interface with the IPv4 default route) a forward whose TCP port or range covers 22, 8006, 3128,
5900-5999 or 60000-60050 is refused unless `force=1` (UDP-only forwards are not checked). The GUI previews every
uplink forward and applies it with `rollback=60`.

### `PUT nat-forward` — `Sys.Modify`, parameters `id`, `sources`

Changes the allowed sources of an existing forward (empty = from everywhere) and applies the rules.

### `DELETE nat-forward` — parameter `id`

### `POST nat-onetoone` — `Sys.Modify`

**1:1 NAT** for an additional public IPv4 (e.g. a Hetzner additional IP routed to the host's main address): all ports
and protocols of `public_ip` go to `to_ip`, and the guest's outgoing traffic leaves with `public_ip` instead of the
host address.

| Parameter | Type | Required | Description |
|---|---|---|---|
| `iface` | string | yes | interface the additional address arrives on (usually the uplink, e.g. `vmbr0`) |
| `public_ip` | string | yes | additional public IPv4 |
| `to_ip` | string | yes | private IPv4 of the guest |
| `comment` | string | no | |
| `preview` | boolean | no | dry run: `{ preview: 1, rules[], uplink, external[], external_routes[], local[], masquerade, hairpin, forwards_on_iface, message }` |
| `force` | boolean | no | allow an address that is also configured on the host (`local[]` names the interfaces) |
| `ignore_external` | boolean | no | add it although DNAT rules outside the plugin exist on the interface (`external[]`) or the public address is already routed outside the plugin (`external_routes[]`: texts of the routes from `nat-status` `external_routes[]` that contain it, /8 or longer, so the 0.0.0.0/1 routes of a VPN do not count) |
| `rollback` | integer | no | as for `nat-forward`; the GUI sends `rollback=60` on the uplink |

Rules (table `ip pve_homelab_nat`): `iifname <if> ip daddr <public> dnat to <guest>` **before** the port forwards
(port forwards to the main address keep working, the additional address never reaches them), `ip saddr <guest>
oifname <if> snat to <public>` **before** the masquerade rules, and with the hairpin option
`iifname != <if> ip daddr <public> dnat to <guest>`. Refused: the main address of the default-route interface, a
public or guest address that is already mapped. Each entry in `nat-status` `onetoone[]`:
`{ id, iface, public_ip, to_ip, comment, enabled }`. The host firewall does not filter this traffic (forwarded, not
for the host): use the PVE firewall of the guest or a firewall inside the guest.

### `DELETE nat-onetoone` — parameter `id`

### `POST nat-route` — `Sys.Modify`

**Routed public addresses** (no NAT): an additional public IPv4 or network routed by the provider to the host (e.g.
Hetzner additional IP or subnet without own MAC) is routed on to a bridge; guests there use the public address
directly.

| Parameter | Type | Required | Description |
|---|---|---|---|
| `cidr` | string | yes | `a.b.c.d` (= `/32`) or a network `/24` to `/32` (network address, host bits refused) |
| `dev` | string | yes | bridge of the guests (must have an IPv4 address = the guests' gateway; not the default-route interface) |
| `comment` | string | no | |
| `preview` | boolean | no | dry run: `{ preview: 1, cidr, dev, gateway, commands[], guest, message }` |
| `rollback` | integer | no | as for `nat-forward`; the GUI always sends `rollback=60` |

Refused: private/special ranges (10/8, 100.64/10, 127/8, 169.254/16, 172.16/12, 192.168/16, 0/8, 224/3), overlap with
any existing route of the host (also its interface networks and local addresses, all tables), with another routed
entry or a 1:1 NAT address, and networks that contain the caller's address. Applied as `ip -4 route replace <cidr> dev
<bridge> proto 201` by the generated `/etc/pve-homelab-tools/routes.sh` (without argument: all routes, removes stale
`proto 201` routes); `/etc/network/if-up.d/hotte-pve-routes` runs it for the interface that comes up (boot, `ifreload`).
Guest: IPv4 `<address>/32`, gateway = the bridge's IPv4 (outside the /32: PVE containers add the on-link route
themselves, VMs need it configured). `nat-status` `routes[]`: `{ id, cidr, dev, comment, enabled, gateway, active }`
(`active` = route set right now). The masquerade rules only match the private source network, so routed guests keep
their address. The host firewall does not filter this traffic.

### `DELETE nat-route` — parameter `id`

### `POST nat-masquerade` — parameters `source` (CIDR), `oif`, `comment`

### `GET` / `POST my-addresses`

The admin's fixed public addresses, stored once cluster-wide (`/etc/pve/homelab-tools/my-addresses.json`) and offered in
the GUI ("Insert my addresses") for the sources of forwards and the access protection. `GET` (`Sys.Audit` on `/`):
`{ addresses[], client_ip }` (`client_ip` = address this request comes from, as the host sees it). `POST` (`Sys.Modify`
on `/`): `addresses` (IPv4/IPv6, optional `/prefix`, max. 32, no `/0`; empty clears them). Then re-applies the
login protection on every node whose settings use *my addresses* (`ignore_mine`); `message` names the updated nodes
and those that failed ("save its settings there again").


### `DELETE nat-masquerade` — parameter `id`

### `POST nat-options` — `Sys.Modify`

| Parameter | Type | Description |
|---|---|---|
| `hairpin` | boolean | Hairpin NAT: for every forward a second DNAT rule `iifname != <iface> ip daddr { <public IPs of iface> }`, plus `ct status dnat ip saddr <net> ip daddr <net> masquerade` for every masqueraded network. Public IPs are read when the rules are applied. |
| `ipv6_forward` | boolean | `net.ipv6.conf.all.forwarding=1` (`/etc/sysctl.d/99-pve-homelab-ipv6.conf`), routed IPv6, no NAT |
| `ipv6_uplink` | string | uplink that gets `accept_ra=2` (keeps SLAAC/RA), empty = none |

---

## Backup Coverage

GUI only (`www/BackupCoverage.js`), no plugin endpoint. Native API calls with the rights of the logged-in user:
`GET /cluster/resources?type=vm`, `GET /cluster/backup` + `GET /cluster/backup/{id}/included_volumes` (enabled vs.
disabled jobs; fallback `GET /cluster/backup-info/not-backed-up`), `GET /cluster/resources?type=storage` and
`GET /nodes/{node}/storage/{storage}/content?content=backup` per backup storage (shared storages once). A backup whose
`subtype` (qemu/lxc) differs from the guest type is not counted (VMID reused).

---

## Network Wizard

GUI only. It uses the native PVE network API, the NAT endpoints above and *Safe apply*:

1. `POST /nodes/{node}/network` (type `bridge`, `iface`, `cidr`, optional `cidr6`, `autostart`, `comments`, no `bridge_ports`)
2. `GET /nodes/{node}/network` → `changes` (diff `interfaces` → `interfaces.new`) is shown with the NAT rules as
   preview; *Cancel* = `DELETE /nodes/{node}/network` (drops the pending change)
3. `POST safe-begin` (`kind=network`, `timeout=180` as safety net while the steps run)
4. `PUT /nodes/{node}/network` (apply, returns a UPID; the GUI polls `GET /nodes/{node}/tasks/{upid}/status`)
5. `POST nat-masquerade` (source = bridge network, comment = bridge name), if enabled
6. `POST nat-options` (`hairpin`; `ipv6_forward` + `ipv6_uplink` when an IPv6 address is set)
7. `POST safe-arm` (`timeout=60`) → countdown dialog → `safe-confirm` or `safe-revert`.
   If a step fails, the GUI calls `safe-revert` at once.

The wizard refuses to start while `GET /nodes/{node}/network` reports pending changes. Client-side checks: the new
network must not overlap an existing interface address; a non-RFC-1918 network needs an extra confirmation.

## Safe apply (automatic rollback)

Per node (`proxyto => 'node'`, protected). Changes that can cut the connection are applied with a snapshot and a
timer **outside** pvedaemon/pveproxy:

- Snapshot directory `/var/lib/pve-homelab-tools/rollback/<id>/` (`<id>` = `<epoch>-<8 hex>`): `files/<n>` copies,
  `meta.json`, generated `revert.sh` (only constant paths), marker `armed`, after a revert `reverted`.
- Timer: `systemd-run --unit=pve-homelab-rollback-<id>-<expires> --on-active=<timeout>s /bin/sh …/revert.sh`
  (transient unit, gone after a reboot).
- `revert.sh` takes `flock` on `<id>/lock` (same lock as `safe-confirm`), restores/removes the files and reloads:

| kind | files | reload |
|---|---|---|
| `network` | `/etc/network/interfaces` + everything of `nat` | `rm interfaces.new`, `ifreload -a`, then NAT |
| `nat` | `nat/<node>.json`, `nat.nft`, `99-pve-homelab-nat.conf`, `99-pve-homelab-ipv6.conf` | `nft -f nat.nft` (or delete the table), unit removed if it did not exist, `ip_forward`/IPv6 forwarding sysctls reset |
| `firewall` | `/etc/pve/firewall/cluster.fw`, `firewall-state.json` | none, pve-firewall reads `cluster.fw` within 10 s |

Only one pending rollback per node; a second `safe-begin` (or a write with `rollback`) is refused until the first is
kept or reverted. Finished snapshots are removed after one hour.

### `GET safe-pending` — `Sys.Audit` on `/nodes/{node}`

`[{ id, kind, node, description, user, created, expires, timeout, remaining, state, timer_active, reverted_at }]`,
`state` = `pending` | `reverted` | `failed` | `unknown`; `failed` = the revert ran but a step did not work (file not
restored, `ifreload`/`nft`/routes failed), with `errors` (text). `timer_active=0` with `state=pending`: the timer is gone (reboot) –
keep or revert by hand.

### `POST safe-begin` — `Sys.Modify` on `/nodes/{node}`

| Parameter | Type | Required | Description |
|---|---|---|---|
| `kind` | `network` \| `nat` | yes | what to snapshot |
| `description` | string | no | shown in the dialog |
| `timeout` | integer | no | 30-600, default 60 |

**Response:** `{ id, node, expires, timeout, remaining }`

### `POST safe-arm` — `Sys.Modify`

Parameters `id`, `timeout` (30-600, default 60): restarts the countdown (new transient unit). Same response.

### `POST safe-confirm` — `Sys.Modify`

Parameter `id`: keep the change – stops the timer and deletes the snapshot. Fails with "Too late" if the revert
already ran. Firewall rollbacks additionally need `Sys.Modify` on `/`.

### `POST safe-revert` — `Sys.Modify`

Parameter `id`: stops the timer and runs `revert.sh` now (`systemd-run --wait`, outside pvedaemon). Fails with the
error text if a step of the revert did not work.

If a write with `rollback` fails after the snapshot was taken, the plugin reverts at once when a snapshotted file
already changed (e.g. rules active, routes failed) and only drops the snapshot when nothing changed; the error
message says which.

## IP Overview

### `GET ip-overview` — `Sys.Audit` on `/nodes/{node}`, protected, proxied

`{ guests: [{ vmid, name, type, running, net, bridge, vlan, mac, config_ip, live_ips[], duplicate, firewall }],
host: [{ name, ips[], default_route }] }`. Live IPs come from the QEMU guest agent (only if `agent` is enabled) and
`nsenter` (network namespace of the CT init process, mapped to the NIC by MAC). `duplicate` lists addresses that are
used by more than one guest/host interface. Only guests with `VM.Audit` for the caller are listed (like the
PVE resource tree). Live queries share a time budget (60 s, `guest-ips` 20 s); guests after that get
`live_error` "skipped: time limit of this overview reached". Agent output is read up to 1 MiB, max 64 addresses per NIC.

Per row also: `live_status` (`agent` | `agent-off` = agent not enabled in the VM config | `agent-error` | `lxc` |
`stopped`), `live_error` (reason, empty if none; also set for `lxc` if the CT lookup failed), `effective_ip` (the
static configured IPv4, or the live IPv4 if the config says dhcp/auto/manual/empty) and `effective_source`
(`config` | `live` | empty).

### `GET guest-ips` — `Sys.Audit` on `/nodes/{node}`, protected, proxied

Optional parameter `bridge` (only interfaces on this bridge). Returns
`[{ vmid, name, type, running, live_status, live_error, ips: [{ ip, source: config|live, bridge, net }] }]`; `ip` is
IPv4 without prefix. Used by the guest picker of the *Add port forward* dialog. The guest agent is only asked if
`agent` is enabled (timeout 4 s per VM).

## Login Protection

fail2ban per node (all calls are forwarded to `{node}`). Settings parameters (POST, all optional, missing = keep):
`enabled` (PVE login jail `hotte-pve`, port 8006), `ssh` (Debian's `sshd` jail), `maxretry` 3-20, `findtime` 1-1440
min, `bantime` 1-10080 min, `increment` (longer bans for repeat offenders, at most 1 week), `ignore_mine` (*my
addresses*), `ignore_private` (10/8, 172.16/12, 192.168/16, 100.64/10, fc00::/7, fe80::/10), `ignore` (more
addresses/networks, comma or space separated, max. 32, nothing larger than /8 (IPv4) or /16 (IPv6); empty clears).
`all_ports` (a ban blocks every tcp/udp port of the host instead of the jail's port), `forwards` (a ban also blocks
forwarded traffic of the address: port forwards/DNAT to guests, routed traffic; chain `f2b-forward` on the `forward`
hook). Defaults: on, on, 5, 10, 60, on, on, on, off, off. A change of `all_ports`/`forwards` restarts fail2ban (bans
are kept).
Loopback, the addresses of the NPMplus CT on this node and the cluster node addresses are always ignored. `ignoreip` is set per jail (`hotte-pve`,
`sshd`), not in `[DEFAULT]`. The filter only matches the first `rhost=` right after the `pvedaemon[pid]:` prefix, so
logged user names cannot choose the address to ban. The `sshd` jail gets `journalmatch` with `_COMM=sshd-session`
(OpenSSH 10). Writes run under the lock `/run/lock/hotte-pve-tools-login.lck`.

### `GET login-protection` — `Sys.Audit` on `/nodes/{node}`, protected, proxied

Optional `client`: the address to check for `client_ignored` (exactly one address; anything else = the caller's
address). The GUI passes `client_ip` of `GET my-addresses` on its own node, because a forwarded request (`proxyto`)
only shows the forwarding node.

`{ installed, running, version, managed, config: {...settings, configured}, client_ip, client_ignored,
jails: [{ name, active, currently_failed, total_failed, currently_banned, total_banned, banned: [{ ip, until }] }],
recent_failures: [{ ip, count, users, last }], recent_failures_hidden }` — `managed` = the plugin's jail file exists;
`recent_failures` = failed PVE logins of the last 24 hours (journal of pvedaemon, also without fail2ban), only with
`Sys.Syslog` on `/nodes/{node}`; without it the list is empty and `recent_failures_hidden` = 1.

### `POST login-protection` — `Sys.Modify` on `/nodes/{node}`, protected, proxied

Saves the settings and applies them: writes the filter and jail file, `fail2ban-client --test` (on error the old
files are restored and nothing changes), then `fail2ban-client reload` or `systemctl enable --now fail2ban`.
Fails if fail2ban is not installed.

### `POST login-protection-install` — `Sys.Modify` on `/nodes/{node}`, protected, proxied, returns a UPID

Worker task `homelabfail2ban`: `apt-get install -y --no-install-recommends fail2ban` (skipped if installed; on failure
`apt-get update` and one retry), then like
`POST login-protection` with the given settings.

### `POST login-protection-unban` — `Sys.Modify` on `/nodes/{node}`, protected, proxied

`ip` (one address) and optional `jail`; without `jail` in all jails, without `ip` all bans of all jails.

## Disk Health

### `GET disk-health` — `Sys.Audit` on `/nodes/{node}`, protected, proxied

`{ disks: [{ dev, model, serial, size, type, health, temperature, power_on_hours, wearout, warnings[] }],
pools: [{ name, health, size, alloc, free, frag, cap, scan, errors }], smartctl }`.
`health` is `PASSED`, `FAILED`, `STANDBY` (not woken up) or `UNKNOWN`.

## Certificates

### `GET certificates` — `Sys.Audit` on `/`, protected

`{ certificates: [{ source, name, domains, issuer, subject, notafter, days_left, file }], note }` — PVE certificates
of all nodes, the cluster CA and NPMplus certificates (only on the node that runs the NPMplus CT, otherwise `note`).

## Scheduled Tasks (cron)

### `GET cron-jobs` — `Sys.Audit` on `/nodes/{node}`, protected, proxied
Returns `jobs[]` (`source` root\|system\|user\|scripts, `file`, `line`, `schedule`, `user`, `command`, `hidden`, `enabled`,
`editable`, `description`, `next` epoch, `note`), `timers[]` (`unit`, `activates`, `next`, `last`), `digest` (crontab of
root), `can_edit`, `cron_active`, `backup_dir`, `errors[]`. Commands from files that are not world-readable are empty with
`hidden` 1 unless the caller is root@pam.

### `POST cron-job` — root@pam only (no API tokens), protected, proxied
Changes the crontab of root. `action` add\|update\|enable\|disable\|delete, `digest` (from `cron-jobs`), `line` (not for
add), `schedule`, `command`, `comment` (add only), `preview`. Returns `removed[]`, `added[]`, `next[]` (three runs),
`hints[]` (`level` info\|warn\|error, `text`), `backup`. Jobs switched off are kept as `#disabled# <line>`.

---

## DNS Aliases

Configuration: `/etc/pve/homelab-tools/dns-aliases.json` (cluster-wide). `hotte-pve-tools-dns.timer` calls `dns-alias-run` every
5 minutes on every node; only the node named in the file works, another one takes over if it is offline.

### `GET dns-aliases` — `Sys.Audit` on `/`, protected, proxyto node
`entries[]` (`alias`, `host`, `family`, `private`, `ip`, `cidr` = value in the firewall, `changed`, `error`, `error_since`,
`exists`, `refs[]`), `node`, `this_node`, `max`, `timer_active`, `firewall_enabled`, `other_aliases[]`.

### `POST dns-alias` — `Sys.Modify` on `/`, protected, proxyto node
`alias`, `host`, `family` ipv4\|ipv6, `private` (accept private addresses), `adopt` (take over an existing alias), `preview`.

### `DELETE dns-alias` — `Sys.Modify` on `/`, protected, proxyto node
`alias`, `remove-alias` (also delete the firewall alias; refused while it is used).

### `POST dns-alias-run` — `Sys.Modify` on `/`, protected, proxyto node
Resolve now. `force` = this node does it and stays responsible. Returns `changed[]`, `failed[]` or `skipped`.

---

## Community Scripts

### `GET community-scripts` — `Sys.Audit` on `/nodes/{node}`, protected, proxied

Parameters: `force` (boolean, optional) refreshes the cache; ignored while the cache is younger than 60 s.
`source` (`index` default | `github`; `api` is accepted as an old name for `index`).

`index`: the scripts index `https://community-scripts.org/api/scripts-index`, offered by the maintainers for
integrations (credit the project). One request, cached for 24 h in
`/var/cache/hotte-pve-tools/community-scripts-index.json` (the old `community-scripts.json` is deleted after the first
successful fetch). Fields: slug, name, type, status (`active`|`disabled`|`deleted`) and resources. Deleted scripts are
dropped, disabled ones get `disabled: 1`. Categories are the script types. No description, notes, default login or
upstream categories; `logo` is guessed from the name (selfh.st icons) and may be wrong or missing.

`github`: a reduced catalog from the GitHub file list of community-scripts/ProxmoxVE (one git trees API call; `ct/`,
`vm/`, `turnkey/`, `tools/pve/`, `tools/addon/`), cached separately in
`/var/cache/hotte-pve-tools/community-scripts-github.json`; no description, logos, resources, notes or `disabled`
flags, extra field `source_url`.

If the refresh fails, the stale cache is returned with `stale: 1` and `error`; without a cache the call returns an
empty catalog with `error` (no HTTP 500). The result also has `source_kind` (`index`|`github`) and `truncated`.
Requests use the User-Agent `hotte-pve-tools/<version>` and are retried (3 tries) on 400/429/5xx.

`{ scripts: [{ slug, name, description, type (lxc|vm|addon|pve|turnkey|other), categories[], logo, website, documentation,
page, port, updateable, privileged, default_user, default_passwd, execute_in[], notes: [{type (info|warning|danger), text}],
resources: {cpu, ram (MB), hdd (GB), os, version}, version, updated, variants: [{id (default|alpine), label, command,
resources, config_path}], disabled, disable_message, dev }], categories: [{name, icon, sort_order, count}], total,
skipped, fetched, source, project, license, cached, stale, error }` (fields the source does not provide are empty).

Scripts with `platforms` lacking `pve` and deleted scripts are dropped; disabled ones are kept (flag `disabled`, no
variants). `command` is built server-side from the validated slug/script path (`[a-z0-9._/-]`, no `..`) as
`bash -c "$(curl -fsSL https://raw.githubusercontent.com/community-scripts/ProxmoxVE/main/<dir>/<file>.sh)"`
(`dir`: lxc→`ct`, vm→`vm`, pve→`tools/pve`, addon→`tools/addon`, turnkey→`turnkey`; scripts flagged `dev` come from the
`ProxmoxVED` repository; the Alpine variant is prefixed with `var_os=alpine ` unless it has its own script).
The API never executes a command.

### `GET community-scripts-details` — `Sys.Audit` on `/nodes/{node}`, protected, proxied

Parameters: `type` (`lxc`|`vm`|`pve`|`addon`|`turnkey`), `slug` (`[a-z0-9._-]`, otherwise rejected).
Reads the script file from `raw.githubusercontent.com` (only parsed with regular expressions, never run) and the
description of the upstream project from `api.github.com/repos/<owner>/<repo>` (if the script links a GitHub
repository); cached for 7 days per script in `/var/cache/hotte-pve-tools/community-scripts-details/<type>-<slug>.json`.

`{ app, author, website, github, github_description, tags[], os, version, cpu, ram, disk, arm64 (1|0|''),
unprivileged (1|0|''), updatable (1 if `update_script` exists), web_scheme (http|https|''), web_port, web_path,
found (0 = listed upstream but no script file), script_url, v, fetched, cached, stale, error }`.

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

## Plugin Update

Update check against the GitHub Releases of `Hotte512/hotte-pve-tools` and 1-click update of the `.deb` package.
Both endpoints are protected (run in `pvedaemon`) and node-local (`proxyto: node`).

### `GET plugin-update` — `Sys.Audit` on `/nodes/{node}`

Parameter `force` (boolean): ignore the cache. The latest release is cached in `/var/cache/hotte-pve-tools/update.json`
(24 h; a failed check is retried after 1 h; a change of the channel invalidates it). GitHub is asked at
`https://api.github.com/repos/Hotte512/hotte-pve-tools/releases/latest` (channel `stable`: final releases only) or
`.../releases?per_page=30` (channel `beta`: the highest version of all non-draft releases, pre-releases included)
with `User-Agent: hotte-pve-tools/<version>` (timeout 15 s, Datacenter `http_proxy` honored). Additional fields:
`channel` (`stable` | `beta`), `prerelease` (the offered release is a pre-release), `notes` (release text of that
release, markdown, max. 30000 characters, built by `packaging/release-notes.sh`: `## What's new` + `## Technical changes`). Versions compare as
`1.2.0-alpha1 < -beta1 < -rc1 < -rc2 < -rc10 < 1.2.0`.

```json
{
    "installed": "0.9.0",
    "latest": "0.10.0",
    "update_available": true,
    "release_url": "https://github.com/Hotte512/hotte-pve-tools/releases/tag/v0.10.0",
    "published_at": "2026-12-10T08:00:00Z",
    "deb_url": "https://github.com/Hotte512/hotte-pve-tools/releases/download/v0.10.0/hotte-pve-tools_0.10.0_all.deb",
    "checked_at": 1796000000,
    "install_method": "deb"
}
```

`install_method` is `deb` (dpkg package installed) or `manual` (`install.sh`). `usage_ping` (boolean): anonymous
usage count is on, `auto_check` (boolean): daily background check is on (see `POST plugin-update-channel`).
Parameter `background=1` (used by the timer): cache TTL 20 h instead of 24 h, no connection to GitHub when `auto_check` is off. If GitHub is not reachable (HTTP 404/403,
rate limit, no network) the call still succeeds, `latest`/`update_available` stay unset and `error`
holds e.g. `repository not reachable (HTTP 404)`.

### `POST plugin-update-channel` — `root@pam` only, protected

Parameter `channel`: `stable` or `beta`. Stored cluster-wide in `/etc/pve/homelab-tools/update-channel.json`
(`{"channel": "beta"}`; missing file = stable). Switching back to stable never downgrades an installed pre-release.
Parameter `usage_ping` (boolean, optional): anonymous usage count on/off, stored in the same file
(`{"channel": "stable", "usage_ping": false}`; missing = on). Parameter `auto_check` (boolean, optional): daily
update check in the background (systemd timer `hotte-pve-tools-update-check.timer`, calls `GET plugin-update` with
`background=1`); missing = on. At least one of the three parameters is required.
Returns `{ success, channel, usage_ping, auto_check, message }`.

**Usage count:** with `usage_ping` on, the automatic check of `GET plugin-update` (cache expired, no `force`)
downloads the 1-byte release asset `ping` of the installed version (`.../releases/download/v<ver>/ping`, fallback
`.../releases/latest/download/ping`). GitHub counts the downloads (`tools/usage.sh`). Nothing else is sent.

### `GET plugin-docs` — all users (`proxyto` node)

Parameter `doc`: `manual` (`MANUAL.md`, English), `manual-de` (`HANDBUCH.md`, German) or `test-status`
(`TESTING-STATUS.md`). Returns `{ doc, version, text }` with the markdown of the version installed on the node,
read from `/usr/share/pve-manager/js/homelab/docs/` (the installer copies the files there). Error when the file is
missing (plugin older than 0.12.0 or files removed).

### `POST plugin-update` — `root@pam` only (installs a package as root), returns a UPID

Worker task `homelabupdate`: re-checks the release, downloads the `.deb` asset (URL must match
`https://github.com/Hotte512/hotte-pve-tools/releases/download/...`) and the release's `SHA256SUMS` asset to a temp
directory, compares the SHA-256 of the `.deb` with its entry (refused when the release has no `SHA256SUMS`, no entry
or a different checksum), verifies with
`dpkg-deb -f` that `Package` = `hotte-pve-tools`, `Version` = release version (tag `1.2.0-rc1` = package `1.2.0~rc1`) and `Architecture` = `all`, then runs
`apt-get install -y` with `DEBIAN_FRONTEND=noninteractive` and `NONINTERACTIVE=1`. The package's `postinst` runs the
installer and restarts `pvedaemon`/`pveproxy`. Refused (error before the task starts) when the plugin was installed
with `install.sh`, or when `apt-get check` fails (since 0.14.0-rc3: interrupted dpkg, apt/dpkg running, broken
dependencies; the message says what to do, nothing is downloaded). Applies to the addressed node only. The checksum detects broken or swapped downloads; it comes from the same
GitHub release, so it is no signature.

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
