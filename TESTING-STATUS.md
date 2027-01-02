# Test status of Hotte Lab Tools

**Please read this as a limited check, not as a guarantee.** Hotte Lab Tools is alpha software. Before a release,
the new features are tried on **one single test host** of the author (Proxmox VE, one node, no real workload) with
harmless test settings. "Checked" below means only that - **no feature has been proven in production yet**, and
many setups (clusters, other hosters, other hardware, other network layouts) were never tried. Use it on hosts you
can reach via a console, and keep backups.

**You can help:** if you use a feature, please tell us whether it worked - also (and especially) if it simply worked,
and in which setup. Use *Give test feedback* on the overview page (*Hotte Lab Tools* in the node menu) or
[open a test feedback issue](https://github.com/Hotte512/hotte-pve-tools/issues/new?template=test_feedback.yml).
Thank you!

---

## [0.14.0]

Checked on: the author's single test host only (Proxmox VE 9.3.1, one node, no cluster, no production use).

*Scheduled Tasks* was tried through the API and in the browser with a few harmless jobs: list, add, change, pause, resume,
delete, wrong schedules, a crontab changed in between, warnings, both confirmations, backups, and an API token that is
refused. The jobs themselves were not waited for. *DNS Aliases* was tried with invented names in the hosts file of the
test host and one public name: create, address change through the timer, name gone (last address stays), private address refused,
alias still used by a rule, remove. The firewall of the test host is switched off, so no real traffic was checked.

A user reported from a nested 2-node test cluster (rc1): installation and 1-click update on both nodes worked, and another node
took over the DNS Aliases when the responsible one was off (with 2 nodes only after quorum was restored by hand).
The problems found there are corrected in rc2. On the test host all tabs, two *Add* dialogs and a sample preview window were looked at
in the dark theme, some also in the light one; the message for an older plugin version was simulated.

The new check before a plugin update (rc3) was tried in the browser while another program held the package lock (clear message,
nothing installed), followed by a normal update. The interrupted installation was only simulated with a copy of the package database.

Not checked at all yet - feedback especially welcome:
- **DNS Aliases with a real dyndns name and the firewall switched on**: does the rule let you in after your address has changed?
- **The corrections of rc2 on a cluster**: does DNS Aliases show the selected node, and does *Resolve now* run there?
- DNS Aliases with IPv6 names.
- **Scheduled Tasks** on hosts with many own jobs, crontabs of other users or unusual lines: is everything shown correctly?
- Everything listed under 0.13.0 below that is still open.

---

## [0.13.0]

Checked on: the author's single test host only (Proxmox VE 9.3.1, one node, no cluster, no production use). A
second, harmless container was linked as the node's own NPMplus for a short time and removed again: status, refusals,
fallback to the cluster-wide NPMplus and the dialogs were looked at through the API and in the browser.

The fixes in rc2 (network storage, host backup, automatic rollback) were checked on the same test host only with
small test cases against the changed code (including taint mode), the automatic smoke test and the rollback test
script. The test host has no NFS/CIFS storage and no PBS. For rc3, the new share check was tried against a real
NAS on the network (a missing SMB share, a missing NFS export, a host that is off) and with a temporary storage entry
pointing to a missing share. After updating to rc3, the author also saw the right reason in the *Problem* column
for an SMB share that had been removed on the server. Separately, the author ran one host backup to a real PBS in
their own setup, and it finished; nothing else of the host backup was tried there.

The guest list per storage (rc4) was checked through the API on the test host with a temporary storage entry and two
test guest configurations that were never started; the test host has no real network storage.

The new *Community Scripts* source switch (rc6) was tried on the test host through the API (old cached catalog,
no cache, GitHub list fresh and from its cache) and looked at in the browser there.

The new default source of *Community Scripts* (rc7, the scripts index of community-scripts.org) and the script
details read from GitHub were tried on the test host through the API (index, old source name, GitHub list, details
for several script types, a script that does not exist, a rejected name, the details cache) and looked at in a
browser there. Nothing of it was tried on a cluster or on other nodes. The web interface address and the description
from the app's GitHub page (rc8) were tried the same way for a handful of scripts; in a sample of 40 LXC scripts 35 had
an address and 28 a GitHub link, so some scripts show neither.

The final 0.13.0 has the same program code as rc8. The author used the test version for a while without noticing a further problem,
and nobody reported one - but only very few people used the test versions.

Not checked at all yet - feedback especially welcome:
- **Community Scripts with the new index source and *GitHub file list***: does the list look complete, do the
  commands start the right script, do the details (OS, privileged/unprivileged, tags, links) match the script, and are
  many logos missing?
- **The *Guests* column with real network storages** (iSCSI, LVM on iSCSI, Ceph, NFS/SMB) and in a cluster -
  are all guests found, and is anything missing or wrong?
- **Network Storage with a real NFS or CIFS server going away and coming back** - does the tab show *stale*, and does
  *Reconnect* bring it back (or say clearly why not)?
- **Host Backup against a real PBS**: restore, retention (prune), encryption, the new restore folder and the exclude
  patterns (`/.cache`).
- **Clusters with one NPMplus per node** - this is what the feature is for, and the author has no cluster to try it.
  Especially: two nodes with an own NPMplus each, a node without (uses the cluster-wide one), and moving a container
  to another node.
- Creating a new NPMplus container with *Used for: only this node*.

Everything listed as not checked for 0.12.2 and older is still open as well.

## [0.12.2]

Checked on: the author's single test host only (Proxmox VE 9.3.1, one node, no cluster, no production use), with a
disabled dummy PBS storage pointing to a documentation address (no real PBS), removed afterwards. Tried through the
API: the storage list (without passwords), saving with the storage password, refusals for another user, a missing
password and an unknown storage, and that *Test connection* really uses the storage password. The dialog was looked
at in the browser. The scrolling fix for *Port Forwarding*, *Login Protection* and *Disk Health* was looked at in
a small browser window. The new *Guest* column in *Port Forwarding* was looked at in the browser with two containers.
A pve-manager update was simulated by reinstalling the same pve-manager version: the package
trigger put the two GUI patches back automatically. A real pve-manager version upgrade has not been tried yet.

Not checked at all yet - feedback especially welcome:
- *Copy from PBS storage* with a **real PBS and a real backup run**, with a user or API token that was
  set up for the guest backups (rights for backup type *host* and for pruning).
- A real PBS storage with a **namespace** or with **encryption** (the host backup keeps its own key).
- Clusters (the storage list is the same on all nodes, the host backup settings are per node).

Everything listed as not checked for 0.12.1 and 0.12.0 is still open as well.

## [0.12.1]

Checked on: the author's single test host only (Proxmox VE 9.3.1, one node, no cluster, no production use), with
harmless test routes to documentation addresses that were removed afterwards. The list of routes outside the plugin
and the refusal of a 1:1 NAT entry for an address that is already routed by hand were tried through the API; the new
table was looked at in the browser.

Not checked at all yet - feedback especially welcome:
- The **warning in the 1:1 NAT preview** window in the browser (the check itself was tried through the API).
- Hosts with **many routes** (VPN, SDN/EVPN, policy routing with extra tables): the table could get long and show
  routes you do not care about.
- Routes you set by hand on a **real additional IP** from a provider.

Everything listed as not checked for 0.12.0 is still open as well.

## [0.12.0]

Checked on: the author's single test host only (Proxmox VE 9.3.1, one node, no cluster, no production use),
installed as .deb package and updated from the plugin. The new features were tried through the API and in the browser
with harmless test settings - no real traffic from the internet, no real users. Not yet used on a production host.

Not checked at all yet - feedback especially welcome:
- **Clusters with several nodes**: *Login Protection* on another node, *my addresses* updating every node, the
  Reverse Proxy when NPMplus runs on another node.
- **Real additional public IPs from a provider** (e.g. Hetzner additional IP or subnet) with *1:1 NAT* or *Routed
  public addresses* - the test host has none, only test addresses were used. Also a **VM** (not a container) with a
  routed address.
- *Routed public addresses* after a **reboot** of the host and after changing the bridge under *System → Network*
  (the route should come back by itself).
- **Access protection** on a proxy host with a real Let's Encrypt certificate (only tried on a host without
  certificate).
- Creating a **new NPMplus container** (the end of the task log).
- **Login Protection** with SSH started by socket activation, and *Also forwarded traffic* together with port
  forwards to many guests.
- The new **overview page** and the **manual window** in the dark theme, on small screens, and for users with fewer
  rights than root.
