# What's new in Hotte Lab Tools

A short, non-technical summary of each version. The technical details are in [CHANGELOG.md](CHANGELOG.md).
The plugin shows the section of a new version in *Hotte Lab Tools → What's new* before you update.

---

## [Unreleased]

## [0.14.0] - unreleased (rc4)

- **Scheduled Tasks: see what runs when.** A new tab lists all cron jobs of the node - with the schedule in plain words and
  the next run - and the system timers. You can add, change, pause or delete jobs of root. Because these commands run
  unattended as root, there are safeguards: only root@pam can do it, you see a preview with the next runs and warnings
  (for example if a command deletes data), you confirm twice, and the old version is kept as a backup. Entries of the
  system and of packages are only shown.
- **DNS Aliases: use a dyndns name in firewall rules.** Proxmox VE firewall rules only accept addresses. Now you can tie a
  firewall alias to a DNS name, for example your dyndns name at home. The plugin checks the name every 5 minutes and
  updates the alias when the address changes; your rules simply use the alias. If the name cannot be resolved, the last
  address stays. Please do not make such an alias your only way to the host.
- **Readable in the dark theme.** Hints, cards and the preview windows had light text on light boxes. That is fixed on all tabs.
- **Clearer messages in clusters.** If a node still has an older plugin version, the tab now tells you to update that node
  first. DNS Aliases shows the status of the node you selected. Thanks to Trevor for testing on a cluster and reporting this!
- **The plugin update checks first whether the node is ready.** If an earlier system update was interrupted or another
  installation is still running, *Update* now tells you so right away - and what to do - instead of failing halfway.
- **Cleaner update log.** The output of an update no longer contains odd characters like `[0;32m`.

## [0.13.0] - 2026-12-28

- **One NPMplus per node, if you want.** Until now the Reverse Proxy tab managed one NPMplus for the whole cluster.
  Now a node can also have its own - useful if your nodes have their own public IPs, e.g. several rented servers in
  one cluster. When you create or link a container, choose *Used for: cluster-wide* or *only this node*. Nodes
  without their own keep using the cluster-wide one, so nothing changes for existing setups.
- **Which VMs and containers use a network storage?** The *Network Storage* tab now lists all network storages of
  the node (also iSCSI, LVM on iSCSI, Ceph, PBS) with a column *Guests*: how many guests have something on it, how
  many of them run, and backup jobs that save to it. Click it to see the details - disks, ISOs, cloud-init files,
  hook scripts and container bind mounts. Handy before you remove or rebuild a share. *Reconnect* names the running
  guests it would affect.
- **Community Scripts works again.** On 2026-12-19 community-scripts.org closed the catalog that older versions of this
  plugin read, so the tab showed "Catalog is empty" or old data. The maintainers offered a public scripts index for
  tools like this one (thanks to them - the tab credits the project), and the tab now uses it: names, types and status
  of all scripts. Select a script to see more, read from the script file on GitHub: operating system,
  privileged or unprivileged, tags, author, links and often the address of the web interface after the install (for
  example `http://<IP of the guest>:3000`). A short description comes from the app's own GitHub page, and the tab says so.
  Notes and default logins are only on community-scripts.org, and some logos are missing. If the index does not
  answer, switch to *Source: GitHub file list*. The plugin still never runs a script for you.
- **Fixes after a review of backups, network storage and rollback** (thanks to the hint in our GitHub discussion):
  - *Network Storage* now notices broken connections ("stale file handle", "host is down") that it showed as
    connected before, and does not claim a reconnect worked when it did not. It no longer reconnects disabled
    storages or storages meant for other nodes, and asks before a reconnect.
  - *Host Backup*: restored files now go to `/var/lib/pve-homelab-tools/host-backup-restore` - before they landed in
    `/root` and were backed up again with the next run (delete old folders in `/root/host-backup-restore`). Old
    encrypted backups can be restored even after you switched encryption off. Errors say what went wrong instead of
    just "exit code 255". Entering `server:port` in the server field is refused with a clear message.
  - *Network Storage*: a new column *Problem* says why a share is not available, e.g. *share 'backup' does not
    exist on 10.0.0.5* or *login failed*. *Reconnect* checks this first and leaves the storage alone if the server
    does not offer the share - before, it unmounted it and could not mount it again.
  - *Automatic rollback*: if undoing a change does not fully work, you now see the error instead of "reverted". If a
    change fails half-way, the part that was already active is undone at once.
