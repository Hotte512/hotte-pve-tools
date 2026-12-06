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
