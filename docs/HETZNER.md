# Guide: Proxmox VE on a Hetzner dedicated server with Hotte Lab Tools

This guide takes a freshly installed Proxmox VE 9 host at Hetzner (dedicated / root server, managed in the Robot) to a
setup where guests run in a private network, web services are reachable via HTTPS with Let's Encrypt
certificates, and the host itself is protected. Everything except the Robot settings and the optional vSwitch is done in
the Proxmox VE web interface with the tabs of Hotte Lab Tools.

At the end you have:

- a private network `vmbr1` for your guests with internet access (NAT) and routed IPv6,
- a reverse proxy (NPMplus) in a container that publishes web services on ports 80/443 with certificates,
- the Proxmox VE web interface under your own domain with a valid certificate,
- login protection (fail2ban) for the web interface and SSH,
- optionally: additional public IPv4 addresses for single guests, and a vSwitch between several servers.

> **Status:** Hotte Lab Tools is an alpha project. Each step that can cut your connection shows a preview first and
> reverts itself after 60 seconds unless you confirm it (see [Safety net](#safety-net-before-you-start)). Still: have
> the Hetzner console access ready before you start, and do not try this first on a server that already runs
> important services. This guide is not affiliated with or endorsed by Hetzner.

The details of each tab are in the [user manual](MANUAL.md). This guide only shows the path through them for Hetzner.

**Contents**

1. [What is different at Hetzner](#what-is-different-at-hetzner)
2. [Prerequisites](#prerequisites)
3. [Safety net before you start](#safety-net-before-you-start)
4. [Step 1 - Install the plugin](#step-1---install-the-plugin)
5. [Step 2 - Protect the host](#step-2---protect-the-host)
6. [Step 3 - Create the private network](#step-3---create-the-private-network)
7. [Step 4 - First guest in the private network](#step-4---first-guest-in-the-private-network)
8. [Step 5 - Reverse proxy for web services](#step-5---reverse-proxy-for-web-services)
9. [Step 6 - Other ports](#step-6---other-ports)
10. [Step 7 - Additional public IPv4 addresses (optional)](#step-7---additional-public-ipv4-addresses-optional)
11. [Step 8 - Several servers with a vSwitch (optional)](#step-8---several-servers-with-a-vswitch-optional)
12. [If something goes wrong](#if-something-goes-wrong)
13. [Further reading](#further-reading)

Example values used here (replace them with your own):

| What | Example |
|---|---|
| Main IPv4 of the server | `203.0.113.10` |
| IPv6 network of the server | `2001:db8:1234::/64`, host address `2001:db8:1234::2` |
| Private network for guests | `10.10.10.0/24`, host `10.10.10.1` |
| Private IPv6 part for guests | `2001:db8:1234:0:1::/80`, host `2001:db8:1234:0:1::1` |
| Additional single IPv4 | `203.0.113.20` |
| Additional IPv4 subnet | `198.51.100.8/29` |
| Your domain | `example.com` |
| Your own public IP at home/office | `192.0.2.50` |

---

## What is different at Hetzner

A dedicated server at Hetzner does not sit in a normal LAN. Four things matter for Proxmox VE:

1. **MAC filter on the uplink.** The switch port of your server only accepts traffic from the server's own MAC address.
   A guest that is bridged directly to the uplink bridge (`vmbr0`) and sends with its own MAC is treated as abuse,
   and Hetzner can block the server. So: **never attach a guest to `vmbr0`** unless it has a virtual MAC from the
   Robot (see [Step 7](#step-7---additional-public-ipv4-addresses-optional)). This guide puts all guests in a private
   network instead, where they leave the host with the host's MAC.
2. **One public IPv4.** By default you get one IPv4 address. Guests therefore share it via NAT; incoming connections
   reach them through port forwards or the reverse proxy.
3. **Additional IPv4 addresses and subnets are routed to the main IP.** They are not "on the wire" like in a LAN. The
   host has to pass them on to the guest, either with 1:1 NAT or with a route. Both are in the *Port Forwarding* tab.
4. **IPv6 is a routed /64.** Hetzner routes the whole /64 to your server; the IPv6 gateway is always `fe80::1`. The host
   can pass a part of it to the guests, without NAT.

The Robot also offers a **firewall** in front of the server. It is stateless (it does not track connections) and has at
most 10 rules per direction. You can use it as an extra layer, but you do not need it for this guide; see
[Step 2](#step-2---protect-the-host).

## Prerequisites

- A Hetzner dedicated server with **Proxmox VE 9** installed and its network working: the main IPv4 and the IPv6
  address on the bridge `vmbr0`, gateway set. Hetzner's own tutorial
  [Install and Configure Proxmox VE](https://community.hetzner.com/tutorials/install-and-configure-proxmox_ve/)
  describes the installation (via `installimage` with Debian and the Proxmox packages, or with the Proxmox VE ISO
  from the Rescue System). Stop there after the installation: you do not need its routed or bridged guest setup,
  this guide replaces it.
- Login as `root@pam` in the web interface (`https://203.0.113.10:8006`) and SSH access as `root`.
- Access to the [Robot](https://robot.hetzner.com/) and a way in if the network fails: the Rescue System or a
  KVM console (can be requested in the Robot). Know how to reach it **before** you start.
- For [Step 5](#step-5---reverse-proxy-for-web-services): a domain whose DNS you can edit.
- Your own public IP address (e.g. from `https://ifconfig.me`) - useful for exceptions and restrictions.

## Safety net before you start

Three actions in this guide can cut your connection to the host: the **Network Wizard**, **Lockdown** in *Simple
Firewall* and **port forwards on the uplink** (`vmbr0`). For each of them the plugin

1. shows a **preview** of exactly what changes (network config, nftables rules, firewall lines),
2. asks for a second confirmation,
3. starts a **60-second countdown**. If the web interface still works, click **Keep changes**. If you do nothing - for
   example because the connection is gone - the host restores the previous configuration by itself. The timer runs on
   the host as a systemd timer, not in the browser.

A reboot during the countdown stops the timer: then nothing is reverted. Details and the emergency commands are in
[If something goes wrong](#if-something-goes-wrong).

---

## Step 1 - Install the plugin

Open a shell on the host as `root` (SSH, or *Datacenter → your node → Shell*). Look up the current version at
[Releases](https://github.com/Hotte512/hotte-pve-tools/releases/latest) and use it in place of `0.12.2`:

```bash
cd /tmp
wget https://github.com/Hotte512/hotte-pve-tools/releases/download/v0.12.2/hotte-pve-tools_0.12.2_all.deb
apt install ./hotte-pve-tools_0.12.2_all.deb
```

Reload the web interface in the browser (Ctrl+Shift+R). In the menu of your node there is now an entry **Hotte Lab
Tools** at the end of the list, with the tools below it.

The plugin checks once a day on GitHub for updates and counts installations anonymously; both can be switched off in
the gear menu of the overview page. See the [manual, section 2.2](MANUAL.md#22-check-version-and-update-overview).

## Step 2 - Protect the host

A server at Hetzner is on the internet from the first minute. Port 8006 (web interface) and 22 (SSH) get login
attempts all the time. Do this before anything else.

### Step 2.1 - Save your addresses

Several dialogs have the buttons *Insert current IP* and *Save as my addresses*. Save your fixed public address(es)
once, e.g. in *Login Protection → Settings → Never ban*: click *Insert current IP*, check that it is your public IP
(`192.0.2.50`), then *Save as my addresses*. From then on *Insert my addresses* fills it in everywhere.

If your provider at home changes your IP regularly, still save it - but do not rely on it for restrictions that could
lock you out.

### Step 2.2 - Login Protection (fail2ban)

*Hotte Lab Tools → Login Protection → Install and enable.* The node installs fail2ban from the Debian sources and
switches it on for the Proxmox VE login (GUI and API) and SSH. Defaults: 5 failed attempts within 10 minutes →
banned for 60 minutes. Your saved addresses, private networks and the node itself are never banned.

Optional under *Settings → A ban blocks*: *Also forwarded traffic* - then a banned address can no longer reach your
forwarded services either (e.g. the reverse proxy from Step 5).

### Step 2.3 - Restrict the management (optional)

If you have a **fixed** public IP, you can allow the web interface and SSH only from there:
*Simple Firewall → Lockdown*, *Only from* `192.0.2.50/32`. Read the warning in the dialog and in the
[manual, section 2.6](MANUAL.md#26-simple-firewall) first:

- Lockdown only takes effect when the Datacenter firewall is switched on (*Datacenter → Firewall → Options*).
- Test it with a second browser window before you click *Keep changes*.
- If your IP changes, you are locked out until you use the Hetzner console.

Without a fixed IP, skip Lockdown. Login Protection, strong passwords and two-factor authentication
(*Datacenter → Permissions → Two Factor*) are then your protection.

**Robot firewall instead or in addition?** The Robot firewall filters before the traffic reaches your server and also
covers traffic to guests and additional IPs. Because it is stateless, it needs an explicit rule for return traffic
(TCP with the `ack` flag to ports 32768-65535), otherwise outgoing connections of the host and the guests break.
Activating it without rules blocks all incoming traffic. If you use it, set it up carefully with the
[Hetzner firewall documentation](https://docs.hetzner.com/robot/dedicated-server/firewall/) and keep port 80 and 443
open for Step 5.

## Step 3 - Create the private network

*Hotte Lab Tools → Network Wizard → Create private NAT network.*

| Field | Value |
|---|---|
| New bridge | `vmbr1` (suggestion) |
| IPv4 of the host (CIDR) | `10.10.10.1/24` |
| Uplink (public) | `vmbr0` (preselected: the interface with the default route) |
| Internet access | on (masquerading via the uplink) |
| Hairpin NAT | on (guests reach your public services via the public IP and domain) |
| IPv6 of the host (CIDR) | `2001:db8:1234:0:1::1/80` (optional, see below) |

*Next* shows the change to `/etc/network/interfaces` and the NAT rules. *Apply*, confirm, and click *Keep changes*
when the countdown appears.

The wizard creates the bridge without a network card, so nothing new appears on the Hetzner uplink and the MAC filter
is not touched. Guests in `10.10.10.0/24` go to the internet via the host's main IP (masquerading).

**IPv6:** Hetzner routes your whole /64 to the server. Do not give the bridge the whole /64 - it is already on `vmbr0`.
Take a smaller part, e.g. the /80 `2001:db8:1234:0:1::/80`. The wizard then switches on IPv6 forwarding and keeps
the automatic IPv6 configuration of `vmbr0` working (`accept_ra=2`). Guests get public IPv6 addresses from this /80,
without NAT. They are directly reachable from the internet on IPv6 - give them a firewall (guest firewall in Proxmox VE
or inside the guest).

## Step 4 - First guest in the private network

Create a container or VM as usual and give it a network card on `vmbr1`:

| Setting | Value |
|---|---|
| Bridge | `vmbr1` |
| IPv4 | `10.10.10.10/24`, gateway `10.10.10.1` |
| IPv6 (optional) | `2001:db8:1234:0:1::10/80`, gateway `2001:db8:1234:0:1::1` |
| DNS | e.g. Hetzner's resolvers or a public resolver |

There is no DHCP server on `vmbr1`, so use static addresses. Check in the guest: `ping -c3 1.1.1.1` and, with IPv6,
`ping -c3 2606:4700:4700::1111`.

*Hotte Lab Tools → IP Overview* lists all guests with their addresses. The dialogs in the next steps offer the guests
from there, so you rarely have to type an IP.

## Step 5 - Reverse proxy for web services

All web services share ports 80 and 443 of the main IP. A reverse proxy in its own container receives them and
passes each domain to the right guest. The plugin uses NPMplus (a fork of Nginx Proxy Manager) for this.

### Step 5.1 - Create the NPMplus container

*Hotte Lab Tools → Reverse Proxy → Setup → Create NPMplus LXC* (only as `root@pam`):

- **Network:** *Private only*. Bridge `vmbr1`, IP and gateway are pre-filled (next free address, gateway
  `10.10.10.1`). The installer downloads packages, so the private network needs internet - which Step 3 set up.
- Storage and CT ID as you like.

The installation runs as a task and takes a few minutes.

### Step 5.2 - Create the NPMplus admin account

The NPMplus web interface (port 81) is in the private network and not reachable from the internet. Open it through an
SSH tunnel from your computer (the button *Open NPMplus* shows the exact command):

```bash
ssh -L 8081:10.10.10.2:81 root@203.0.113.10
```

(`10.10.10.2` stands for the private IP of the NPMplus container; the tab shows it.)

Then open `https://localhost:8081/` in the browser, create the admin account, and switch on 2FA for it if you like.
For the plugin, create a **second** account without 2FA in NPMplus and enter it under *Setup → NPMplus Login* -
the plugin cannot log in with 2FA.

### Step 5.3 - Forward ports 80 and 443

*Port forward 80/443* forwards both ports from `vmbr0` to the NPMplus container and switches on hairpin NAT. Preview,
confirm, *Keep changes*.

The host's web interface stays on port 8006 and SSH on 22; they are not affected.

### Step 5.4 - DNS

At your DNS provider, create the records for each service, pointing to the main IP:

```text
app.example.com.   A      203.0.113.10
pve.example.com.   A      203.0.113.10
```

For IPv6 you can add `AAAA` records later; the port forward from Step 5.3 is IPv4 only.

### Step 5.5 - Publish a service

*Add Host*: domain `app.example.com`, target `http` + the guest (pick it in *Guest*) + its port, tick *SSL* and
*Force HTTPS*. NPMplus gets the certificate from Let's Encrypt.

If the service is only for you, protect it: *Setup → Access protection* creates an "IP or password" list - visitors
from your saved addresses get straight in, everyone else has to log in. New hosts get it preselected.

### Step 5.6 - Web interface under your domain

*Proxmox VE Route* creates the proxy host `pve.example.com` → web interface of the node (`https://10.10.10.1:8006`)
and, with *Node certificate* ticked, also orders a Let's Encrypt certificate for the node itself. You need an ACME
account first: *Datacenter → ACME → Accounts → Add*.

After that `https://pve.example.com` opens the web interface with a valid certificate. Protect this route with
*Access protection* too: logins through the proxy are not limited by Login Protection, because the node only sees the
proxy container as the sender.

## Step 6 - Other ports

Services that are not HTTP (game servers, WireGuard, SSH of a guest) get a port forward:
*Port Forwarding → Port forwards → Add*. Presets help, e.g.:

- *SSH on 2222 → 22*: `ssh -p 2222 root@203.0.113.10` reaches the guest.
- *WireGuard*: UDP 51820 to the VPN guest.

*Only from* restricts a forward to your addresses. Ports the host itself uses (22, 8006, 3128, 5900-5999,
60000-60050) are refused on `vmbr0` unless you tick *I know what I am doing* - use another public port instead.

Forwarded traffic goes straight to the guest; the host firewall does not filter it. Protect the guest itself.

## Step 7 - Additional public IPv4 addresses (optional)

Some services need their own public address: a mail server, a second web server on 443, VoIP. Order an additional IP
or a subnet in the Robot (*Server → IPs*). **Do not** request a separate MAC for the ways below - the address is then
routed to your main IP, which is what the plugin needs. Do **not** configure the address on the host either.

Three ways, from simplest to most involved:

| Way | When | Where |
|---|---|---|
| **1:1 NAT** | The guest keeps its private IP; all ports of the additional IP go to it, and it goes out with that IP. | *Port Forwarding → 1:1 NAT → Add*: `vmbr0`, `203.0.113.20`, guest `10.10.10.20` |
| **Routing** | The guest needs to see the public address itself (mail, VPN, VoIP), or you have a whole subnet. | *Port Forwarding → Routed public addresses → Add*: `203.0.113.20` or `198.51.100.8/29`, bridge `vmbr1` |
| **Bridged with virtual MAC** | The guest sits directly on `vmbr0`, like a separate server. | Not done by the plugin, see below |

**Routing - guest settings:** IPv4 `203.0.113.20/32`, gateway `10.10.10.1` (the host on `vmbr1`). In a Proxmox VE
container just enter it like this. In a VM the gateway is not in the guest's own network, so it has to be "on-link",
e.g. with Netplan `on-link: true`. With a routed subnet all addresses of it are usable, including network and broadcast.

**Bridged with virtual MAC:** In the Robot, click the small icon next to the additional IP to get a separate MAC. Give
the guest a network card on `vmbr0` with exactly this MAC, the additional IP and the gateway Hetzner shows for it. Only
works for single additional IPs, one MAC each. Hetzner's
[additional IP documentation](https://docs.hetzner.com/robot/dedicated-server/ip/additional-ip-adresses/) describes
it. A guest on `vmbr0` with any other MAC triggers the MAC filter.

In all three cases the guest is directly on the internet with all ports: switch on its firewall.

## Step 8 - Several servers with a vSwitch (optional)

A Hetzner vSwitch connects several dedicated servers in a private layer-2 network, e.g. for a Proxmox VE cluster, for
backups between servers or for guests that talk to each other. The plugin does not set it up; it is done in the Robot
and in the Proxmox VE network settings.

1. **Robot:** *Server → vSwitches*: create a vSwitch with a VLAN ID between 4000 and 4091 (e.g. `4000`) and add the
   servers. Changes take a few minutes.
2. **Proxmox VE, on each server:** *System → Network → Create → Linux VLAN*: name `enp0s31f6.4000` (your network
   card + `.` + VLAN ID), **MTU 1400**. Hetzner requires the lower MTU on the vSwitch.
3. Either give the VLAN interface an address directly (e.g. `10.20.0.1/24`, `10.20.0.2/24` on the second server), or
   create a bridge for guests: *Create → Linux Bridge*, name e.g. `vmbr4000`, port `enp0s31f6.4000`, MTU 1400,
   address `10.20.0.1/24`. Guests on this bridge also need MTU 1400 (network card setting *MTU*).
4. *Apply Configuration*, then check with `ping 10.20.0.2` from the first server.

Use a network that does not overlap with `vmbr1` (here `10.20.0.0/24` next to `10.10.10.0/24`).

With the plugin on several servers:

- Install it on every server (Step 1). Port forwards, NAT, Login Protection and the private network are per node.
- In a cluster where each server has its own public IP, give each node its own NPMplus (since version 0.13.0):
  *Reverse Proxy → Setup → Create NPMplus LXC*, *Used for: only this node*. Each node then forwards its own ports 80/443 to its own proxy.
- If you build a cluster over the vSwitch, read the [manual, section 3](MANUAL.md#3-operation-in-a-cluster-eg-2-nodes)
  about quorum with two nodes.

## If something goes wrong

- **During the countdown:** do nothing. After 60 seconds the host restores the previous state. Reload the page and
  log in again.
- **Locked out by fail2ban:** from another IP, the Hetzner console or the Rescue System:
  `fail2ban-client unban --all`.
- **Locked out by Lockdown:** at the console `pve-firewall stop`, then fix the rule in *Simple Firewall*.
- **A change is waiting and the GUI is not reachable:** at the console
  `ls /var/lib/pve-homelab-tools/rollback/` and `sh /var/lib/pve-homelab-tools/rollback/<id>/revert.sh`.
- **Hetzner sent an abuse notice about unknown MAC addresses:** a guest is on `vmbr0` without a virtual MAC. Stop it
  and move it to `vmbr1`.
- **Network completely broken:** boot the Rescue System in the Robot, mount the system disk and repair
  `/etc/network/interfaces`; the previous version of a wizard change is in
  `/var/lib/pve-homelab-tools/rollback/<id>/files/` as long as it was not confirmed.

Problems with the plugin itself: [open an issue](https://github.com/Hotte512/hotte-pve-tools/issues/new/choose).

## Further reading

- [User manual](MANUAL.md) - every tab in detail.
- Hetzner: [Install and Configure Proxmox VE](https://community.hetzner.com/tutorials/install-and-configure-proxmox_ve/),
  [additional IP addresses](https://docs.hetzner.com/robot/dedicated-server/ip/additional-ip-adresses/),
  [network configuration Debian/Ubuntu](https://docs.hetzner.com/robot/dedicated-server/network/net-config-debian-ubuntu/),
  [vSwitch](https://docs.hetzner.com/robot/dedicated-server/network/vswitch/),
  [firewall](https://docs.hetzner.com/robot/dedicated-server/firewall/).
- Proxmox VE: [network configuration](https://pve.proxmox.com/wiki/Network_Configuration).
