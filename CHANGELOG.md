# Changelog

All notable changes to **Hotte Lab Tools for Proxmox VE** (`hotte-pve-tools`, formerly pve-homelab-tools) will be documented in this file.

Format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
Versioning follows [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

---

## [Unreleased]

## [0.14.0] - unreleased (rc4)

### Added
- **Scheduled Tasks** tab (user request): all cron jobs of the node (`/etc/crontab`, `/etc/cron.d`, crontabs of root and
  other users, `cron.hourly/daily/weekly/monthly`) with schedule in plain words and next run, plus the systemd timers.
  `GET cron-jobs` (`Sys.Audit`; commands from files that are not world-readable only for root@pam). Editor for the
  crontab of root only, `POST cron-job` (`add|update|enable|disable|delete`, root@pam only, no API tokens): digest check,
  own schedule parser, `crontab -n`, backup in `/var/lib/pve-homelab-tools/cron-backup/` (last 20), read-back check, entry
  in the cluster log without the command. `preview=1` returns the changed lines, the next three runs and hints
  (deleting commands, reboot/stop, `curl | bash`, unescaped `%`, PATH, every minute, mail output). GUI: preview with a
  required check mark (dangerous commands: also type `root`), then a second question with *No* as default. System,
  package and PVE files are never changed.
- **DNS Aliases** tab (user request): datacenter firewall aliases that follow a DNS name (dyndns). The PVE firewall takes only
  addresses, so `hotte-pve-tools-dns.timer` (every 5 minutes, idle without entries) resolves the names and updates the alias
  through PVE's own alias API. `GET dns-aliases`, `POST`/`DELETE dns-alias`, `POST dns-alias-run`. At most 10 names, IPv4 or IPv6, one
  address per alias (stays with the current one while DNS still returns it). If a name does not resolve, the last
  address stays. Never accepted: loopback, link-local, multicast, `0.x`; private addresses only with `private=1`;
  `local_network` (Lockdown) is refused. Existing aliases only with `adopt=1`. In a cluster one node does the work,
  another one takes over if it is offline. Uninstall removes the timer, the aliases keep their last address.

### Fixed
- Dark theme (rc2, [issue 3](https://github.com/Hotte512/hotte-pve-tools/issues/3)): boxes, cards, table highlights and the preview window used light backgrounds
  without a text color, so the light text of the dark theme was unreadable. Backgrounds are now translucent and work in both themes.
- DNS Aliases in a cluster (rc2, [issue 5](https://github.com/Hotte512/hotte-pve-tools/issues/5)): `dns-aliases`, `dns-alias` and `dns-alias-run` are forwarded to
  the selected node (`proxyto`). Before, the node of the login answered: wrong timer status, and *Resolve now* ran there.
- Error messages (rc2, [issue 4](https://github.com/Hotte512/hotte-pve-tools/issues/4)): no more double encoding (`&#39;`) in status lines and hints
  (`PVE.homelab.errText`); a function missing on a node with an older plugin says "Update the plugin on this node first";
  Scheduled Tasks and DNS Aliases no longer show "No entries" texts after a failed load.
- Installer (rc4): color codes only in a real terminal. The task viewer showed them as text (`[0;32m[OK][0m`) during a plugin update.

### Changed
- Plugin update (rc3): `POST plugin-update` runs `apt-get check` before the task starts. An interrupted dpkg, a running apt/dpkg or
  broken dependencies now give a clear message (what to do) before anything is downloaded; before, the task failed
  after the download with apt's error, and `pvedaemon`/`pveproxy` were restarted for nothing.
- The installer says before the service restart that the PVE web shell disconnects and the installation still finishes (rc2, [issue 4](https://github.com/Hotte512/hotte-pve-tools/issues/4)).

### Documentation
- All screenshots retaken with 0.14.0 and example addresses; Scheduled Tasks and DNS Aliases added to the README.

## [0.13.0] - 2026-12-28

### Added
- Reverse Proxy: **one NPMplus per node** besides the cluster-wide one. A node uses its own instance
  (`/etc/pve/homelab-tools/npmplus/<node>.json`, login `npmplus-credentials-<node>.json`) if it has one, else the
  cluster-wide `npmplus.json`; `{node}` of the API path selects it (`$PROXY_NODE`, also after forwarding to the node of
  the CT). New parameter `scope` (`node` | `cluster`) for `proxy-config` and `proxy-create-lxc`, new
  `proxy-config remove-node-instance` (root@pam); `proxy-status` returns `scope`, `scope_node`, `cluster_ctid` and
  `instances[]`. Login protection never bans the addresses of any NPMplus instance whose CT runs on the node (before:
  only the one instance). GUI: card *Used for*, list of the other instances, *Used for* in *Create NPMplus LXC* and
  *Use existing NPMplus LXC*, *Setup -> Remove own NPMplus of this node*. Existing installations keep their NPMplus as
  the cluster-wide one.
- Network Storage (rc4, user request): **which guests use a storage**. `storage-status` lists all network/SAN
  storages of the node (nfs, cifs, cephfs, glusterfs, iscsi, iscsidirect, rbd, zfs over iSCSI, pbs, lvm with `base`
  or `shared`) and returns per storage `guests[]` (`vmid`, `node`, `type`, `name`, `template`, `uses[]`),
  `guests_hidden` (no `VM.Audit`) and `backup_jobs[]` (vzdump jobs from `jobs.cfg` with this target), plus
  `reconnect` (only nfs/cifs; `mounted`/`stale` only for those). `_storage_guest_usage` reads the current section of
  all guest configs of the cluster (pmxcfs, never the storage itself): QEMU disks, ISO, cloud-init drive, EFI/TPM,
  unused disks, `vmstate`, `cicustom` snippets, hook scripts; LXC rootfs, mount points, unused disks and bind mounts
  below the storage path. GUI: column *Guests* (count, running from `/cluster/resources`, backup jobs), window with
  the details (click, double-click or *Show guests*), the reconnect confirmations name the running guests.
  rc5 (seen on a live host): the *Guests* cell showed "0" before the job count and was cut off; icons per storage
  type; LVM on iSCSI shows the portal of its base storage as server and "(on <base>)" after the volume group.
- Community Scripts (rc6): **community-scripts.org closed its public catalog API** on 2026-12-19
  (`db.community-scripts.org` answers HTTP 200 with `totalItems` 0 to anonymous clients; upstream issue
  community-scripts/ProxmoxVE#19500, a maintainer asks integrations to contact them on Discord). `_cs_fetch_catalog`
  recognises this (page 1 empty and `totalItems` 0) and dies with the fixed text `$CS_CLOSED_MSG` instead of
  "Catalog is empty". `GET community-scripts` no longer fails with HTTP 500 without a cache: it returns an empty
  catalog with `error`, `api_closed` and `source_kind`; with a cache it returns the cached data with `stale`, `error`
  and `api_closed`. New parameter `source` (`api` default | `github`): `github` = `_cs_fetch_github`, one call to the
  GitHub git trees API of community-scripts/ProxmoxVE (`main`, recursive); `ct/*.sh` -> lxc, `vm/*.sh` -> vm,
  `turnkey/*.sh`, `tools/pve/*.sh` -> pve, `tools/addon/*.sh` -> addon; slug = file name, the type is the category,
  command from the same `_cs_command`, extra field `source_url`; no description, logos, resources, notes or disabled
  flags. Separate cache `community-scripts-github.json` (24 h, same `force` rules); result fields `source_kind` and
  `truncated`. GUI: toolbar *Source: community-scripts.org | GitHub file list* (choice kept in the browser state
  `hotte-cs-source`), status bar and detail area explain the closed catalog and point to the GitHub list; with the
  GitHub source an info hint and per script a warning about the missing details plus a GitHub link (the
  community-scripts.org link is marked as guessed from the file name, *Updatable* is not shown). The plugin still
  never runs a script and does not ship a catalog copy (upstream does not want mirrors).
- Community Scripts (rc7): **new default source, the scripts index of community-scripts.org.** After the project closed
  its full API, its maintainers offered `https://community-scripts.org/api/scripts-index` for integrations (condition:
  credit the project). `GET community-scripts` parameter `source` is now `index` (default) | `github`; `api` stays as an
  old name for `index`. One request, cached 24 h per node in `community-scripts-index.json`; gives slug, name, type,
  status and resources. Deleted scripts are dropped, disabled ones are marked (hidden unless *Show disabled scripts*).
  Categories are now the script types. No descriptions, notes, default logins or upstream categories. Logos are guessed
  from the script name (selfh.st icons via jsdelivr) and hidden when missing. The old PocketBase code is removed, the old
  cache `community-scripts.json` is deleted after the first successful index fetch, `api_closed` is no longer returned.
  The GitHub file list stays as the second, switchable source. New endpoint `GET community-scripts-details`
  (`type`, `slug`; protected, proxied, `Sys.Audit`): reads the header of the script file from raw.githubusercontent.com
  (parsed with regexes, never run) and returns app, author, website, github, tags, os, version, cpu, ram, disk, arm64,
  unprivileged, updatable, `found`, `script_url`; cached 7 days per script in
  `/var/cache/hotte-pve-tools/community-scripts-details/<type>-<slug>.json`. GUI: selecting a script loads and shows
  these details (OS, privileged/unprivileged, architecture, updatable, tags, author, links) and the hint "Listed
  upstream, but there is no script file in the repository (yet)" when `found` is 0; grid columns *Category* and
  *Updated* removed; the status bar says "Data: community-scripts.org" and the detail area credits the scripts index (MIT).
- Community Scripts (rc8): the script details also give the **web interface** (`web_scheme`, `web_port`, `web_path`,
  from the closing "Access it using the following URL" line of the script) and the **description of the upstream
  project** (`github_description`, from `api.github.com/repos/<owner>/<repo>` of the project's GitHub link; empty if
  there is none or GitHub does not answer). The GUI shows the description with its source ("Description from the GitHub
  page of the project", linked) so it is not mistaken for text of community-scripts, and the web address as
  `http://<IP of the guest>:<port>`. Cached details carry `v` 2; older cache entries are read again.
- `CONTRIBUTING.md`: how to report problems and review findings, what to test first (clusters, PBS,
  network storage) and the rules for pull requests (taint mode, `protected`, permissions, ASCII, Safe Apply).
- `docs/HETZNER.md`: step-by-step guide (English) for a Hetzner dedicated server: MAC filter, private NAT
  network with routed IPv6, NPMplus with ports 80/443, Proxmox VE route, additional IPv4 (1:1 NAT, routing, virtual MAC),
  vSwitch (manual), recovery.

### Fixed (rc2, own review of the areas named in discussion #2)
- Host Backup: the `server` pattern of `host-backup-config`/`host-backup-fingerprint` was not anchored (top-level
  `|`), so `pbs.lan:8007` or values with spaces passed and produced a bogus IPv6 repository.
- Host Backup: a custom Backup ID (from the JSON config, tainted) went into the task UPID; it is now untainted in
  `_hb_backup_id` (the worker could fail to start over HTTPS).
- Host Backup: restore passes `--keyfile` whenever the key exists, not only while encryption is on (older encrypted
  snapshots could not be restored after switching it off). A failed restore removes its partial folder.
- Host Backup: restores now go to `/var/lib/pve-homelab-tools/host-backup-restore` instead of
  `/root/host-backup-restore`; `/root` is a default backup path, so restored copies (incl. `etc_pve/priv`) were
  backed up again. Default excludes are archive-relative (`*.tmp`, `/.cache`): pxar matches `--exclude` relative to
  each archive root, the old `/root/...` patterns matched nothing. The dialog explains this.
- Host Backup: error messages and notifications contain the client's stderr also when a custom `errfunc` is used
  (before: only "exit code 255"). Skipped missing paths end the run as `warning`, not `ok`.
- `install.sh`: the host backup timer is re-enabled with `hostname -s` (node name), not `hostname`.
- Storage Reconnect: `_is_stale` treated only a hanging `stat` as stale; an immediate error (ESTALE, EHOSTDOWN,
  ENOTCONN) showed as connected and a reconnect reported success on a still broken mount. Now any failure of
  `timeout stat -f` counts.
- Storage Reconnect: disabled storages and storages restricted to other nodes are refused (and the latter are not
  listed); permission is `Datastore.Allocate` on `/storage/{storage}`; unmount errors are reported instead of
  swallowed; `/proc/mounts` is read with a 16 MB limit and octal escapes (`\040`) are decoded; the result message
  says whether the storage is not mounted or mounted but not responding.
- Storage Reconnect GUI: *Reconnect* asks for confirmation and warns about guests with disks on the storage; the
  buttons are disabled while a request runs; the *Force* text no longer claims to abort the backup (manuals fixed).
- Safe Apply: `revert.sh` always reported success. Failed steps (file not restored, `ifreload`, `nft`, routes) are
  now collected in `<id>/errors`, the script writes `failed` and exits 1; `safe-pending` returns `state=failed` +
  `errors`, `safe-revert` fails with the text, the countdown dialog shows it.
- Safe Apply: when a write with `rollback` failed after `_safe_begin`, the snapshot was dropped even if part of the
  change was already live (e.g. `nat.nft` active, `routes.sh` failed). New `_safe_abort`: compares the snapshotted
  files and reverts at once if one changed, drops the snapshot only if nothing changed.
- Storage Reconnect (rc3, found on a live host with a removed SMB share): new `_storage_probe` runs the same check
  as PVE's `check_connection` (CIFS: `smbclient //server/share -c 'echo 1 0'` with the stored credentials and
  `smbversion`; NFS: `showmount --exports` incl. whether the export is offered, NFSv4 options: TCP 2049) and maps the
  result to a reason (share missing, login failed, access denied, server not reachable, SMB version). Reconnect
  checks first and **does not unmount** if the share is not usable (a broken CIFS/NFS mount reconnects by itself
  once the server is back, an unmounted one does not). `storage-status` returns `problem` for storages that are not
  mounted or stale and is `protected` now (the check reads `/etc/pve/priv/storage/<id>.pw`). GUI column *Problem*.
- Safe Apply: `_safe_arm` starts the new timer before stopping the old one (a failed `systemd-run` left the change
  without any timer); timers get `RemainAfterElapse=no`.

## [0.12.2] - 2026-12-10

First final release after 0.12.0; it also contains everything from 0.12.1 (only released as a pre-release).

### Added
- Maintainer tooling: workflow `usage-stats.yml` records the download counters of all releases once a day in
  `usage.csv` on the branch `usage-stats`; `tools/usage.sh --daily [days]` shows pings and `.deb` downloads per day.
  Nothing changes in the plugin or in what it sends.
- Host Backup: **Copy from PBS storage** in the settings dialog. New `GET host-backup-pbs-storages` (root@pam,
  `protected`) lists the PBS storages of `storage.cfg` without passwords; selecting one fills server, port,
  datastore, namespace, user and fingerprint. New `host-backup-config` parameter `secret-storage`: the host backup
  uses the stored password of that storage (`/etc/pve/priv/storage/<id>.pw`), read at every run; the user must
  match the storage, an own `secret` replaces the link. The status card names the storage; a missing storage or
  password is shown as a warning. The host backup keeps its own encryption key.
- Port Forwarding: column **Guest** in the tables *Port forwards*, *1:1 NAT* and *Routed public addresses* (single
  addresses only): VMID, name and type of the guest that owns the target IP, from `guest-ips` (display only, filtered by
  `VM.Audit`; the rules still store only the IP, so a changed guest address shows up as *unknown*). Several guests with
  the same address get a warning icon. Looked up again on *Refresh*, otherwise at most once a minute.

### Fixed
- Port Forwarding, Login Protection and Disk Health: the tab did not scroll, so on small screens or with many entries
  the lower tables were cut off. The tabs now scroll (`scrollable: 'y'`), the tables keep a minimum height.

### Changed
- Docs: install the `.deb` from `/tmp` instead of `/root` (README, user manual), so apt does not show the notice
  *Download is performed unsandboxed as root* (user `_apt` cannot read `/root`); the notice is explained.

## [0.12.1] - 2026-12-06

### Added
- Port Forwarding: **routes outside the plugin** (`nat-status` `external_routes[]`, read only): active IPv4 unicast
  routes except `proto kernel`, the plugin's `proto 201`, default and table `local` (`_nat_external_routes`, from
  `ip -j -4 route show table all`, max. 200), shown in the new table *Routes outside this plugin (read only)* with
  gateway, interface, table and origin.

### Fixed
- `nat-onetoone`: an additional IP that is already routed outside the plugin (e.g. `up ip route add <ip>/32 dev vmbr1`)
  was accepted without a warning; the DNAT would take the traffic away from that route. Now refused unless
  `ignore_external`, the preview returns the routes as `external_routes[]` and the GUI warns. Routes shorter than /8
  (VPN `0.0.0.0/1`) do not count.

### Changed
- README: compatibility table no longer claims tests on PVE 9.1 (never checked with current versions), modules
  from 0.8-0.10 marked active instead of new, file tree lists Login Protection, TESTING-STATUS, issue forms and test
  scripts.

## [0.12.0] - 2026-12-05

### Added
- **Backup Coverage** tab (`www/BackupCoverage.js`, GUI only, native API): per guest whether it is in an *enabled*
  backup job (`/cluster/backup` + `included_volumes`; PVE's `not-backed-up` counts disabled jobs as covered),
  newest backup over all backup storages, age, count, verify state. States: no job, job disabled, never backed up,
  older than N days (1-31, default 2, saved in the browser), OK, template. Notes for unreadable storages and backups
  of guest IDs that no longer exist. Overview list entry.
- **Reverse Proxy: access protection** ("IP or password"). *Setup → Access protection* creates or updates an NPMplus
  access list (`POST proxy-access-protection`): one user with a generated 24-character password (shown once, with a
  copy button; or an own password, 12-72 characters) and optional fixed IPv4/IPv6 addresses/networks that pass without
  login (`satisfy any` + `allow` + final `deny all`; `pass_auth` off). The list is stored as default
  (`npmplus.json` `default_access_list_id`) and preselected in *Add Host* and *Proxmox VE Route*. New *Access* button
  (`POST proxy-route-access`) sets or removes the list of an existing host; the hosts table marks unprotected hosts.
  `proxy-access-lists` returns `default`, `users`, `allow`, `hosts`; `proxy-routes` returns `access_list_id`.
  Hosts get `npmplus_access_list_type` `custom` with the list (`public` without); NPMplus ignores the ids otherwise.
- **Reverse Proxy: guest picker in *Add Host*.** Lists the addresses of the guests on the node of the NPMplus CT
  (`guest-ips`, without the NPMplus CT, addresses on its private bridge first) and fills *Target host/IP*.
- **Reverse Proxy: *Setup → Forward admin UI (port 81)*** (GUI only): optional forward of the NPMplus admin UI via
  `nat-forward` on the default-route interface of the CT's node (public port selectable, not 80/443), with preview,
  60 s rollback, a strong warning (no source restriction, host firewall does not apply) and a required confirmation of
  password + 2FA. An existing forward to the admin port is only shown. `proxy-forward` still never forwards 81.

- **Port forwards: allowed sources.** Every forward can be limited to source IPv4 addresses/networks (`sources` in
  `POST nat-forward`, new `PUT nat-forward` to change it; nftables `ip saddr { ... }` on the incoming rule, hairpin
  stays unrestricted; IPv6 and `/0` refused, host bits cleared). Port Forwarding shows a *From* column and an *Allowed
  sources* button. `proxy-forward` takes `sources` for port 443 (80 stays open for Let's Encrypt); the admin UI forward
  has the field too.
- **Port Forwarding: 1:1 NAT for additional public IPv4 addresses** (e.g. a Hetzner additional IP routed to the
  host). `POST`/`DELETE nat-onetoone`, `nat-status` returns `onetoone[]` (stored in `nat/<node>.json`). Rules in
  `ip pve_homelab_nat`: DNAT `iifname <if> ip daddr <public>` before the port forwards, SNAT `ip saddr <guest> oifname
  <if>` before masquerade, hairpin DNAT with the hairpin option. The main address of the default-route interface and
  duplicate public/guest addresses are refused, host addresses need `force`, external DNAT rules on the interface
  `ignore_external`; preview and `rollback` like `nat-forward`. GUI table *1:1 NAT (additional public IPs)* with guest
  picker, preview and 60 s rollback on the uplink.
- **Port Forwarding: routed public addresses (no NAT).** `POST`/`DELETE nat-route`, `nat-status` returns `routes[]`
  (stored in `nat/<node>.json`). An additional public IPv4 or network (/24-/32) is routed to a private bridge
  (`ip -4 route replace ... proto 201` via the generated `/etc/pve-homelab-tools/routes.sh`, re-applied by
  `/etc/network/if-up.d/hotte-pve-routes` when the bridge comes up); guests use it with gateway = bridge address.
  Refuses private ranges, overlaps with host routes, other entries or 1:1 NAT, the uplink and networks containing the
  caller's address; preview and `rollback` (the snapshot includes `routes.sh`, revert re-runs it). GUI table *Routed
  public addresses (no NAT)* with guest settings in the preview.
- **Feedback and test status.** `TESTING-STATUS.md` (per version: what was checked on the single test host, what was not checked at all; states
  clearly that this is no production experience);
  `packaging/release-notes.sh` adds it as `## Test status` with a request for feedback, the *What's new* window shows
  it as its own tab. GitHub issue forms `bug_report.yml` and `test_feedback.yml` (+ `config.yml`: security reports
  privately). Overview page: buttons *Report a problem*, *Give test feedback* (issue form with plugin and PVE version
  prefilled via URL, opened in the browser only), *Test status*, *User manual*; a hint with the same links when a
  test version (`~rcN`, `~betaN`, `~alphaN`) is installed.
- **My addresses** (`GET`/`POST my-addresses`, `/etc/pve/homelab-tools/my-addresses.json`, cluster-wide): fixed
  addresses of the admin, stored once. Address fields (forward sources, access protection) get *Insert my addresses*,
  *Insert current IP* (client IP as seen by the host) and *Save as my addresses* (`PVE.homelab.addressField`).
- **Login Protection** tab (`www/LoginProtection.js`, module *Login Protection*): fail2ban per node.
  `POST login-protection-install` (worker `homelabfail2ban`: `apt-get install --no-install-recommends fail2ban`, then
  apply), `GET`/`POST login-protection`, `POST login-protection-unban` (one address, one jail or all). Generated filter
  `/etc/fail2ban/filter.d/hotte-pve.conf` (pvedaemon journal, `authentication failure; rhost=`, IPv4-mapped prefix
  stripped so the ban lands in the IPv4 set) and jails `/etc/fail2ban/jail.d/zz-hotte-pve-tools.conf` (`hotte-pve` on
  port 8006, Debian's `sshd` on/off, maxretry / findtime / bantime, optional `bantime.increment`; `ignoreip` = loopback,
  private networks (optional), *my addresses* (optional), own list and the NPMplus CT addresses on this node).
  `fail2ban-client --test` before the reload, the previous files are restored if it fails. Settings in
  `/etc/pve/homelab-tools/login-protection/<node>.json`. Status: jails, banned addresses with end time, failed logins
  of the last 24 hours from the journal, warning if the browser's address could be banned. Saving *my addresses*
  re-applies the ignore list on every node that uses it.
- **Login Protection: ban scope** (settings `all_ports`, `forwards`, both off by default): a ban can block every tcp/udp
  port of the host (`nftables[type=allports]`) and/or forwarded traffic of the address (second nftables set in chain
  `f2b-forward` on the `forward` hook of `inet f2b-table`: port forwards/DNAT to guests and routed traffic; bridged
  guests only with br_netfilter, i.e. PVE firewall on). Each variant has its own `actname`; when the actions change
  fail2ban is restarted instead of reloaded (fail2ban 1.1 `reload` leaves the jail without a working action). The
  addresses of the cluster nodes (`PVE::Cluster::get_members`) are always on the ignore list.
- **English user manual** `docs/MANUAL.md` (translation of `docs/HANDBUCH.md`, both are maintained).
- **Docs in the plugin:** `GET plugin-docs?doc=manual|manual-de|test-status` (all users, `proxyto` node) returns the
  markdown of the installed version from `/usr/share/pve-manager/js/homelab/docs/` (copied by `install.sh`; the .deb
  ships `MANUAL.md`, `HANDBUCH.md` and `TESTING-STATUS.md` under `/usr/share/hotte-pve-tools/docs/`). The overview
  opens *User manual* and *Test status* in a window (`PVE.homelab.showDoc`) with a table of contents, English/German
  switch (default from the PVE GUI language) and in-window links, instead of GitHub.

### Security
- An access list is only accepted together with a certificate and *Force SSL* (`proxy-route`, `proxy-pve-route`,
  `proxy-route-access`): basic auth over plain HTTP would send the password in clear text.
- Login Protection (review after 0.12.0-rc1): the fail2ban filter `hotte-pve` was not anchored. A user name (or other
  text pvedaemon logs, e.g. a VM description) containing `... authentication failure; rhost=<ip> user=` let an
  attacker get **any address banned**, including the admin's. The filter is now anchored at the start of the message
  and only the first `rhost=` after the `pvedaemon[pid]:` prefix can match (`<ADDR>`, no DNS, `usedns = no`); checked
  with `fail2ban-regex` against the journal and injection lines.
- Login Protection: *Failed logins* (addresses and tried user names from the journal) need `Sys.Syslog` on the node
  like the system log; without it `recent_failures` is empty and `recent_failures_hidden` is set.
- Login Protection: *Also never ban* refuses networks larger than /8 (IPv4) or /16 (IPv6); stored files with such
  entries are filtered when read.
- Login Protection: `ignoreip` is set in our two jails only, no longer in `[DEFAULT]` (it would have changed every
  other jail the admin runs).

### Fixed
- Reverse Proxy: the entry *none* in the access list selection sent a generated record id (`extModel...`) instead of
  0: *Add Host* then refused a host without SSL and *Access* could not remove a list.
- Reverse Proxy: the worker log of *Create NPMplus LXC* now says that the CT has no root password and no SSH server
  (`pct enter <ctid>`).
- GUI: *Host Backup → Configure* and *Reverse Proxy → Setup → Create / Use existing NPMplus LXC* evaluated
  `Proxmox.UserName` in the class body, i.e. once when the script loaded. After a login from the login screen
  (name still empty) `root@pam` saw them greyed out; after logging in as another user without reloading, the state of
  the previous user stayed. The state is now set in the controller's `init` (found in TESTING 83). The API refused
  non-root users in every case.
- Login Protection, SSH jail: Debian's `[sshd]` sets `journalmatch = _SYSTEMD_UNIT=ssh.service + _COMM=sshd`. With
  OpenSSH 10 failed logins come from `sshd-session` and are only found through the unit `ssh.service`, not if sshd runs
  under another unit (e.g. socket activation). Our jail file now sets
  `journalmatch = _SYSTEMD_UNIT=ssh.service + _COMM=sshd + _COMM=sshd-session` (the default of Debian's
  `filter.d/sshd.conf`). On a standard trixie host the old setting worked too (checked with `fail2ban-regex`).
- Login Protection in a cluster: the "your address could be banned" warning compared the address the *target* node
  saw (with `proxyto` the forwarding node). `GET login-protection` takes `client` (one address; anything else falls
  back to the caller); the GUI passes `client_ip` from `my-addresses` of its own node.
- *My addresses* re-applies the login protection on **every** node that uses them (local directly, others via
  `pvesh`); the message names the nodes, failed ones are listed ("save its settings there again").
- Login Protection: saving, installing and re-applying run under one lock (`/run/lock/hotte-pve-tools-login.lck`);
  the install worker runs `apt-get update` and retries once if the first install fails.
- Reverse Proxy: *Add Host* with access list *none* sent `access_list_id=0`, which the API refused (minimum 1).
- `proxy-forward` with `sources` silently kept an existing 443 forward unrestricted; it now fails with a hint to
  *Port Forwarding → Allowed sources*.
- Address checks (`_nat_saddr_match`, ignore list) end with `\z` instead of `$` (a trailing newline slipped through).
- Create NPMplus LXC: the SSH tunnel hint in the log showed the CT address with prefix (`-L 8081:10.0.0.2/24:81`).

### Changed
- Docs: install instructions in README, HANDBUCH and MANUAL download the `.deb` of the release directly on the host
  (`wget` + `apt install`) instead of naming the 0.10.0 package and GitHub Actions artifacts.
- **Overview page redesigned:** version, update status and beta channel as small badges in one line (details as
  tooltips), *Update* only shown when an update exists, update settings (channel, daily check, usage count, GitHub
  note) in a gear menu, a one-line test-version banner, the tools as clickable tiles (only tabs the user can open), help
  links (manual, test status, report a problem, test feedback, discussions) at the bottom, below them a short note
  what is sent to GitHub with the current settings (daily check, usage count) and a link that opens the gear menu.
- `PVE.homelab.miniMarkdown` renders nested and numbered lists, block quotes, tables, code blocks, heading anchors and
  relative links (resolved against GitHub; images become links, nothing is loaded from other sites; `#anchor` links
  scroll inside the window instead of changing the PVE URL hash). Bold text sets `font-weight` (the PVE theme resets `<b>`).
- Screenshots in README and manuals renewed (new overview, 1:1 NAT/routing in Port Forwarding), new Backup Coverage
  screenshot; README gallery listed Disk Health twice.
- `/0` in an address list is refused with a neutral message ("matches every address").
- root@pam-only endpoints refuse other users and API tokens with **HTTP 403** instead of 500 (`PVE::Exception`);
  `plugin-update` and `plugin-update-channel` use `_require_root_pam` too. `tests/smoke-test.sh` checks the 403.
- CI: new `tests/perl-check.sh` (stubs in `tests/stubs/`): ASCII-only, `perl -T -c` and PVE's method schema check
  against pinned pve-common sources, plus "writing methods are protected" and "every method has permissions".

## [0.11.2] - 2026-12-04

Security fixes from a code audit. Most of them only matter if other PVE users or API tokens than `root@pam` have
privileges such as `Sys.Modify`.

### Security
- **Host Backup settings are root@pam only** (`host-backup-config`, `host-backup-fingerprint`, `host-backup-key`).
  Before, `Sys.Modify` on the node was enough to point the backup at an own PBS with paths like `/etc` and `/root`;
  the root-run backup would then have sent `/etc/shadow`, SSH keys and `/etc/pve/priv/authkey.key` (forges
  `root@pam` tickets) to that server. Running, testing and restoring stay `Sys.Modify` / `Sys.Audit`.
- **`proxy-create-lxc` is root@pam only:** it runs the NPMplus installer from GitHub as root on the host; the
  `installer-ref` parameter could pick any git ref.
- **NPMplus login cannot be redirected:** changing `ctid`/`port` with `proxy-config` is root@pam only, and the
  stored login is deleted whenever the container changes (`_proxy_save_config`), so it is never sent into another CT.
- **`backup-kill` only kills vzdump:** a `upid` must be listed as active vzdump task in `/var/log/pve/tasks/active`
  and its PID must be a vzdump process (`_is_vzdump_argv`). Before, a hand-made UPID with the PID and start time of
  any process (both world-readable) made root send SIGTERM/SIGKILL to it.
- **Guest locks:** removing a lock (`kill` with VMID, `clean-locks`) also needs `VM.Config.Options` on the guest.
- **XSS in Network Storage:** the *Server* and *Share* columns are HTML-encoded.
- **IP Overview / guest-ips** list only guests with `VM.Audit` for the caller; live queries share a time budget
  (60 s / 20 s) and guest output is capped (1 MiB, 64 addresses per NIC).
- **Hung NFS mounts** no longer block a pveproxy worker: `_is_mounted` reads only `/proc/mounts`, `_is_stale` runs
  `timeout -k 1 3 stat` in a child process.
- NPMplus installer temp directory via `File::Temp::tempdir` (random name) instead of `/tmp/homelab-npmplus-<pid>`;
  stricter `acme-email` pattern.
- Community Scripts logos only via https from cdn.jsdelivr.net, raw/avatars.githubusercontent.com and github.com.
- CI: workflow is read-only by default, only the new `release` job (tags) gets `contents: write`; actions pinned to
  commit SHAs; checkout without persisted credentials.

### Fixed
- `storage-*`, `backup-*`, `single-node-*` and `firewall-overview` now run on the selected node (`proxyto`).
  Before, in a cluster they acted on the node that served the GUI (e.g. *Disable HA* on the wrong node).
- Backup Tasks: the *Task ID* column shows node and task ID (HTML-encoded).
- Plugin update: the task no longer ends with `received interrupt`. The worker runs `apt-get` with
  `HOTTE_DEFER_RESTART=1` (`install.sh` then skips the restart in `postinst`), copies the log, and schedules the restart
  of `pvedaemon`/`pveproxy` with a transient timer 5 s later (`hotte-pve-tools-restart-*`), so the task ends with OK.
  Takes effect for updates started from 0.11.2 on (the running old worker still does the update to 0.11.2).

### Changed
- GUI: *Host Backup → Configure / Export key* and *Reverse Proxy → Setup → Create / Use existing NPMplus LXC* are
  disabled for users other than root@pam.
- `tests/smoke-test.sh`: checks that `host-backup-key` refuses an API token.

## [0.11.1] - 2026-12-04

### Added
- **Daily update check in the background:** `install.sh` installs `hotte-pve-tools-update-check.{service,timer}`
  (`OnCalendar=daily`, `RandomizedDelaySec=6h`, `Persistent=true`), which runs
  `pvesh get /nodes/localhost/homelab-tools/plugin-update --background 1`; uninstall removes it. With `background=1`
  the cache TTL is 20 h (the timer fires at a random time) and GitHub is not contacted when `auto_check` is off.
  Before, the check (and the usage count) only ran when someone opened the overview page. New setting `auto_check` in
  `update-channel.json` (missing = on), `POST plugin-update-channel auto_check=0|1` (root@pam), returned by
  `GET plugin-update`; switch *Check for updates daily in the background* on the overview page.
- **Notice about the connection to GitHub** on the overview page and in README/HANDBUCH: GitHub sees the host's IP
  address and the time; the author only gets the public download counts per release.

## [0.11.0] - 2026-12-04

### Added
- **Anonymous usage count (opt-out):** every release carries a 1-byte asset `ping` (workflow). The automatic daily
  update check (not *Check now*, not the update task) downloads `ping` of the installed version's release
  (`v1.2.3-rc1` for package `1.2.3~rc1`), falling back to `releases/latest/download/ping`; curl with the plugin's
  User-Agent and the Datacenter proxy, 5 s timeout, errors ignored. No ID, host name or configuration is sent.
  Switch *Count this installation* on the overview page = `usage_ping` in `update-channel.json` (cluster-wide, missing =
  on), set via `POST plugin-update-channel usage_ping=0|1` (root@pam; `channel` is optional now, the file is
  rewritten from known keys under the cluster lock). `GET plugin-update` returns `usage_ping`. `tools/usage.sh` shows
  the download counts per release (optionally the change since the last run). Asset added to v0.10.1 by hand.
- **Port forwards outside the plugin are detected** (read only): DNAT rules of iptables (legacy and nft backend, e.g.
  `post-up iptables -t nat` lines in `/etc/network/interfaces`) and of other nftables tables. *Port Forwarding* lists
  them in an own table; adding a forward that overlaps one (interface, protocol, port) shows a warning in the preview
  and needs a confirmation (API: error unless `ignore_external=1`), as only one of the rules takes effect. Same for
  *Port forward 80/443* of the Reverse Proxy tab (status card and preview). `nat-status` returns `external[]`.
- **Update channel** on the overview page: *Stable* (default) or *Beta (pre-releases)*. Beta offers pre-releases
  (`v1.2.0-rc1`) as 1-click updates for testing; cluster-wide, root@pam only (`POST plugin-update-channel`).
  `GET plugin-update` returns `channel` and `prerelease`.
- **Release notes in the plugin and on GitHub:** new plain-language changelog `WHATS-NEW.md` next to this file.
  `packaging/release-notes.sh <version>` builds the release text from both (sections *What's new* and *Technical
  changes*); the workflow uses it for every release (before: only "See CHANGELOG.md"; releases v0.10.0, v0.10.1-rc1
  and v0.10.1 were updated). `GET plugin-update` returns it as `notes`; the overview page has a *What's new* button
  with both parts in tabs (markdown rendered after HTML-escaping, only https links). The .deb contains `WHATS-NEW.md`.

### Changed
- Community Scripts: *Copy command* and *Open Shell* show the command selected in a window with how to paste it in
  the xterm.js shell (right-click → Paste, Shift+Insert, Ctrl+Shift+V; Ctrl+V usually does not paste there).
  *Open Shell* copies the command as well. Manual Ctrl+C works if the browser or an extension blocks copying.

### Fixed
- Pre-release versions compare numerically (`rc10` > `rc9`, `alpha` < `beta` < `rc`).
- Plugin update: the download directory `/var/tmp/hotte-pve-tools-update-*` stayed behind, because the package's
  restart of pvedaemon kills the update task before it cleans up. The apt unit now removes it (`ExecStopPost`).
- Plugin update: the task log says beforehand that the task usually ends with "received interrupt" while the
  installation still finishes (handbook updated).

---

## [0.10.1] - 2026-12-04

Tested on the test host as pre-release v0.10.1-rc1 (smoke test, Safe Apply test).

### Changed
- The repository is public now (history rewritten to the GitHub noreply address, test host details removed,
  release v0.10.0 rebuilt). The plugin update check reaches GitHub Releases; docs no longer mention the private repo.

### Added
- **Plugin update verifies a SHA-256 checksum:** releases carry a `SHA256SUMS` asset (built by the workflow); the
  update downloads it, compares the checksum of the `.deb` and installs nothing on a mismatch, a missing entry or a
  release without `SHA256SUMS`. `GET plugin-update` returns `sums_url`.
- README and user manual: alpha notice, note on AI-assisted development and a disclaimer of warranty and
  liability (AGPL-3.0 sections 15/16; liability for intent, gross negligence and mandatory law unaffected).
- `tests/safe-apply-test.sh`: automatic Safe Apply test over the HTTPS API (taint mode) with harmless changes only
  (port forward 18080, lockdown with a documentation network while the datacenter firewall is off, bridge `vmbr99`).
- **Pre-releases:** tags `v<version>-rcN` (also `-betaN`/`-alphaN`) build a package `<version>~rcN` and are published
  as GitHub pre-releases, which the plugin update check does not offer. The workflow refuses tags that do not match
  `PLUGIN_VERSION`. `build-deb.sh` takes `PRERELEASE=rcN`.

### Fixed
- `tests/safe-apply-test.sh` no longer fails when reverted snapshots of an earlier run are still present.
- Safe Apply: rollback IDs could repeat, because pvedaemon workers are forked from one parent and inherit its `rand()`
  seed. The ID suffix now comes from `/dev/urandom`.

---

## [0.10.0] - 2026-12-03

Not yet fully tested on a real host (see `docs/TESTING.md`).

### Added
- **Plugin update check and 1-click update** (Overview page *Hotte Lab Tools*): shows the installed version and asks
  the GitHub Releases of `Hotte512/hotte-pve-tools` for the latest release (cached 24 h in
  `/var/cache/hotte-pve-tools/update.json`, *Check now* forces a refresh). Badge: green "Up to date", orange
  "Update x.y.z available" (with link to the release notes), grey "Check not possible (repository not reachable)"
  - the grey state is normal while the repository is private (HTTP 404/403) and never shows an error popup.
  *Update* (root@pam only) downloads the `.deb` asset in a worker task, verifies package name, version and
  architecture with `dpkg-deb -f` and installs it with `apt-get install -y` (non-interactive). Only works for the
  .deb installation (not `install.sh`); applies to the selected node only. New endpoints `GET/POST plugin-update`,
  task type `homelabupdate`. Honors the Datacenter `http_proxy` setting. `apt-get` runs in its own transient
  systemd unit (output via the journal, shown in the task log), so the pvedaemon restart of the package cannot abort it.
- **Reverse Proxy: choose the network of the NPMplus LXC.** The *Create NPMplus LXC* dialog has a *Network* choice:
  **private only** (default; static IP on a NAT bridge without physical ports, pre-selected and pre-filled with the
  next free address, gateway = bridge address), **LAN only** (bridge with the default route, DHCP or static) or
  **both** (LAN NIC `eth0` for the installer, then the private NIC `eth1` is added with `pct set -net1` after the
  installer finished). Private-only needs a masquerade rule for the subnet (the installer downloads from the
  internet), otherwise the dialog is blocked with a hint to create it in Port Forwarding / Network Wizard.
  A warning appears for `dhcp` on a bridge without ports (the installer would wait 120 s and fail).
  API: `proxy-create-lxc` got `network`, `private_bridge`, `private_ip` (old parameters unchanged, default
  `network=lan`); new `GET proxy-network` (bridges, private/LAN role, masquerade state, free IP suggestion).
- **Reverse Proxy: one-click "Port forward 80/443".** New endpoint `POST proxy-forward` (+ toolbar button with
  confirmation) forwards tcp 80+443 of the default-route interface to the NPMplus CT (its private IP if it has one)
  and enables hairpin NAT, in one NAT apply. Existing 80/443 forwards that point elsewhere are reported as a conflict
  and only replaced with `replace=1` (the GUI lists them in the confirmation). Port 81 is never forwarded.
- `proxy-status`: `ip` is the best address for forwarding (private IP if present), plus `lan_ip`, `private_ip`,
  `private_bridge` and `forward` (`active` / `missing` / `conflict`); the status cards show the forward state.
  *Open NPMplus* uses the LAN IP; for a private-only CT it explains the SSH tunnel to the admin UI.
- **Port Forwarding:** the *Add port forward* dialog has a guest picker (ID, name, type) and an address picker
  (prefers addresses on private bridges, not the uplink); the choice fills *Guest IP*, which stays editable.
- New endpoint `GET guest-ips` (guests with their IPv4 addresses, optional `bridge` filter).
- **Safety net against locking yourself out (automatic rollback).** The Network Wizard, the firewall *Lockdown* and
  port forwards on the uplink (interface with the default route) show a preview, ask a second time and are applied
  with a 60-second countdown "Keep these changes?". Without a click on *Keep changes* the host restores the previous
  configuration by itself (snapshot in `/var/lib/pve-homelab-tools/rollback/<id>/`, transient systemd timer outside
  pvedaemon/pveproxy) – also when the browser lost the connection. *Revert now* restores immediately. A pending
  change is shown again when the tab is reopened.
- New endpoints `GET safe-pending`, `POST safe-begin`, `POST safe-arm`, `POST safe-confirm`, `POST safe-revert`.
- **Community Scripts** tab: searchable catalog of the community-scripts/ProxmoxVE project (~870 scripts for LXC, VMs,
  add-ons and PVE tools) with filters (search, type, category), details (description, notes, default login, port,
  resources, links) and the install command as shown on the project website, with variants (default/Alpine).
  **Nothing is run by the plugin:** *Copy command* and *Open Shell* (node shell, needs `Sys.Console`) - you review
  the script and paste the command yourself. Prominent warning: third-party scripts run as root on the host.
  Backend `GET community-scripts` (protected, `Sys.Audit`): metadata from the public API `db.community-scripts.org`,
  cached 24 h in `/var/cache/hotte-pve-tools/community-scripts.json`, stale cache on errors, tolerant parser,
  uses the Datacenter `http_proxy`.
  Not affiliated with the community-scripts project (MIT licensed catalog data).
- **Screenshots** of every tab in `docs/screenshots/`, shown in the README and in the user manual (`docs/HANDBUCH.md`).

### Changed
- `proxy-create-lxc` now runs on the node selected in the GUI (`proxyto => node`) instead of the node that happened
  to answer the request.
- **IP Overview:** shows the address that is actually in use. The *Configured* column reads `dhcp -> 10.0.0.42/24`
  when the config says dhcp/auto/empty; new fields `live_status` (`agent`, `agent-off`, `agent-error`, `lxc`,
  `stopped`), `live_error` and `effective_ip` per row. The *Live* column explains why nothing is shown (agent
  disabled in the VM options, agent not reachable with the reason, CT address lookup failed).
- **IP Overview:** CT addresses are now assigned to the right interface by MAC (read from the CT network namespace
  with `nsenter ... ip -j addr`; before, all addresses landed on the first NIC). Errors are reported per row instead
  of being swallowed.
- `POST nat-forward`: parameters `preview` (dry run, returns the nftables rules), `force`, `rollback`.
- `POST firewall-preset`: parameters `preview`, `force`, `rollback`.
- **Network Wizard:** preview of the pending `/etc/network/interfaces` diff and of the NAT rules before applying
  (*Cancel* discards the pending change); refuses a network that overlaps an existing interface; warns if the
  network is not private (RFC 1918).
- **Firewall Lockdown** is refused if the IP address of the requesting browser is not inside the new management
  network (override with `force`); the GUI shows the resulting `cluster.fw` lines and your IP and requires typing
  `LOCKDOWN`.
- **Port forwards on the uplink** for the management ports of the host (TCP 22, 8006, 3128, 5900-5999,
  60000-60050; also when a range covers them) are refused unless `force` is set.
- Network Wizard waits for the network reload task itself instead of opening the task viewer.
- `install.sh uninstall` cancels pending automatic rollbacks (the changes stay applied), `status` lists them.
- `tests/smoke-test.sh` calls every GET endpoint additionally through `https://127.0.0.1:8006` (daemon, taint mode)
  with a temporary API token and compares the result with `pvesh`; `--no-https` skips it.

### Fixed
- **Single Node showed garbled characters instead of a dash** in the recommendations: `HomelabTools.pm` has no `use utf8`,
  so non-ASCII literals were sent as double-encoded UTF-8. The module is now plain ASCII.
- `install.sh` no longer warns "run this installer again after pve-manager updates" when it runs from the .deb
  `postinst` (dpkg reports the package as half-configured at that point).
- **Backup Tasks - Force Kill left temp files behind:** vzdump writes `vzdump-<type>-<vmid>-<timestamp>.tmp`
  (a directory) and partial `.dat` archives (`.vma.dat`/`.tar.dat` when compressed) into the *dump directory of the target storage* (or `--tmpdir`, or
  `/var/tmp/vzdumptmp<pid>_<vmid>`), not only `/var/tmp`, and the old cleanup ignored multi-guest jobs (no VMID in the
  UPID). Force Kill now reads storage/`--dumpdir`/`--tmpdir`/guest list from the process command line, the
  "starting new backup job" line of the task log and `/etc/vzdump.conf` *before* killing, resolves the storage to its
  backup directory (directory storages; PBS only has the local tmpdir) and removes only those exact temp
  entries of the job's guests (all guests for `--all`) that were modified after the task started - never final
  archives or logs. The API returns `cleaned_files`, the GUI lists them. With `--all` nothing is removed while another
  backup is running (modification time alone would be ambiguous).
- **Reverse Proxy showed the NPMplus LXC as "Stopped"** although it was running. `pvedaemon` runs Perl in taint
  mode; the CT ID read from the config file was passed to `pct` unchecked and the call failed silently.
- **Taint-mode audit of the whole backend** (the daemons run `perl -T`, `pvesh` does not and hid all of this):
  - All command arguments now go through a central `run_command` wrapper that untaints values read from files
    (strict character allow-list, dies with a clear message otherwise). Affects Host Backup (paths, excludes,
    namespace, schedule), NPMplus and the IPv6 `sysctl` call of Port Forwarding.
  - Backup Tasks: PIDs read from `/proc` and the temp files in `/var/tmp` are untainted before `kill`/`unlink`
    (stop/force-kill would have failed in the GUI).
  - Port Forwarding: the IPv6 uplink name from the config is validated before it reaches `sysctl`.
- **No more silent failures in Reverse Proxy:** `proxy-status` returns an `error` field (shown in the status area of the
  tab) and logs the reason to the journal when `pct status`, the IP lookup or the NPMplus health check fail.
- **Network Storage:** called the non-existing `PVE::Storage::storage_path()`, so NFS/CIFS storages could not be
  listed or reconnected. The mount point now comes from the storage config (`path`, default `/mnt/pve/<id>`).
- **IP Overview:** containers always showed as stopped without live IPs (`lxc-info -H` keeps its `State:`/`IP:` labels).
- NPMplus IP in `proxy-status`: eth0, otherwise the first global IPv4 address of the container.

## [0.9.0] - 2026-12-02

Not yet tested on a real host (see `docs/TESTING.md`, items 27-38).

### Added
- **Debian package** `hotte-pve-tools_<version>_all.deb` (`build-deb.sh`, built by the GitHub workflow on every push,
  attached to releases for `v*` tags). Installs via `apt install ./hotte-pve-tools_*.deb`; a dpkg file trigger on
  `index.html.tpl` and `Nodes.pm` re-applies the patches automatically after pve-manager updates. The manual
  `install.sh` keeps working.
- **Reverse Proxy: Proxmox VE route.** Creates the NPMplus proxy host for the web UI of the node (port 8006) with
  ACME pass-through (NPMplus · Hotte), sets the domain in the node's ACME settings and orders the node certificate.
- **Network Wizard** tab: private NAT network for hosted servers (e.g. Hetzner) in one step: new bridge
  without ports (IPv4, optional IPv6), network reload, masquerading, hairpin NAT, IPv6 forwarding.
- **Port Forwarding:** *Options* for hairpin NAT (guests reach port forwards via the public IP) and IPv6 forwarding
  (`accept_ra=2` on the uplink).
- **Host Backup:** notification after a run through *Datacenter → Notifications* (on failure/always/never).
- **Menu:** all tools are grouped under one entry *Hotte Lab Tools* with an overview page.

### Changed
- Installer: `repatch` command (used by the package), no prompts with `NONINTERACTIVE=1`, installs the notification
  templates to `/usr/share/pve-manager/templates/default/`.

## [0.8.0] - 2026-11-29

Not yet tested on a real host (see `docs/TESTING.md`, items 7a/7b and 15-26).

### Added
- **Host Backup** tab: backs up host paths with `proxmox-backup-client` (backup type `host`) to a Proxmox Backup
  Server. Suggested paths (`/etc` incl. `/etc/network/interfaces`, `/etc/pve`, `/root`, `/var/spool/cron`,
  `/usr/local`, ...) plus free paths and exclude patterns; each path is its own `.pxar` archive. Schedule via a
  systemd timer managed by the plugin (runs as PVE task through `pvesh`), optional retention (prune), optional
  client-side encryption with key export (incl. paper key), connection test, fingerprint helper, snapshot list and
  restore of single archives into `/root/host-backup-restore/`. Password/token secret stored root-only.
- **Port Forwarding** tab: DNAT port forwards (TCP/UDP/both, port ranges) and masquerading in an own nftables table
  `ip pve_homelab_nat`, checked with `nft -c` before loading, persistent via `pve-homelab-nat.service`. Presets:
  Web, SSH 2222→22, WireGuard, Plex, Minecraft.
- **IP Overview** tab: configured and live IPs (guest agent / lxc-info) of all guests, bridge/VLAN/MAC, host
  addresses, duplicate detection.
- **Disk Health** tab: SMART summary (health, temperature, power-on hours, wearout, sector/media errors) without
  waking sleeping disks, ZFS pool health and last scrub.
- **Certificates** tab: expiry of the PVE certificates of all cluster nodes, the cluster CA and NPMplus certificates.
- **Simple Firewall:** presets for all nodes (`cluster.fw`) or only the selected node (`host.fw`), optional source
  (IP/CIDR/+ipset), new presets *Cluster network*, *Backup Server*, *Ping*, *WireGuard*, list of applied presets
  and **removal** of a preset (`DELETE firewall-preset`).
- Tabs are only shown to users with the needed privilege (GuiCap, `Sys.Audit` / `Datastore.Audit`).
- Task descriptions for the plugin's worker tasks in the PVE task list.

### Fixed
- **Firewall "Lockdown" did nothing** (only added ACCEPT 8006). It now sets the alias `local_network` to the given
  management network (PVE allows 8006/22/3128/VNC/migration only from there) and the input policy to DROP; removal
  restores the previous policy. A user-defined `local_network` is never overwritten.
- Host firewall was shown as disabled when `host.fw` existed without an `enable` line (PVE default is enabled).
- `proxy-status`, `proxy-routes`, `proxy-access-lists` were not `protected`: pveproxy runs them as www-data, where
  `pct` and `/etc/pve/priv` are not usable.
- **Reverse Proxy in a cluster:** all proxy endpoints are forwarded to the node that runs the NPMplus CT
  (`proxyto_callback`), so the tab works on every node; status shows that node. `proxy-config` accepts a CT on
  any node.
- Installer: uninstall disables the host backup timer (calls the plugin API), install re-enables it; warns that
  port forwards stay active.

## [0.7.0] - 2026-11-27

### Changed
- **Reverse Proxy now uses NPMplus · Hotte instead of Caddy.** The tab can create an LXC with the
  installer of github.com/Hotte512/NPMplus (`install/proxmox.sh`, non-interactive, pinned commit,
  runs as PVE task) or use an existing NPMplus container. Proxy hosts are listed, added
  (Let's Encrypt, force HTTPS, access list) and deleted through the NPMplus API.
- The NPMplus login is stored root-only in `/etc/pve/priv/homelab-tools/` and never sent to the
  browser; API calls run inside the container (`pct exec`), so the admin port need not be open.
- New endpoints `proxy-config` and `proxy-access-lists`.
- Project renamed to **Hotte Lab Tools for Proxmox VE** (`hotte-pve-tools`); internal paths and API stay the same.
- New German user manual `docs/HANDBUCH.md` (installation from Windows, usage of all tabs, cluster notes).

### Removed
- Caddy support: `proxy-deploy`, Caddyfile generation, basic auth/IP whitelist/DNS challenge per route.
  An old Caddy container and `/etc/pve/homelab-tools/proxy-routes.json` are left untouched but no longer used.

## [0.6.0] - 2026-11-27

Compatibility and bug-fix release, checked against the pve-manager 9.3.1 sources.
Not yet tested on a real host (see `docs/TESTING.md`).

### Fixed
- **GUI: tabs broke the node view.** The overrides pushed to `me.items` after
  `callParent()`, where `PVE.panel.Config` has already deleted it (TypeError).
  Tabs are now registered via `insertNodes()` through the shared helper
  `PVE.homelab.addNodeTab()` in `www/00-HomelabCommon.js`; the last selected tab is restored.
- **API was registered in the wrong package.** `install.sh` appended the subclass to
  `PVE::API2::Nodes` (`/nodes/homelab-tools`) instead of `PVE::API2::Nodes::Nodeinfo`
  (`/nodes/{node}/homelab-tools`). It is now inserted at the end of the Nodeinfo package,
  and the installer verifies that the patched `Nodes.pm` loads (rolls back otherwise).
- Installer restarts `pvedaemon` too (protected API calls run there), rebuilds the
  `<script>` block on every run (new modules, cache-busting `?ver=`), and uninstall
  removes only the marked blocks instead of restoring possibly outdated backups.
  `--uninstall` and `status` are accepted.
- **Reverse Proxy:** removed `admin off` (broke `systemctl reload caddy`); DNS challenge
  checks that the caddy-dns module is installed and explains `caddy add-package`;
  provider list reduced to providers with `dns <provider> <token>` syntax;
  new Caddyfile is validated as `Caddyfile.new` before it replaces the running one;
  `basicauth` → `basic_auth`; strict validation of all values written into the Caddyfile.
- **Reverse Proxy:** basic-auth password is bcrypt-hashed on save (via stdin, not argv);
  `proxy-routes` no longer returns secrets; route file writes use a cluster lock.
- **Reverse Proxy:** `proxy-create-lxc` runs as PVE worker task (returns UPID, GUI shows
  the task log) instead of timing out in the browser; prefers Debian 13 template
  (fallback 12), runs `pveam update`, waits for network, sets the root password via
  `chpasswd` on stdin.
- **Backup Force Stop:** finished tasks from `/var/log/pve/tasks/active` were listed as
  stuck and UPIDs carried a trailing " 0". "Force Kill" without VMID killed *every*
  process with "vzdump" in its command line. Now only the verified task worker or
  vzdump processes of exactly that VMID are killed; QEMU backup jobs get `backup-cancel`.
- **Backup Force Stop:** orphan detection looked for `pve-backup-*.lock` files that PVE
  does not create; it now reports guests with a stale `lock: backup` and removes it with
  `qm unlock`/`pct unlock` instead of editing the config file directly.
- **Simple Firewall:** `cluster.fw` is changed under the PVE firewall cluster lock;
  duplicate detection per exact rule line; backend detection no longer reports nftables
  just because `proxmox-firewall.service` is running.
- **GUI:** Font Awesome 5 icon names replaced by FA 4.7 names used by PVE; auto-refresh
  tasks stop when the panel is destroyed and pause while hidden; grid button states
  no longer depend on `sm.view`; DOM lookups are scoped to the panel.

### Removed
- Single Node warning "suppressor": it patched a non-existent
  `PVE.dc.Health.prototype.updateHealth` and called the API before login.

---

## [0.5.0] - 2026-02-28

### Added
- **Reverse Proxy Manager** module (#4)
  - New "Reverse Proxy" tab in node view
  - **One-click LXC creation**: Creates a Debian 12 minimal LXC with Caddy pre-installed
    - Auto-downloads Debian template if missing
    - Configurable: CTID, storage, bridge, IP, gateway, password
    - Unprivileged container with nesting, 256MB RAM, 2GB disk
    - Caddy installed from official APT repository
  - **Route management GUI**: Add/delete proxy routes with full options
    - Domain → upstream mapping with auto-SSL (Let's Encrypt)
    - **WebSocket support**: Optional per-route, adds Upgrade/Connection headers
    - **Basic Auth**: user:password per route, bcrypt hashed inside LXC via `caddy hash-password`
    - **IP Whitelist**: CIDR-based allowlist per route (blocks with 403)
    - **Wildcard certificates**: DNS challenge support (Cloudflare, Route53, Hetzner, DuckDNS, etc.)
  - **Deploy workflow**: Generate Caddyfile → `pct push` → `caddy validate` → `systemctl reload`
  - Routes stored in `/etc/pve/homelab-tools/proxy-routes.json` (cluster-synced)
  - CTID stored in `/etc/pve/homelab-tools/proxy-ctid`
- API endpoints:
  - `GET /nodes/{node}/homelab-tools/proxy-status` — LXC + Caddy running status
  - `GET /nodes/{node}/homelab-tools/proxy-routes` — list configured routes
  - `POST /nodes/{node}/homelab-tools/proxy-route` — add a route
  - `DELETE /nodes/{node}/homelab-tools/proxy-route` — delete a route
  - `POST /nodes/{node}/homelab-tools/proxy-deploy` — generate, validate, reload Caddyfile
  - `POST /nodes/{node}/homelab-tools/proxy-create-lxc` — create Caddy LXC container

---

## [0.4.0] - 2026-02-28

### Added
- **Simple Firewall** module (#12)
  - New "Simple Firewall" tab in node view
  - Dashboard with Datacenter/Host firewall status and backend detection (iptables vs nftables)
  - Warning banner when datacenter firewall is disabled (common lockout mistake)
  - **8 one-click presets**: Web Server, SSH, Mail Server, DNS, Database, Monitoring, PVE Access, Lockdown
  - Presets add tagged rules to `/etc/pve/firewall/cluster.fw` with duplicate detection
  - All preset rules tagged with `homelab-preset:<id>` for easy identification and removal
  - **Guest firewall overview**: lists all VMs/CTs with firewall status, rule count, inbound policy
  - Scans `/etc/pve/qemu-server/*.conf` and `/etc/pve/lxc/*.conf` for firewall-enabled interfaces
  - Parses `/etc/pve/firewall/<vmid>.fw` for rule counts and policy_in settings
- API endpoints:
  - `GET /nodes/{node}/homelab-tools/firewall-overview` — DC/host status, backend, guest firewall states
  - `POST /nodes/{node}/homelab-tools/firewall-preset` — apply preset rules (`preset`: webserver, ssh, mail, dns, database, monitoring, pveaccess, lockdown)

---

## [0.3.0] - 2026-02-28

### Added
- **Single Node Mode** module (#11)
  - New "Single Node" tab in node view
  - Auto-detects single-node vs cluster setup via `pvecm status`
  - Shows cluster service status with recommendations (corosync, pve-ha-crm, pve-ha-lrm, pve-firewall, spiceproxy)
  - Color-coded recommendations: "disable" (orange), "keep" (green), "optional" (gray)
  - Contextual tips for single-node and 2-node cluster setups
  - Quorum status display for clustered nodes (expected/total votes, quorate status)
  - **Disable HA Services** button: stops and disables pve-ha-crm + pve-ha-lrm
  - **Enable HA Services** button: re-enables for cluster join
  - GUI warning suppression: auto-detects single-node and dims irrelevant HA/quorum warnings
- API endpoints:
  - `GET /nodes/{node}/homelab-tools/single-node-status` — node/cluster status + service recommendations
  - `POST /nodes/{node}/homelab-tools/single-node-apply` — disable/enable HA services

---

## [0.2.0] - 2026-02-28

### Added
- **Backup Force Stop** module (#6)
  - New "Backup Tasks" tab in node view
  - Lists all running vzdump tasks with real-time status
  - Detects stuck backups (running >1h or zombie process)
  - Detects orphan lock files (lock exists but process is gone)
  - **Stop Task** button: graceful SIGTERM with 10s wait
  - **Force Kill** button: SIGKILL + kill child processes (tar, zstd, etc.) + lock cleanup
  - **Clean Locks** button: remove orphan lock files without killing processes
  - Automatic guest config unlock (removes `lock: backup` from VM/CT config)
  - Cleanup of vzdump temporary files (`.tmp`, `.dat`, `.log.tmp`)
  - Color-coded runtime display (green <10m, orange >10m, red >1h)
  - Auto-refresh every 10 seconds
  - Confirmation dialog for force-kill operations
- API endpoints:
  - `GET /nodes/{node}/homelab-tools/backup-status` — list active/stuck tasks + orphan locks
  - `POST /nodes/{node}/homelab-tools/backup-kill` — stop/kill/clean-locks actions

### Changed
- `HomelabTools.pm` refactored: shared helper functions, cleaner code structure
- `metadata.json` updated: backup-kill module marked as enabled
- `install.sh` version bumped to 0.2.0

---

## [0.1.0] - 2026-02-28

### Added
- Initial release
- **Storage Reconnect** module (#7)
  - New "Network Storage" tab in node view
  - Lists all NFS/CIFS storages with live mount status
  - Status indicators: Connected (green), Stale (orange), Disconnected (red)
  - **Reconnect** button: safe unmount + PVE activate_storage remount
  - **Force Reconnect** button: lazy unmount for stale/hung mounts
  - Safety check: warns if storage has active backup tasks
  - Auto-refresh every 30 seconds
- API endpoints:
  - `GET /nodes/{node}/homelab-tools/storage-status` — mount status of all NFS/CIFS storages
  - `POST /nodes/{node}/homelab-tools/storage-reconnect` — reconnect a storage
- Plugin infrastructure:
  - `install.sh` with install/uninstall commands
  - `.distrib` backup system for all modified PVE files
  - Automatic `index.html.tpl` patching for JS loading
  - Automatic `Nodes.pm` patching for API registration
  - PVE 9.x compatibility checks
  - Clean rollback on uninstall
