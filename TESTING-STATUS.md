# Test status of Hotte Lab Tools

What was tested before a release - and what was **not**. Every version is tested on a real Proxmox VE host before it
is released, but one test host cannot cover every setup.

**You can help:** if you use a feature from a *Not tested yet* list, please tell us whether it worked - also (and
especially) if it simply worked. Use *Give test feedback* on the overview page (*Hotte Lab Tools* in the node menu) or
[open a test feedback issue](https://github.com/Hotte512/hotte-pve-tools/issues/new?template=test_feedback.yml).
Thank you!

---

## [0.12.0]

Tested on: one Proxmox VE 9.3.1 node (no cluster), installed as .deb package and updated from the plugin. Every new
feature was tested through the API and in the browser, with harmless test settings only.

Not tested yet - feedback welcome:
- **Clusters with several nodes**: *Login Protection* on another node, *my addresses* updating every node, the
  Reverse Proxy when NPMplus runs on another node.
- **Real additional public IPs from a provider** (e.g. Hetzner additional IP or subnet) with *1:1 NAT* or *Routed
  public addresses* - the test host has none. Also a **VM** (not a container) with a routed address.
- *Routed public addresses* after a **reboot** of the host and after changing the bridge under *System → Network*
  (the route should come back by itself).
- **Access protection** on a proxy host with a real Let's Encrypt certificate (tested on a host without certificate).
- Creating a **new NPMplus container** (the end of the task log).
- **Login Protection** with SSH started by socket activation, and *Also forwarded traffic* together with port
  forwards to many guests.