- **New guide for Hetzner servers (draft).** The [Hetzner guide](https://github.com/Hotte512/hotte-pve-tools/blob/main/docs/HETZNER.md)
  walks you from a fresh Proxmox VE install on a Hetzner dedicated server to guests in a private network, web services
  with certificates and a protected host - including additional IPs, IPv6 and the vSwitch. The steps on Hetzner's side
  come from their documentation and were not tried on a real server yet.

## [0.12.2] - 2026-12-10

- **Also in this version:** everything from 0.12.1 (routes you set up by hand are shown in *Port Forwarding*, and a
  warning for 1:1 NAT on an address you already route by hand). 0.12.1 was only a test version.
- **Host Backup: use the PBS you already have.** If your Proxmox Backup Server is already set up under *Datacenter →
  Storage*, pick it in *Configure → Copy from PBS storage*. The plugin fills in server, datastore, user and
  fingerprint and uses the stored password - you no longer type everything twice. You can still use a separate
  user or API token for the host backup.
- **Port Forwarding shows the guest.** Next to the target IP you now see which VM or container it belongs to
  (e.g. *101 npmplus*). If no guest has that address any more, it says *unknown* - handy to spot forwards that point
  nowhere.
- **Fix: cut-off tables.** In *Port Forwarding*, *Login Protection* and *Disk Health* the lower tables were cut off
  on small screens or with many entries. These tabs now scroll.
- **Install guide:** the commands now download the package to `/tmp`. From `/root`, apt showed a harmless notice
  (*Download is performed unsandboxed as root*) - the manual explains it.

## [0.12.1] - 2026-12-06

- **Routes you set up by hand are shown.** If you route addresses yourself (for example with an `up ip route add ...`
  line in `/etc/network/interfaces`), the *Port Forwarding* tab now lists them in a read-only table. They are never
  changed.
- **Warning for 1:1 NAT on an address you already route by hand.** Before, the plugin accepted it silently, and the
  1:1 NAT then took the traffic away from your route. Now the preview warns, and you can only add it with an extra
  checkbox.

## [0.12.0] - 2026-12-05

- **New tab "Backup Coverage".** Shows at a glance which guests are not really backed up: not in any backup job, only
  in a job that is switched off, never backed up, or whose last backup is too old. Everything else is green.

- **Access protection for the reverse proxy.** *Reverse Proxy → Setup → Access protection* sets up a login (user +
  random password) for your proxy hosts. Optionally enter your fixed IP addresses: from there you get in without
  password. New proxy hosts get this protection by default, existing ones via the new *Access* button. Hosts without
  protection are marked in the list. Note: some apps (mobile apps, sync clients) cannot handle this login - leave
  those hosts without protection.

- **Reverse proxy: pick the target from a list.** *Add Host* now offers your VMs and containers with their IP
  addresses, so you no longer have to type the target IP.

- **Reverse proxy: reach the NPMplus admin page from outside (optional).** *Setup → Forward admin UI (port 81)*
  forwards the admin page with a 60-second safety countdown. Only do this with a strong password and two-factor login
  in NPMplus - the page is then reachable for everybody. Safer: an SSH tunnel.

- **Port forwards only from your addresses.** Every port forward can now be limited to certain sender addresses, e.g.
  your fixed IP at home or at work. Everybody else is not forwarded. Change it later with *Allowed sources* in the
  Port Forwarding tab. Also available for the NPMplus forwards (HTTPS only, port 80 stays open for certificates).

- **Save your IP once.** Address fields now have buttons *Insert my addresses*, *Insert current IP* and *Save as my
  addresses* - type your fixed IP once and reuse it everywhere.

- **New tab "Login Protection".** Installs fail2ban with one click and blocks addresses that keep guessing passwords -
  for the Proxmox VE login and for SSH. You see the banned addresses (unban with one click) and the failed logins of
  the last 24 hours. Your home network and your saved addresses are never banned. Set it up on every node that is
  reachable from the internet.

- **NPMplus container: no root password.** The container is created without a root password and without SSH. Open a
  shell on the host with `pct enter <ID>` (the user manual explains it).

- **Fix:** After logging in from the login page, *root@pam* could see *Configure* (Host Backup) and the NPMplus setup
  entries (Reverse Proxy) greyed out until the page was reloaded. Fixed.

- **Login protection, fixed after the first test version:** a specially crafted user name could get any address
  banned, even yours - closed. The SSH protection also sees failed SSH logins when SSH runs in an unusual way. In a
  cluster, saving *my addresses* updates every node, and the "you could lock yourself out" warning checks the right
  address. The list of failed logins needs the same right as the system log. Very large "never ban" ranges are
  refused.

- **Fix:** *Add Host* with access list "none" was refused.

- **Login protection: block more than the login port (optional).** In *Settings* a ban can now block all ports of
  the node and/or the port forwards to your guests (e.g. NPMplus) for the banned address. Both are off by default:
  with *all ports*, a typo that locks you out also takes away SSH. Your cluster nodes are never banned.

- **Additional public IP for a guest (1:1 NAT).** Booked an extra IP address, e.g. at Hetzner? *Port Forwarding →
  1:1 NAT → Add* sends all traffic for this address to one guest in your private network, and the guest uses it to
  reach the internet. No virtual MAC needed. The guest is then fully reachable from the internet - switch on its
  firewall.

- **Additional IPs or a subnet used directly by guests (routing).** *Port Forwarding → Routed public addresses → Add*
  routes an extra IP or a whole subnet from your provider to your private network. The guest then uses the public
  address itself (good for mail servers or VPNs). The preview shows the guest settings. The guest is fully reachable
  from the internet - switch on its firewall.

- **Tidier overview page.** Version and update status fit in one line, the update settings moved behind the gear
  button, and the tools are tiles you can click to open them. At the bottom, one line still tells you what the plugin
  sends to GitHub and how the update check and installation count are set.

- **User manual and test status inside Proxmox VE.** *User manual* and *Test status* on the overview page now open
  in a window, with a table of contents - no internet needed, and always for the version you have installed. The
  manual is now also available in English; the window picks the language of your Proxmox VE interface and has a
  switch for English/German.

- **Tell us what works.** The overview page has new buttons: *Report a problem* and *Give test feedback* open a
  form on GitHub with your versions already filled in. *What's new* now also shows what was checked on the author's test
  host before the release and what was not checked at all (nothing has been proven in production yet) - if you use
  a feature, a short "it worked" helps a lot.

## [0.11.2] - 2026-12-04

- **Security update.** A code review found several ways in which PVE users with limited rights (not `root@pam`) could
  get more power than intended, for example by redirecting the host backup to their own server. These holes are
  closed. If you are the only admin and log in as `root@pam`, nothing changes for you.
- **Some settings are now root@pam only:** Host Backup settings and key export, creating the NPMplus container and
  choosing which container runs NPMplus. Other users see these buttons greyed out.
- **Cluster fix:** *Network Storage*, *Backup Tasks*, *Single Node* and the guest list in *Simple Firewall* now really
  work on the node you selected, not on the node you are logged in to.
- **No more hanging page** when a network share (NFS) stops responding.
- **Updates end green.** The update task no longer ends with a red "received interrupt" error although the update
  worked. You will see this from the next update after 0.11.2.

## [0.11.1] - 2026-12-04

- **Update check also when nobody looks.** The plugin now checks for a new version once a day in the background.
  Switch it off with *Check for updates daily in the background* on the overview page.
- **Clear note about GitHub.** The overview page says what the update check and the usage count send: GitHub sees the
  IP address of your host (like with every download); the author only sees public download numbers.

## [0.11.0] - 2026-12-04

- **Anonymous installation count (you can switch it off).** Once a day the update check also downloads a tiny file
  from GitHub, so the author can see roughly how many installations exist. Nothing about you or your host is sent.
  Switch it off with *Count this installation* on the overview page.
- **Port forwards you set up by hand are shown.** If you forward ports yourself (for example with `iptables` lines in
  `/etc/network/interfaces`), the *Port Forwarding* tab now lists them. They are never changed. If you try to forward
  the same port again, you get a warning, because only one of the two rules would work.
- **Try new versions early (optional).** On the overview page you can set the update channel to *Beta*. You then also
  get test versions (release candidates such as 0.11.0-rc1). Keep *Stable* on hosts you rely on.
- **Release notes in the plugin.** *What's new* on the overview page shows this summary and the technical changes of
  the newest version.
- **Easier copy and paste for Community Scripts.** The command is shown in a window, with a hint on how to paste it
  into the node shell (right-click → Paste, Shift+Insert or Ctrl+Shift+V).
- **Clearer update task.** The update task now tells you in advance that it usually ends with "received interrupt"
  while the installation still finishes, and it no longer leaves its download folder behind.

## [0.10.1] - 2026-12-04

- **Safer updates.** Before installing an update, the plugin checks the checksum of the download. If it does not match,
  nothing is installed.
- **More reliable undo.** Fixed a rare problem where the automatic undo of the safety net could give two changes the
  same ID.
- **Test versions first.** New versions are now published as test versions (release candidates) first and tested on a
  real host before the final release.

## [0.10.0] - 2026-12-03

- **Safety net against locking yourself out.** The Network Wizard, the firewall *Lockdown* and port forwards on the main
  network interface show a preview first. After applying, you have 60 seconds to click *Keep changes* - otherwise the
  host undoes the change by itself, even if your browser lost the connection.
- **Update from the plugin.** The overview page shows if a new version is available and installs it with one click
  (root only, package installation).
- **Reverse Proxy:** NPMplus can run in a private network behind the host, and one click forwards ports 80/443 to it.
- **Port Forwarding:** pick the target guest from a list instead of typing its IP.
- **IP Overview** shows the address a guest really uses (also for DHCP).
- **Backup Tasks:** stopping a hung backup also removes its half-written files.
- **Community Scripts:** browse the catalog of community-scripts.org and copy the install command. The plugin never runs
  a script by itself.
- Many fixes, e.g. the Reverse Proxy showed a running container as stopped, and network storages could not be
  reconnected.
