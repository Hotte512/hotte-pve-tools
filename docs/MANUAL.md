# User manual — Hotte Lab Tools for Proxmox VE

*Deutsche Fassung: [HANDBUCH.md](HANDBUCH.md)*

User manual for the plugin (as of **v0.14.0**, Proxmox VE 9.x).
Technical details: `README.md`, `docs/API.md`; test procedure: `docs/TESTING.md`.

> **Alpha version.** So far only checked on one test host. Install it on a test host first, make a backup/snapshot
> beforehand, and keep console access ready (IPMI, KVM, the provider's rescue console) when you change the firewall,
> network or port forwards.
>
> **AI notice.** Code and documentation were created largely with the help of AI (Claude by Anthropic) and were
> reviewed and tested by the maintainer. Errors are still possible.
>
> **Disclaimer.** The plugin is a free, private community project with no commercial interest, no paid support and
> no service contract. Use at your own risk, without warranty (AGPL-3.0, sections 15 and 16). To the extent
> permitted by law, the authors are not liable for damage caused by its use, in particular data loss, outages,
> lost network access to the host, or damage caused by third-party software installed through it (NPMplus, Community
> Scripts). Liability for intent and gross negligence, as well as mandatory statutory liability, remain unaffected.

---

## 1. Installation

### 1.1 Requirements

- Proxmox VE 9.x (checked against 9.3.1), `root` access via SSH
- On Windows: PowerShell (includes `ssh`/`scp`) or WinSCP + PuTTY

### 1.2 Recommended: install as a package (.deb)

The package survives PVE updates: when an update of `pve-manager` replaces the patched files, the package
re-applies the patches automatically.

The easiest way is directly on the host (shell as `root`, e.g. *Node → Shell*). The version number is shown at the
latest release under https://github.com/Hotte512/hotte-pve-tools/releases/latest:

```bash
cd /tmp
wget https://github.com/Hotte512/hotte-pve-tools/releases/download/v0.13.0/hotte-pve-tools_0.13.0_all.deb
apt install ./hotte-pve-tools_0.13.0_all.deb
```

If the host cannot reach GitHub: download the `.deb` in your browser from *Releases*, copy it to the host and
install it there:

```powershell
scp hotte-pve-tools_0.13.0_all.deb root@192.168.1.10:/tmp/
```
```bash
apt install /tmp/hotte-pve-tools_0.13.0_all.deb
```

In the web shell of PVE the connection ends when the services restart. That is expected, the installation still finishes;
reload the page afterwards. SSH stays connected.

Why `/tmp` and not `/root`: apt reads local packages as the user `_apt`, which cannot read `/root`. From `/root`
the installation still works; apt only shows the notice *Download is performed unsandboxed as root*, which you can
ignore.

Or build it yourself: `./build-deb.sh` in the plugin folder on a Debian/PVE system; the file is then in `dist/`.

The package runs the same installer as below (with all checks). Update: *Update* on the overview page (root@pam
only), or install the new `.deb` the same way.
Remove: `apt remove hotte-pve-tools` (settings are kept, see 1.7).

Sections 1.3 to 1.4 describe the way without the package.

### 1.3 Without the package: copy the plugin folder to the host

**PowerShell** (replace the example IP with the one of your test host):

```powershell
scp -r C:\Pfad\zu\hotte-pve-tools root@192.168.1.10:/root/hotte-pve-tools
```

If `/root/hotte-pve-tools` already exists (update), delete it on the host first:
`rm -rf /root/hotte-pve-tools` – otherwise the folder ends up as a subfolder inside it.

**WinSCP:** connection "SCP" or "SFTP", user `root`, drag the plugin folder to `/root/` and rename it there to
`hotte-pve-tools`.

### 1.4 Without the package: install

```bash
ssh root@192.168.1.10
cd /root/hotte-pve-tools
pveversion                  # expected: pve-manager/9.x
bash install.sh install
bash install.sh status      # shows whether both patches are active
```

Before installing, the installer checks that the Perl module compiles and that the patched PVE API loads. If not, it
undoes the change and stops. At the end it restarts `pvedaemon` and `pveproxy` (running GUI sessions
stay open).

Then reload the PVE web interface in the browser with **Ctrl+Shift+R**.

> Error message `$'\r': command not found`? Then the files were saved on Windows with Windows line endings.
> Fix it on the host: `sed -i 's/\r$//' install.sh tests/*.sh`

### 1.5 Check

```bash
bash tests/smoke-test.sh    # all lines should be [PASS]
```

### 1.6 After a PVE update

- **With the package:** nothing to do, the patches are re-applied automatically (the update log shows
  "Re-applying Hotte Lab Tools patches"). Then reload the web interface with Ctrl+Shift+R.
- **Without the package:** updates of `pve-manager` overwrite the patched files, and the *Hotte Lab Tools* menu
  disappears. Simply run `bash install.sh install` again.

### 1.7 Uninstall

```bash
apt remove hotte-pve-tools      # with the package
bash install.sh uninstall       # without the package
```

Removes the plugin blocks from the PVE files and removes the plugin files. Saved settings in
`/etc/pve/homelab-tools/` and `/etc/pve/priv/homelab-tools/` as well as firewall rules are kept,
and so is an NPMplus container you created.

- The **host backup** schedule is paused when you uninstall and switched on again at the next installation.
- **Port forwards** stay active, they do not need the plugin. To switch them off:
  `systemctl disable --now pve-homelab-nat.service`.
- If a change is currently waiting for *Keep changes* (automatic revert, see 2.1), the countdown is
  cancelled – the change then stays in place.

---

## 2. Usage

All functions are in the menu of a node (*Datacenter → node*) under the entry **Hotte Lab Tools** at the end
of the list. The entry itself shows an overview with version and update status; the individual tools are below it.
Entries only appear for users with matching permissions (*Sys.Audit* on the node, for *Network Storage*
*Datastore.Audit*). Making changes needs *Sys.Modify*. `root@pam` sees everything.

**Only for `root@pam`** (since 0.11.2), because these actions practically give root rights on the host: setting up
host backup and exporting the key, creating or selecting the NPMplus container, plugin update and update settings.
For other users and for API tokens these buttons are greyed out or the calls are rejected.

### 2.1 Protection against lock-out (automatic revert)

Three actions can cut the connection to the host: the **Network Wizard**, **Lockdown** in *Simple Firewall* and
**port forwards on the uplink** (the interface with the default route, usually `vmbr0`). For these:

1. **Preview:** Before applying, a window shows exactly what changes (network diff, nftables rules,
   firewall lines). *Cancel* discards everything.
2. **Second confirmation:** a confirmation prompt, or for Lockdown you type the word `LOCKDOWN`.
3. **60-second countdown "Keep these changes?":** After applying, a countdown runs. If the page still
   works, click **Keep changes**. Without a click, the host restores the previous configuration **by itself**
   after 60 seconds – even if the browser has lost the connection. **Revert now** reverts
   immediately.

If you reload the page during the countdown, the window appears again when you open the tab. Only one change per
node can wait for confirmation at a time. If the host restarts during the countdown, nothing is
reverted; the tab then shows the change without a countdown (choose *Keep* or *Revert now*). If a step of the
rollback does not work (e.g. a file cannot be written back), the window says so with the error instead of
"reverted" - then check the host at the console. If applying a change fails half-way, the part that was already
active is reverted at once.

Emergency without the GUI (at the console): `ls /var/lib/pve-homelab-tools/rollback/` and
`sh /var/lib/pve-homelab-tools/rollback/<id>/revert.sh` reverts the waiting change immediately.

### 2.2 Check version and update (overview)

![Overview with version and update status](screenshots/overview.png)

At the top of the **Hotte Lab Tools** page, one line shows the installed version, the update status and (if active)
the beta channel; hover over them for details (e.g. time of the last check). Below, the tools are shown as
**tiles** – a click opens the tab. For the update status, the plugin
queries the GitHub releases (`Hotte512/hotte-pve-tools`) at most once a day; **Check now** forces an
immediate check.

The **settings** are under the **gear** at the top right. They apply to all nodes, only `root@pam` can change
them; hover over a setting for an explanation.

**Channel: stable / beta**:
- **stable** (default) – only final releases. Pre-releases (e.g. `v0.11.0-rc1`, marked as *Pre-release* on
  GitHub) do not appear.
- **beta (pre-releases)** – pre-releases are offered as updates too ("Update 0.11.0-rc1 available
  (pre-release)"). Only meant for test systems. Switching back to *Stable* does not downgrade an installed
  pre-release; the next final release replaces it.

**Check for updates daily in the background** (default: on):
A systemd timer (`hotte-pve-tools-update-check.timer`, once a day at a random time) checks for new
versions, even if nobody opens the overview. When switched off, the plugin only checks when the overview is opened.

**Count this installation (anonymous)** (default: on):
Once a day the automatic update check also downloads a 1-byte file (`ping`) from the GitHub release.
GitHub counts these downloads; this way the author sees roughly how many installations exist. **No**
identifier, no host name and no configuration is sent – GitHub only sees what every download shows (IP address,
time, program identifier `hotte-pve-tools/<version>`). *Check now* is not counted. Untick it in the gear menu to switch it off.

**Connection to GitHub** (shown in the gear menu; a short version with the current settings and a link to the
settings is always at the bottom of the overview): Update check, update and counting connect to GitHub (`api.github.com`,
`github.com`). As with any download, GitHub sees the IP address of the host and the time (GitHub's privacy
statement applies). The author gets no IP addresses, only the number of downloads per release – and
these numbers are public (GitHub API). If you want no connection at all, untick both boxes and do not open the
overview or press *Check now*.

- **What's new** – shows the changes of the newest version in a window: tabs *What's new* (short, in
  plain language), *Test status* (what was checked on the author's test host before the release and what was not checked at all) and *Technical changes*
  (technical details), plus the link to the release on GitHub.
- **Green "Up to date"** – current version.
- **Orange "Update x.y.z available"** – new version; *What's new in x.y.z* shows beforehand what changes.
- **Grey "Check not possible"** – GitHub could not be reached (e.g. no internet
  or proxy missing; hover for the reason). This is not an error, no dialog appears.
- **Update** (only shown when there is a new version) – downloads the new `.deb` and the checksum file `SHA256SUMS` of the release, checks the SHA-256 checksum,
  package name, version and architecture, and installs it
  (`apt-get install`). Only for `root@pam` and only if the plugin was installed as a **package** (if it was installed with
  `install.sh`, please download the new version and run `bash install.sh install`). The progress
  appears in a task window. At the end, the task restarts `pvedaemon` and `pveproxy` with a 5-second delay;
  wait about 10 seconds, then reload the browser (Ctrl+Shift+R) and check the version on the overview.
  When updating **to** 0.11.2 (still with the old update code), the task ends in red with "TASK ERROR … received
  interrupt" – this is expected there, the installation finishes in the background.
- **"An earlier package installation ... was interrupted"** – an earlier system update on this node was cut off, and
  until it is completed apt installs nothing (no PVE updates either). Log in with SSH (not the web shell), do not
  reboot, run `dpkg --configure -a`, then start the update again. If it says that another installation is running,
  just wait until it has finished.
- **Cluster:** an update only applies to the selected node (shown when you hover over the update status). Update each
  node separately.

**Help and feedback** (links at the bottom of the page):
- **Report a problem** – opens a form for a bug report on GitHub (new tab); plugin and Proxmox VE version are already filled in.
  Nothing is sent until you click *Create* on GitHub (GitHub account needed). Do not enter passwords, keys
  or private IP addresses/host names.
- **Give test feedback** – form on GitHub for short feedback on whether a function worked for you. Even "it just
  worked" helps, because one test host does not cover every environment (cluster, real additional IPs from a provider …).
- **Test status** – shows `TESTING-STATUS.md` of the installed version in a window: what was tried out before the release on **one** test host (one node, no
  production use, only harmless test settings) and what was not tried at all. This is no guarantee:
  no function has been tried in production use yet.
- **User manual** – this manual in a window with a table of contents, matching the installed version and without
  internet. The language follows the language of the Proxmox VE web interface (German → the German manual
  `HANDBUCH.md`, otherwise this English one) and can be switched at the top of the window. Pictures are only on
  GitHub (*Open on GitHub*).
- **Questions and ideas** – opens the repository's *Discussions* on GitHub.

If a **test version** is running (e.g. `0.13.0~rc4`), the overview also shows a small orange notice
with the links *Test status* and *Give test feedback*. Please do **not** report security problems as a public issue, but via *Security → Report
a vulnerability* in the GitHub repository.

### 2.3 Network Storage

![Network Storage](screenshots/storage-reconnect.png)

Shows the network storages of this node (NFS, SMB/CIFS, iSCSI, LVM on iSCSI, Ceph, GlusterFS, ZFS over iSCSI, PBS)
with server, share and status. Storages that are restricted to other nodes are not listed. The connection status is
only checked for NFS and SMB/CIFS, and only those can be reconnected.

**Guests** shows how many VMs and containers have something on the storage (in brackets: how many run) and, with
the disk icon, how many backup jobs save to it. Click the cell (or double-click the row, or *Show guests*) for the
list: guest, node, status and what exactly is on the storage - disks, ISO images, cloud-init drive and snippets,
EFI/TPM disks, unused disks, hook scripts and container bind mounts below the storage path. It comes from the
current guest configurations (snapshots are not included) and works even if the storage hangs. Check it before
you remove or rebuild a share. Guests you have no *VM.Audit* permission for are only counted. *Stale* means the mount hangs or answers with an error (e.g. "stale file handle", "host is down").

- **Reconnect** – unmounts the selected storage (even if the connection hangs) and mounts it again.
  If a backup to this storage is running, the plugin refuses the reconnect. Disabled storages are not reconnected.
  Before unmounting, the plugin checks like PVE whether the server offers the share; if not, nothing is unmounted
  and the message says why. The column **Problem** shows the same reason for storages that are not connected or
  stale (e.g. share removed or renamed on the server, wrong password, server not reachable).
  **Careful:** running VMs and containers with disks on the storage can hang or fail while it is away, and may keep
  using the old connection until they are restarted. The plugin does not check this - stop them first if possible.
- **Force Reconnect** – like Reconnect, even if a backup to it is running. The backup is **not** stopped, it will most
  likely fail (stop it in *Backup Tasks* first).

### 2.4 Backup Tasks

![Backup Tasks](screenshots/backup-tasks.png)

Shows running backup jobs and guests that still have a backup lock.

- **Stop Task** – stops the selected backup task cleanly.
- **Force Kill** – kills hanging backup processes of the selected guest hard and cleans up afterwards.
  This also deletes leftover temporary files of the backup (`vzdump-…-<vmid>-<timestamp>.tmp` folders and
  incomplete `.dat` archives in the backup directory of the target storage or in the `tmpdir`, also for jobs with several
  guests). Finished archives and logs are not touched; the deleted paths are shown below the status line.
  If another backup is running at the same time during an "all guests" job, nothing is deleted.
- **Clean Locks** – only removes leftover backup locks (`lock: backup`), without stopping processes.

All actions ask for confirmation first. Only processes of the selected task or guest are stopped.

### 2.5 Single Node

![Single Node](screenshots/single-node.png)

For single nodes without a cluster: shows cluster/quorum status and the HA services.

- **Disable HA Services** – stops and disables `pve-ha-crm` and `pve-ha-lrm` (saves resources, no
  unnecessary writes).
- **Enable HA Services** – undoes this.

### 2.6 Simple Firewall

![Simple Firewall](screenshots/simple-firewall.png)

Overview of the firewall status (Datacenter, this node, input policy, management network, backend) and
the guests, plus templates (presets) by click:
Web Server / Reverse Proxy, SSH, Mail Server, DNS, Database, Monitoring, PVE Access, Cluster network,
Backup Server (8007), Ping, WireGuard and Lockdown.

**Apply a preset:** click the card, then choose

- *Apply to*: **all nodes** (`/etc/pve/firewall/cluster.fw`) or **only this node** (the node's `host.fw`),
- *Only from*: optionally a source, e.g. `192.168.1.0/24`, a single IP or an IPSet (`+name`).
  Empty = from anywhere. Required for *Cluster network* and *Lockdown*.

Identical rules that already exist are not created twice.

**Remove a preset:** *Applied presets* lists all applied presets with their target (all nodes / this
node). *Remove* deletes exactly the rules of this preset; other rules are not touched.

**Lockdown (management only from one network):** PVE automatically allows access to the GUI (8006), SSH, SPICE, VNC console and
migration from the "local network". Lockdown sets this network (firewall alias `local_network`),
e.g. to `192.168.1.0/24` or only to the IP of your admin PC (`192.168.1.20/32`), and sets the input policy
to `DROP`. After that, the management can only be reached from this network.

Safeguards (see 2.1): The preview shows the lines for `cluster.fw` and your IP address as the host
sees it. If it is **not** in the given network, the plugin refuses Lockdown – unless you explicitly tick
*Apply anyway*. To apply, type `LOCKDOWN`; after that you have 60 seconds for *Keep changes*, otherwise the
previous firewall configuration is restored.

> **Warning, risk of lock-out:** The computer you are sitting at must be in this network. Lockdown only takes effect
> when the Datacenter firewall is switched on (so the countdown only protects you if it is already on). Test first: apply Lockdown, switch on the firewall,
> log in again in a **second** browser window. In an emergency, at the host console: `pve-firewall stop`.
> Presets like *SSH* or *PVE Access* without a source open 22/8006 to everyone again and so cancel Lockdown.

Removing Lockdown restores the previous policy. An existing alias `local_network` that you created yourself
is never overwritten (error message instead).

### 2.7 Reverse Proxy (NPMplus)

![Reverse Proxy (NPMplus)](screenshots/reverse-proxy.png)

Controls **NPMplus · Hotte** (github.com/Hotte512/NPMplus) in its own LXC container.

**Setup (once)**

1. *Setup → Create NPMplus LXC*: choose a free CT ID, storage and **network**. The plugin starts
   the NPMplus installer as a PVE task. The task window shows the progress; this takes a few minutes.
   Or *Setup → Use existing NPMplus LXC*, if NPMplus already runs in a container.
   Both only work as `root@pam`. If the container changes, the plugin deletes the saved NPMplus login;
   enter it again afterwards (*Setup → NPMplus Login*).
   The **network** choice:
   - *Private only* (default): the CT is only attached to a private NAT bridge (a bridge without physical
     ports, e.g. from the Network Wizard). Bridge, static IP (next free address in the subnet) and gateway
     (= address of the bridge) are pre-filled. The installer needs internet: if there is no masquerade rule for
     the subnet, the dialog blocks with a notice – first set up internet access under *Port Forwarding* or in the *Network Wizard*.
     NPMplus is then reachable from outside via *Port forward 80/443* (see below).
   - *LAN only*: bridge with the default route, DHCP or static IP (as before).
   - *Both*: LAN card (`eth0`) for the installation; after that a second card (`eth1`) with a static
     IP on the private bridge is added.

   Warning in the dialog: "dhcp" on a bridge without ports (no DHCP server) makes the installer wait 120 s and
   fail – use a static IP there.
2. *Open NPMplus* opens `https://<LAN-IP>:81`. Create the admin account there once. For a purely private CT,
   the web interface (port 81) is not reachable from outside by default; the button then shows the matching
   SSH tunnel (`ssh -L 8081:<private IP>:81 root@<Host>`, then `https://localhost:8081/`). Alternative:
   *Setup → Forward admin UI (port 81)* (see below).

   **Root password of the CT:** The installer does not set one (login locked), and no SSH server runs in the CT. You
   get a shell on the host with `pct enter <CTID>` (e.g. via the node's *Shell*); there you can set a
   password with `passwd` if you want to use the CT console in the PVE web interface.
3. *Setup → NPMplus Login*: enter the e-mail and password of an NPMplus account. The plugin checks the login
   immediately. The account must **not have 2FA**, otherwise the plugin cannot use the API.

**One NPMplus for the cluster or one per node**

When you create or link a container, *Used for* decides which nodes it serves:
- *Cluster-wide*: all nodes without their own NPMplus use it. Good if all nodes sit behind one router with one public IP:
  one place for all proxy hosts and certificates; NPMplus reaches the guests of all nodes over the LAN.
- *Only this node*: the node gets its own NPMplus. Good if the nodes have their own public IPs (e.g. several rented
  servers in one cluster) or keep their guests in a private network of their own: each node then forwards 80/443 to its own
  NPMplus, and one failed node does not take the proxy of the others with it.

Both can be mixed: e.g. one cluster-wide NPMplus and a node with its own. The tab always shows the NPMplus that serves the
selected node (card *Used for*) and lists the other ones below. Each NPMplus has its own login, proxy hosts and
certificates; they are not synchronised. *Setup → Remove own NPMplus of this node* lets the node use the cluster-wide
one again; the container and its proxy hosts stay, only the link and the stored login are removed.

The login is stored on the host, readable only by root, and is never sent to the browser.

**Port forward 80/443 (one click)**

The button *Port forward 80/443* forwards tcp 80 and 443 of the node's public interface
(default route) to the NPMplus CT (for a private network to its private IP) and switches on hairpin NAT.
Optional *443 only from*: HTTPS only from certain addresses (e.g. if the proxy hosts are only for you). Port 80
stays open – Let's Encrypt needs it, and it only redirects to HTTPS. If the 443 forward already exists, the
button stops with a notice: then set the restriction in the *Port Forwarding* tab → *Allowed sources* on the 443 rule.
Limits: guests in your own network (hairpin) and IPv6 are not restricted, and the proxy hosts can still be reached
via port 80 as long as they do not have *Force SSL*. For real protection of the hosts, use *Access protection*
(see below).
As with every forward on the uplink interface, a preview first shows the nftables rules; after
applying, a 60-second countdown "Keep the port forward?" runs, otherwise the host restores the old state by itself
(automatic rollback). If forwards for 80/443 on this interface already point to
another target, they are listed and only **replaced** after confirmation. If a rule outside the plugin
(e.g. a `post-up iptables` line in `/etc/network/interfaces`) already forwards 80/443, the preview shows it as a
warning; the plugin does not change it, and forwarding only works with the checkbox *Forward anyway* – better remove the other
rule first. This button does not forward port 81 (NPMplus web interface). The rules appear in the *Port Forwarding* tab and can also be deleted there.

**Forward admin UI (port 81)** (*Setup* menu, optional)

Makes the NPMplus web interface reachable from outside: a normal port forward on the default-route interface
to the CT, port 81 (public port selectable, e.g. 8181; not 80/443 and not the host's management ports). Procedure as
above: preview, then 60-second countdown with automatic rollback. **Warning:** The login page is then reachable for anyone
who can reach the interface, unless you enter your fixed addresses under *Only from* (recommended; the
host firewall does not apply to forwarded traffic). So only use it with a long, unique password and 2FA in NPMplus
(*Users → 2FA*; the dialog asks you to confirm this). Safer: SSH tunnel or a proxy host for the web interface
(target `https://127.0.0.1:81`) with "IP or password" access protection. If a forward to the
admin port already exists, the button only shows it. Remove it in the *Port Forwarding* tab.

**Status cards** at the top of the tab: Is the container running (with private and LAN IP)? Is NPMplus running? Admin created?
Plugin login saved? Port forward 80/443 (*active → IP*, *missing* or *points elsewhere*)?
Notes below them say what to do next. If the plugin cannot determine the state (e.g. a `pct` error),
a red field "Status problem" with the cause appears; the same message is in the journal of `pvedaemon`.

**Proxy hosts**

- **Add Host** – domain(s), target (`http`/`https`, host/IP, port), optional:
  - *Guest*: selects a VM or CT of the node and enters its IP as the target (addresses on NPMplus's private
    bridge first). The field *Target host/IP* stays freely editable.
  - *SSL*: gets a Let's Encrypt certificate. The domain must already point to the proxy via DNS, and port 80 must
    be reachable. Not possible for wildcard domains.
  - *Force HTTPS*: redirects HTTP to HTTPS.
  - *Access List*: access protection (see below). The default list from *Setup → Access protection* is preselected.
    Only works together with *SSL* and *Force HTTPS*, otherwise the password would travel through the network unencrypted.
- **Access** – sets or removes the access list of the selected host. Hosts without protection are shown in the table
  in orange as *unprotected*.
- **Delete** – deletes the selected host (the certificate stays in NPMplus).
- **Open NPMplus** – for everything else (certificates, streams, redirections, settings).

**Access protection (Setup → Access protection)**

Creates an access list in NPMplus once (name *Hotte Lab Tools*), which is preselected for new proxy hosts.
Principle **"IP or password"**:

- Anyone coming from one of the listed addresses (*Without password from*) gets straight through. Put fixed
  public IPv4/IPv6 addresses or networks here, e.g. the office IP (`203.0.113.10`, `2001:db8:1::/48`), one per
  line. If your provider gives you a changing IP, the entry no longer matches after the next change – then the
  browser simply asks for the password.
- Everyone else has to log in (user + password, browser login dialog). If the address list stays empty, the
  password applies to everyone.
- Password: by default the plugin generates a random one (24 characters) and shows it **exactly once**, with a
  copy button – save it in your password manager right away. NPMplus only stores a hash, the plugin stores nothing.
  Forgotten? Open the dialog again and choose *generate a random password*. Or use your own password (12–72 characters).
- Opening it again changes the existing list (e.g. a new IP); all hosts with this list take this over immediately.
- Let's Encrypt checks (`/.well-known/acme-challenge/`) stay reachable, certificates keep renewing.

Limits: apps with their own client (mobile apps, sync programs, API tokens, e.g. for the PVE API via the Proxmox VE
Route) usually cannot log in via the browser login, and the login header is not passed on to the
app. Leave such hosts without a list or enter the addresses of these clients.

**Proxmox VE Route (access to the PVE web interface + certificate for the node)**

If NPMplus uses ports 80 and 443 (e.g. via a port forward to the NPMplus CT), the node can no longer get its
Let's Encrypt certificate itself via port 80. The button **Proxmox VE Route** solves this:

1. It creates a proxy host `https://pve.example.com` → `https://<IP of the node>:8006` in NPMplus
   (console/noVNC and ISO uploads work). The NPMplus function **ACME forwarding** is switched on for it: NPMplus
   answers its own challenges, all others go to port 80 of the node.
2. If *Node certificate* is ticked, it enters the domain in the node's ACME settings (as under
   *node → System → Certificates → ACME*) and orders the certificate. The task window shows the process.

Requirements:
- The domain points via DNS to the public IP that arrives at NPMplus.
- An ACME account already exists: create it once under *Datacenter → ACME → Accounts → Add* (and accept the
  Let's Encrypt terms of service there).
- *Node IP* is the address of the node that the NPMplus CT can reach (usually the IP on the same bridge,
  e.g. `10.10.10.1` for the private network). Port 80 of this address must not be forwarded itself; this is
  the case for forwards via the public interface.
- PVE renews the certificate later by itself; the forwarding stays in place for this.

In a cluster: create a separate route with its own domain for each node, each in the menu of that node.

### 2.8 Host Backup (Proxmox Backup Server)

![Host Backup](screenshots/host-backup.png)

Backs up files of the host itself (not the VMs) to a Proxmox Backup Server. Useful for the case that the host
has to be reinstalled: network configuration, VM/CT configurations, scripts etc. are then backed up.

*Configure* and *Export key* only work as `root@pam`: the settings decide which files of the host (e.g.
`/etc` with passwords and keys) go to which server. Users with *Sys.Modify* on the node may also back up, test and
restore.

**Preparation on the PBS (once)**

1. Under *Configuration → Access Control*, create a user (e.g. `backup@pbs`) and create an **API token** for it
   (e.g. `pve-host`). The secret is shown only once.
2. Under *Datastore → Permissions*, give the token the role **DatastoreBackup**. If the plugin should also clean up
   old backups (retention, see below), also **DatastorePowerUser** (includes *Datastore.Prune*).

**Setup in the tab:** *Configure*

- **PBS already set up in PVE?** Then pick the storage at the top under *Copy from PBS storage* (*Datacenter →
  Storage*). Server, port, datastore, namespace, user and fingerprint are copied; the password stays on the host:
  the host backup reads it from the storage at every run, so a changed password applies right away. You can still
  change everything afterwards. If you enter an own password, the host backup uses that one (e.g. for a separate API
  token, recommended if the guest backups should not run with the same rights). A user other than the one of the
  storage needs an own password. If the storage is encrypted, the host backup still keeps its own key
  (*Encryption*).
- *Backup Server*: server, port (8007), datastore, optional namespace, user or token
  (`backup@pbs!pve-host`) and password or token secret. For a self-signed certificate, the **fingerprint**:
  *Read* gets it from the server; compare it with the PBS dashboard (*Show Fingerprint*) before you accept it.
  *Encryption* encrypts the backups on the host (see below).
- *Paths*: suggestions to tick; preset are
  - `/etc` – system configuration, including **`/etc/network/interfaces`**, hosts, fstab, apt, ssh
  - `/etc/pve` – PVE configuration (VM/CT configurations, storage.cfg, firewall, users)
  - `/root`, `/var/spool/cron` (crontabs), `/usr/local` (your own scripts)

  Optional: `/var/lib/pve-cluster`, `/var/lib/vz/snippets`, `/opt`, `/home`. Below that, any **additional paths**
  (one path per line, without spaces) and **exclusions** (e.g. `*.tmp`). Exclusions apply to every archive and are
  **relative to the archive**, not to the host: `/.cache` excludes `/root/.cache` in the `/root` archive,
  `/root/.cache` would match nothing.
  Each path becomes its own archive. `/etc/pve` is a separate file system and is therefore **not** included in `/etc`;
  it must be ticked separately (it is preset).
- *Schedule & Retention*: **schedule** on/off and when (e.g. daily 02:30, every 6 hours, Sundays 03:00 or
  your own value in systemd notation such as `Mon..Fri *-*-* 22:00`). If the host was off at the planned time, the
  backup runs after start-up. **Retention** (keep last/daily/weekly/monthly/yearly): leave empty if you
  have set up a prune job on the PBS.

*Save* saves and sets up the schedule. Then *Test connection*: shows the free space on the datastore.

**Usage**

- **Back up now** – starts a backup immediately; the task window shows the progress. Scheduled backups also appear
  under *node → Tasks* ("Host backup").
- Status cards: target, schedule with next run, last result, encryption.
- The list shows all host backups of this node on the PBS.
- **Restore archive** – restores an archive (e.g. `etc.pxar`) from the selected backup into a **new folder**
  `/var/lib/pve-homelab-tools/host-backup-restore/<time>-<archive>` (up to 0.12: below `/root`, which is backed up
  itself - delete old restore folders there). Nothing is overwritten on the running system; you copy the
  files you need back yourself (e.g. `/etc/network/interfaces`). If a restore fails, the partial folder is removed.
  Encrypted backups are restored with the key even if encryption is switched off now.

**Encryption:** When you first save with *Encryption*, the plugin creates a key. **Save it right away with
*Export key*** (password manager or a printout of the paper key). Without the key the backups cannot be
restored, and after a reinstallation of the host it is otherwise gone.

If the host backup uses the password of a PVE storage, you need the same password (or token secret) after a
reinstall - it is then only in `/etc/pve/priv/storage/<storage>.pw`. Write it down separately.

**Restore after reinstallation** (plugin not installed yet), on the new host:

```bash
export PBS_REPOSITORY='backup@pbs!pve-host@192.168.1.50:datastore1'
export PBS_PASSWORD='<token-secret>'
proxmox-backup-client snapshot list
proxmox-backup-client restore host/<node>/<time> etc.pxar /root/restore-etc     # if needed --keyfile <key>
```

**Notification:** Under *Schedule & Retention → Notification*, set when PVE sends a message
(default: on error or warning). Sending goes through *Datacenter → Notifications*, i.e. to the targets set up
there (e.g. e-mail to root). If you only want to redirect these messages specifically, create a
matcher there with the field `type` = `homelab-host-backup`.

### 2.9 Port Forwarding

![Port Forwarding](screenshots/port-forwarding.png)

For guests in a private network behind a public IP, e.g. a root server with `vmbr0` (public) and
`vmbr1` (private, `10.10.10.1/24`). You create the bridge `vmbr1` beforehand under *System → Network* or with the *Network Wizard* (2.10).

- Top: status (rules active, IP forwarding) and the IP addresses of the host.
- **Port forwards → Add**: incoming interface (public, the one with the default route is preselected), protocol
  (TCP, UDP, both), public port or range (`60000-60010`), target IP of the guest and optionally target port.
  You choose the target IP via *Guest* (VM/CT of this node) and *Guest address* – preferably addresses in the private
  network, not on the uplink bridge – or enter it by hand. The table then shows the guest (*Guest* column: ID and
  name) next to the target IP; *unknown* means no VM/CT of this node has that address (any more) or you may not see it.
  **Presets**: Web (80 + 443), SSH on 2222 → 22, WireGuard (51820/udp), Plex (32400), Minecraft (25565) – then you
  only need to enter the interface and target IP.
- **Masquerading → Add**: private network (`10.10.10.0/24`) and outgoing interface (`vmbr0`). This gives the
  guests internet access.
- **Only from certain senders** (*Only from*, optional): IPv4 addresses or networks, one per line. Then only
  traffic from these senders is forwarded; all others end up at the host itself (usually a closed port there). Empty =
  from anywhere. To change it later: select the rule → **Allowed sources**. The column *From* shows the restriction.
  Guests that reach the service via the public IP (hairpin) are not restricted. If your provider gives you a changing
  IP, the rule no longer matches after the next change – then update the address.
- **My addresses**: Below the field *Only from* (and *Without password from* in the access protection) there are three buttons:
  *Insert my addresses* inserts your saved addresses, *Insert current IP* the address your browser is
  coming from right now (behind a VPN or router this can differ from your public IP), *Save as my addresses* saves
  the content of the field for all dialogs (cluster-wide). This way you only have to type your fixed IP once.
- **Delete** removes the selected rule immediately.
- **Forward on the uplink** (interface with the default route): preview of the nftables rules, confirmation prompt,
  then a 60-second countdown *Keep changes* (see 2.1). Ports you use to manage the host itself
  (TCP 22, 8006, 3128, 5900-5999, 60000-60050 – also as part of a range) are rejected there; only possible with the
  checkbox *I know what I am doing*. Tip: SSH of a guest e.g. via the preset *SSH on 2222 → 22*.

**Additional public IP (1:1 NAT)**, e.g. an additional IP booked at Hetzner: table *1:1 NAT (additional
public IPs)* → **Add**. Incoming interface (usually `vmbr0`), the additional IP and the private IP of the guest (selectable via
*Guest*/*Guest address*). Then **all ports** of the additional IP go to this guest, and the guest goes to the internet with the
additional IP (instead of the host's main IP). The guest stays in the private network (gateway = host); a
virtual MAC is not needed. Requirements:
- The provider routes the additional IP to the host (at Hetzner Dedicated this is the case for additional IPs without their own MAC).
  Do **not** also configure the additional IP on the host – otherwise it ends up at the host (the plugin then asks).
- Masquerading for the private network and – if guests should reach the additional IP from inside – *Hairpin NAT*.
- The guest is open to the internet on all ports: switch on a firewall in the guest or the guest firewall in PVE. The
  host firewall does not filter this traffic.

The host's main IP and duplicate assignments (one additional IP per guest) are rejected. If the additional IP is
already routed to a guest by hand (e.g. `up ip route add 203.0.113.20/32 dev vmbr1` in `/etc/network/interfaces`),
the preview warns: the 1:1 NAT would catch the traffic before that route. Adding it then only works with the checkbox
*Add it anyway*; better remove the route first. On the uplink, as
with forwards, there is a preview and a 60-second countdown. Port forwards to the main IP keep working.

**Additional IP or subnet directly for guests (routing, without NAT)**: table *Routed public addresses (no NAT)* →
**Add**. Address (`203.0.113.20`) or network (`203.0.113.16/29`, /24 to /32) and the bridge of the guests (e.g. `vmbr1`
from the Network Wizard). The host then forwards the addresses to this bridge; the guest uses the public
address itself and also sees it (important e.g. for mail servers, VPN, VoIP). With a subnet all addresses are
usable, no virtual MAC needed. Guest settings (also shown in the preview):
- IPv4 `203.0.113.20/32`, gateway = address of the host on the bridge (e.g. `10.10.10.1`).
- Container in Proxmox VE: just enter it like this, PVE sets the needed route itself. VM: in the guest, enter the gateway as
  "on-link" (Netplan `on-link: true`, `ip route add 10.10.10.1 dev eth0` + `default via 10.10.10.1`).
- The guest is open to the internet on all ports – switch on a firewall in the guest or the guest firewall in PVE.

Requirement as for 1:1 NAT: the provider routes the addresses to the host (Hetzner Dedicated: additional IPs and
subnets without their own MAC). Do **not** configure the addresses on the host. The route applies immediately, after every restart and
when the bridge restarts; the column *Route* shows whether it is currently set. Preview and 60-second countdown as
above. Rejected are private networks, overlaps with networks of the host, other routes or 1:1 NAT, and networks
that contain your own address. **1:1 NAT or routing?** 1:1 NAT if the guest should keep its private IP;
routing if it needs the public address itself or you have a whole subnet. You do not need **IPv6**
here: for that there is *IPv6 forwarding* (options) or the Network Wizard (2.10).

**Forwards outside the plugin** (e.g. `post-up iptables -t nat ... -j DNAT` lines set by hand in
`/etc/network/interfaces`, other nftables tables) are detected by the plugin and shown in the table *Port forwards
outside this plugin (read only)* with a notice at the top. It never changes or deletes them. If you want to forward the same port
(same interface, same protocol, overlapping port) here as well, the preview warns: then
only one of the two rules applies, and which one is not predictable. Adding it only works with the checkbox *Add the
forward anyway*. Recommendation: remove the manual rule (delete the line in `interfaces`, remove the rule with
`iptables -t nat -D ...`) and create the forward here – or use different ports for the two.

**Routes outside the plugin** (e.g. `up ip route add 203.0.113.8/29 dev vmbr1` in `/etc/network/interfaces`) are
shown in the table *Routes outside this plugin (read only)*, with gateway, interface and origin (*boot* = set at
start, e.g. an `up` line; *static* = by hand or by a tool; *dhcp* = from the DHCP server). The networks of the
interfaces themselves and the default route are not listed. The plugin never changes these routes. It only reads the
current state: routes of an interface that is not active right now are not seen. A routed address (above) that
overlaps one of these routes is refused; for 1:1 NAT the preview warns.

The rules are in a separate nftables table and apply immediately and after every restart. Forwarded ports
bypass the host and go directly to the guest – protect the guest itself (firewall in the guest or guest firewall in PVE).
Guests in the private network need the host's IP on `vmbr1` as their gateway (e.g. `10.10.10.1`).

**Options** (at the top of the toolbar):
- **Hairpin NAT**: guests in the private network can also reach forwarded services via the public IP (e.g.
  `https://app.example.com` from inside the LAN). Needs a masquerading rule for their network. If the
  public IP changes, save the options once again.
- **IPv6 forwarding**: guests get IPv6 addresses from a network routed to the host, without NAT. The selected
  uplink interface keeps its automatic IPv6 configuration (`accept_ra=2`).

### 2.10 Network Wizard (private network, e.g. Hetzner)

![Network Wizard](screenshots/network-wizard.png)

For rented servers with one public IP. *Create private NAT network* sets up in one step:

1. a new bridge without a network card (suggestion: next free `vmbrN`, `10.10.10.1/24`, optionally IPv6),
2. reloads the network configuration,
3. masquerading of the network via the uplink interface and, if wanted, hairpin NAT,
4. with an IPv6 address also IPv6 forwarding.

Procedure: fill in the form → *Next* → **preview** (change to `/etc/network/interfaces` and the NAT rules) →
*Apply* and confirm the prompt → 60-second countdown *Keep changes* (see 2.1). *Cancel* in the preview
discards the prepared change. Without *Keep*, network and NAT are automatically reverted to the previous
state.

Checks: a network that overlaps with an existing interface is rejected. If it is not in
a private range (`10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`), the wizard asks – e.g.
`172.10.10.0/24` is **not** a private network, it belongs to someone on the internet.

Existing interfaces are not changed. If there are pending changes under *System → Network* that have not been
applied yet, the wizard stops, because otherwise it would apply them too.

After that: create guests with `vmbr1`, IP e.g. `10.10.10.10/24` and gateway `10.10.10.1`. Set up incoming connections
via *Port Forwarding* or the *Reverse Proxy*.

> Step by step for a Hetzner dedicated server: [HETZNER.md](HETZNER.md).

> Hetzner: guests with their own public additional IP directly on the uplink bridge need the virtual MAC from the
> Robot, otherwise Hetzner blocks the traffic. This is not needed for the private network.

### 2.11 IP Overview

![IP Overview](screenshots/ip-overview.png)

All network cards of all guests of this node: bridge, VLAN, MAC, configured IP (for CTs `ip=`, for VMs
Cloud-Init) and the IP actually in use (for VMs only with the QEMU Guest Agent installed and enabled). At the top,
the IPs of the host. **Duplicate addresses** are marked in red.

If *Configured* shows `dhcp` (or nothing), the column shows `dhcp → 10.0.0.42/24`, i.e. the address the guest
really uses. If values are missing, the column *Live* shows the reason: *QEMU Guest Agent is disabled* (enable
*QEMU Guest Agent* in the VM options and install the agent in the guest), *guest agent not reachable* (with
error text) or *stopped*. The agent is only queried if it is enabled in the VM configuration. CT addresses
are matched per network card via the MAC.

### 2.12 Disk Health

![Disk Health](screenshots/disk-health.png)

SMART values of all disks at a glance: health, temperature, power-on hours, wear (SSD/NVMe),
reallocated/pending sectors, NVMe media errors. Conspicuous values are shown in the column *Warnings*. Disks in
standby are not woken up (*standby*). Below that, ZFS pools with health, usage and last scrub.

### 2.13 Certificates

![Certificates](screenshots/certificates.png)

Expiry dates of the certificates: PVE certificates of all cluster nodes (self-signed and custom/ACME), the cluster CA
and all certificates in NPMplus. Less than 30 days remaining is shown in orange, less than 14 days in red.

### 2.14 Backup Coverage (backup gaps)

![Backup Coverage](screenshots/backup-coverage.png)

Shows for every guest whether it is really backed up:

- **No backup job** (red): the guest is not in any backup job (*Datacenter → Backup*).
- **Job disabled** (red): the guest is only in jobs that are switched off – a common trap.
- **Never backed up** (red): a job exists, but there is no backup on any backup storage.
- **Last backup too old** (orange): the newest backup is older than the set limit (*Warn if older than*,
  default 2 days, remembered in the browser).
- **OK** (green); templates are shown in grey.

All backups on all storages with content "Backup" are counted (also manual ones and PBS), with the number, storages and
verification status (*Verified*) of the newest backup. Backups of guest IDs that no longer exist are listed as a notice at the top.
The tab only uses PVE's own API with your permissions: guests and storages without read permission are missing; without permission
for the job list (*Sys.Audit* on `/`), "in job" is taken from PVE's list of "guests not backed up" (without telling
active and disabled apart). *Only guests on this node* hides guests of other nodes.

### 2.15 Community Scripts

![Community Scripts](screenshots/community-scripts.png)

Catalog of the project [community-scripts/ProxmoxVE](https://community-scripts.org) (LXC, VMs, add-ons, PVE tools).

**Important:** These are third-party scripts that run **as root on the Proxmox VE host**. The plugin itself never runs
a script and is not affiliated with the project. Read the script before starting it (link *Review script*) and make
a backup or snapshot first.

1. Filter on the left: search field, type (LXC containers, Virtual machines, Add-ons, PVE tools, TurnKey; with count). Disabled scripts
   are hidden by default (*Show disabled scripts*).
2. Select a script in the list: on the right you see the details the plugin reads from the script file on
   GitHub (never run): operating system, resources, address of the web interface, container unprivileged/privileged,
   architecture (arm64), whether the script can update itself (LXC), tags, script author and links (website, project
   on GitHub, community-scripts.org, script on GitHub). If the script links the app's GitHub repository, a short
   description from that GitHub page is shown, marked with its source. If a script is listed but has no file in the repository (yet), the tab says so.
3. **Copy command** copies the installation command and
   also shows it selected in a window (if the browser or an extension prevents copying:
   press Ctrl+C there).
4. **Open Shell** also copies the command and opens the node's shell (needs the permission `Sys.Console`,
   otherwise the button is grey). **Pasting in the shell:** right-click → *Paste*, Shift+Insert or Ctrl+Shift+V –
   Ctrl+V usually does not paste in the xterm.js window. Then press Enter and follow the script's questions.

**Data source:** the project closed its full catalog interface on 2026-12-19. Its maintainers then offered a scripts
index for integrations (on condition that the project is credited - the tab does, and says "Data: community-scripts.org"
in the status bar). That index is the default source: names, types, status (disabled scripts are marked) and resources,
but **no descriptions, notes, default logins or upstream categories**. The categories on the left are therefore the
script types. Logos are guessed from the script name and hidden when there is none. The toolbar switch **Source ->
GitHub file list** builds a list from the file names in the project's GitHub repository instead (no resources, no
disabled flags). The choice is remembered in your browser; the plugin does not ship its own copy of the catalog. Read
the script (link *Review script*) carefully either way.

The index is cached on the node for 24 hours (*Refresh catalog* reloads it); the GitHub list the same way, separately;
the details of a script for 7 days. If the source cannot be reached, you see the last state with a notice. The node
needs outgoing HTTPS (community-scripts.org, GitHub). Nothing is refreshed in the background: only when you open the
tab after that time or click *Refresh catalog*. The copied command always downloads the current version of the script
when you run it - a list that is a day old can only lack a brand-new script or still show a removed one. Your browser loads the logos directly from `cdn.jsdelivr.net` (display only, nothing is
stored). Scripts with a development marker (flask icon) come from the development repository and may be
missing or unstable.

### 2.16 Login Protection (fail2ban)

![Login Protection](screenshots/login-protection.png)

Blocks addresses that keep trying wrong passwords – for the Proxmox VE login (GUI and API,
port 8006) and for SSH. Important for nodes that can be reached from the internet.

1. **Install and enable** (only while fail2ban is missing): check the settings, then the node installs fail2ban from
   the Debian package sources (task in the log) and switches the protection on. Later you change everything via **Settings**.
2. Settings:
   - *Protect*: Proxmox VE login and/or SSH (Debian switches on SSH protection itself during installation; the
     plugin configures it so that it sees failed attempts of OpenSSH 10 even if SSH is started differently). The
     ban applies to SSH port 22; if SSH runs on another port, enter the port in `/etc/fail2ban/jail.local` under `[sshd]`.
   - *Failed logins until ban* / *Within* / *Ban for*: default 5 failed attempts in 10 minutes → 60-minute ban.
     *Ban repeat offenders longer* doubles the ban for repeat offenders (at most 1 week).
   - *A ban blocks*: normally only the attacked port (8006 or SSH). Optional:
     - *All ports of this node*: the banned address can no longer reach any service of the node. Caution: if you
       accidentally lock yourself out, SSH is closed too – then only the hoster's console/IPMI helps.
     - *Also forwarded traffic*: the address can no longer reach forwarded services either (port forwards to
       guests, e.g. 80/443 to NPMplus). Guests directly on a bridge without NAT are only covered when the
       Proxmox VE firewall is switched on.
     Both are off by default. When you switch them, fail2ban restarts (existing bans stay).
   - *Never ban*: your saved addresses (*My addresses*, see 2.9), private networks (10.x, 172.16-31.x,
     192.168.x, 100.64.x, IPv6 fc00::/7 and fe80::/10) and further addresses. With **Insert current IP** you enter the
     address you are currently connecting from. The tab rejects ranges larger than /8 (IPv4) or /16 (IPv6). The
     node itself (localhost), the NPMplus container and the nodes of the cluster are never banned.
3. At the top you see whether fail2ban is running and, per protection, how many addresses are banned. If your current address
   is not on the exception list, the tab shows a warning.
4. *Banned addresses*: banned addresses with the end of the ban. **Unban** lifts one ban, **Unban all** all of them.
5. *Failed Proxmox VE logins*: failed attempts of the last 24 hours per address with the user names tried. Only
   for users with the permission *Sys.Syslog* on the node (like the system log), otherwise the list stays empty.

**Locked out?** Via the hoster's console/IPMI or via SSH: `fail2ban-client unban --all`. A ban only blocks
the port of the protection (8006 or SSH) for this address.

**Behind the reverse proxy:** If you log in via NPMplus (*Proxmox VE Route*), Proxmox VE sees the container
as the sender. It is never banned – so this protection does not limit logins via the proxy. Protect the route
with *Access protection* (2.7).

fail2ban works **per node**: in a cluster, set it up on every node that can be reached from outside. If you change
*My addresses*, every node with *My addresses* switched on takes over the new list immediately; if this fails on a
node, the message names it – save *Settings* there once. When you
uninstall the plugin, fail2ban stays active with these settings (to remove it: `apt remove fail2ban`).

### 2.17 Scheduled Tasks (cron jobs)

![Scheduled Tasks](screenshots/scheduled-tasks.png)

Shows everything that runs by schedule on this node: cron jobs with schedule (also in plain words), next run, user, command
and source, and below the systemd timers. You find backup jobs of guests under *Datacenter → Backup*.

**What you can change:** only the crontab of root (the same as `crontab -e` in the shell), and only when logged in as
**root@pam**. Entries with a lock belong to the system, to packages or to other users; the plugin never changes them.
Other users see the list, but no commands from user crontabs (they may contain passwords).

**Add**, **Edit**, **Disable**/**Enable**, **Remove** always work in two steps:

1. **Preview:** shows the lines that change, the next three runs and warnings, e.g. if the command deletes data, restarts the host,
   runs code from the internet or needs a full path. *Continue* needs the check mark; for dangerous commands you also type `root`.
2. **Second question** before saving.

The schedule has five fields: minute, hour, day, month, weekday. Examples: `0 3 * * *` = every day at 03:00,
`*/15 * * * *` = every 15 minutes, `0 3 * * 0` = Sundays at 03:00, `@reboot` = at every start.

> **Caution:** the command runs unattended as root. Try it in the shell first. The warnings only recognize typical cases;
> no warning does not mean that a command is harmless.

Before each change the old crontab is saved in `/var/lib/pve-homelab-tools/cron-backup/` (the last 20). Restore:
`crontab /var/lib/pve-homelab-tools/cron-backup/<file>`.

### 2.18 DNS Aliases (dyndns in firewall rules)

![DNS Aliases](screenshots/dns-aliases.png)

Firewall rules of Proxmox VE only accept addresses, no names. If your connection at home has a changing address,
tie a **firewall alias** to your dyndns name here. Every 5 minutes the plugin checks the name and updates the alias.

1. **Add:** DNS name (e.g. `home.example.org`), name of the alias (e.g. `home`), IPv4 or IPv6. The preview shows
   the address found. If you choose an existing alias, its address is replaced.
2. Use the alias in a firewall rule: *Datacenter → Firewall → Add*, field *Source*: `dc/home`. This also works for nodes and guests.

Good to know:

- If the name cannot be resolved, the **last address stays** and *Status* shows the reason.
- An alias holds one address. For IPv4 and IPv6 create two aliases. If a name has several addresses, only one of them is used.
- After a change of address it can take a few minutes until you get in again (5 minutes plus the lifetime of the DNS entry). *Resolve now* checks
  immediately.
- Private addresses are refused unless you allow them (only for names of your own DNS server).
- The alias `local_network` (Lockdown, 2.6) cannot follow a name, and port forwards (2.9) do not use aliases.
- **Remove** only ends the updating; the alias stays with its last address. Without rules you can delete it as well.

> **Caution:** whoever controls the DNS name decides which address your rules allow. Protect your dyndns account, and keep
> a second way to the host (VPN, console of the hoster).

---

## 3. Operation in a cluster (e.g. 2 nodes)

- **Install on every node.** The patches are in local files on each node. If the plugin is missing on
  a node, the tabs are visible, but the calls for this node fail.
  Procedure: copy the folder to every node and run `bash install.sh install` there.
- **Tabs apply per node.** *Network Storage*, *Backup Tasks*, *Single Node*, *Host Backup*, *Port Forwarding*,
  *IP Overview*, *Disk Health*, *Scheduled Tasks* and *Login Protection* (since 0.11.2 also the guest list in *Simple Firewall*) show and change only the node you selected on the left (the request is forwarded to
  this node, so the plugin must be installed there too). You set up host backups and port forwards
  for each node separately.
- **Firewall presets** apply either to the whole cluster (`cluster.fw`) or only to one node (`host.fw`).
  Lockdown always applies to all nodes: the management network must then include all nodes (PVE automatically allows cluster communication
  via Corosync). Simultaneous changes are locked cluster-wide (lock).
- **Reverse Proxy:** CT ID and NPMplus login are in `/etc/pve` and are the same on all nodes. The tab
  works on every node: the plugin automatically forwards the requests to the node on which the
  NPMplus CT is currently running (card *Node*), also after a migration.
- **Switching off HA (*Single Node*)** usually makes no sense for a real cluster. If you do it anyway, switch it off on both nodes
  and only if no HA resources are configured.
- **Quorum with 2 nodes:** If one node fails, the other one loses quorum. Then `/etc/pve` is read-only,
  everything in the plugin that saves something fails (presets, reverse proxy settings), and guests cannot be
  started. Remedy: a QDevice as a third vote (e.g. on a Raspberry Pi), see the Proxmox VE documentation
  "Corosync External Vote Support". For an emergency: `pvecm expected 1` on the remaining node.

---

## 4. Stored data

| Location | Content |
|---|---|
| `/etc/pve/homelab-tools/npmplus.json` | CT ID and port of the cluster-wide NPMplus container |
| `/etc/pve/homelab-tools/npmplus/<node>.json` | the same for the own NPMplus of a node |
| `/etc/pve/priv/homelab-tools/npmplus-credentials.json`, `npmplus-credentials-<node>.json` | NPMplus login (root only) |
| `/etc/pve/firewall/cluster.fw`, `/etc/pve/nodes/<node>/host.fw` | rules from the firewall presets, Lockdown alias |
| `/etc/pve/homelab-tools/firewall-state.json` | previous input policy (for removing Lockdown) |
| `/etc/pve/homelab-tools/host-backup/<node>.json` | host backup settings (without password) |
| `/etc/pve/priv/homelab-tools/host-backup-<node>.json` / `.key` | PBS password/token secret, key (root only) |
| `/etc/systemd/system/pve-homelab-host-backup.timer` | schedule of the host backups (per node) |
| `/etc/pve/homelab-tools/nat/<node>.json` | port forwards and masquerading |
| `/etc/pve-homelab-tools/nat.nft`, `pve-homelab-nat.service` | generated nftables rules, loading at start-up (per node) |
| `/var/lib/pve-homelab-tools/rollback/<id>/` | backup of a change that is waiting for *Keep changes*, with `revert.sh` (per node, deleted after confirmation) |
| `/etc/pve/homelab-tools/login-protection/<node>.json` | settings of the login protection |
| `/etc/fail2ban/filter.d/hotte-pve.conf`, `/etc/fail2ban/jail.d/zz-hotte-pve-tools.conf` | generated fail2ban configuration (per node) |
| `/etc/pve/homelab-tools/dns-aliases.json` | firewall aliases that follow a DNS name |
| `/etc/systemd/system/hotte-pve-tools-dns.timer` | checks these names every 5 minutes (per node) |
| `/var/lib/pve-homelab-tools/cron-backup/` | old versions of the crontab of root (last 20, per node) |
| `/var/cache/hotte-pve-tools/community-scripts-index.json` | cache of the Community Scripts index (24 h, can be deleted; per node) |
| `/var/cache/hotte-pve-tools/community-scripts-github.json` | cache of the GitHub file list (24 h, can be deleted; per node) |
| `/var/cache/hotte-pve-tools/community-scripts-details/` | cache of the script details read from GitHub (7 days, can be deleted; per node) |

In a cluster, `/etc/pve` is distributed to all nodes automatically.

---

## 5. Problems

| Problem | Solution |
|---|---|
| Tabs missing | Ctrl+Shift+R; `bash install.sh status`; reinstall after a PVE update |
| Error in a tab | Check the browser console (F12) and `journalctl -u pveproxy -u pvedaemon -n 50` |
| "NPMplus login failed" | Check e-mail/password; use an account without 2FA |
| Certificate fails | Check the DNS record and port 80/443 to the proxy; details in NPMplus |
| Container creation aborts | Check the task log (*node → Tasks*), check the host's internet access |
| Host backup: "fingerprint … not verified" | Enter the fingerprint in the tab (*Read*) |
| Host backup: "permission check failed" | Check the token's permissions on the datastore (DatastoreBackup) |
| Host backup: prune fails | The token needs *Datastore.Prune*, or leave retention empty |
| Schedule does not run | `systemctl status pve-homelab-host-backup.timer`, `systemctl list-timers` |
| Port forward does not work | Guest gateway = host IP on the private bridge? Firewall in the guest? `nft list table ip pve_homelab_nat` |
| Lockdown locked me out | Wait 60 seconds (automatic revert); otherwise at the host console: `pve-firewall stop`, then remove Lockdown in the tab |
| "Another change … is still waiting for confirmation" | First confirm or revert the waiting change (reopening the tab shows the window) |
| Countdown expired, page does not respond | Wait 1 minute, reload the page – the host has reverted; log: `journalctl -t pve-homelab-tools` |
