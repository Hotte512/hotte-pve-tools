# Contributing

Thanks for your interest in **Hotte Lab Tools for Proxmox VE**. Help is welcome: testing, bug reports,
documentation and code.

The project is an early alpha and is maintained by one person in their spare time, so answers may take a few days.

## Reporting problems and review findings

- **Security problems:** please report them privately via
  [Report a vulnerability](https://github.com/Hotte512/hotte-pve-tools/security/advisories/new), not as a public issue.
- **Bugs:** use the issue form *Report a problem*. Plugin version, PVE version and the relevant lines from
  `journalctl -u pvedaemon -u pveproxy` help a lot.
- **Code review findings:** one issue per finding, with the file and line, what goes wrong and how to reproduce it.
  Findings from AI-assisted reviews are welcome too; please say so and check that the problem is real before
  reporting it.
- **Questions and ideas:** [Discussions](https://github.com/Hotte512/hotte-pve-tools/discussions).

## Testing

Test feedback is the most valuable help right now. [TESTING-STATUS.md](TESTING-STATUS.md) lists what has and has not
been checked per version, [docs/TESTING.md](docs/TESTING.md) has the step-by-step test plan. Especially wanted:

- **Clusters** (nothing is checked on a cluster yet): plugin on every node, update per node, Reverse Proxy with the
  NPMplus container on another node, Firewall Lockdown, Login Protection with *My addresses*.
- **Host Backup** against a real Proxmox Backup Server (backup, prune, encryption, restore, timer).
- **Storage Reconnect** with real NFS/SMB storage (e.g. TrueNAS) that goes away and comes back.

Please test on a test system first, never on production. Use the issue form *Give test feedback*.

## Pull requests

Please open an issue first for anything larger than a small fix, so we can agree on the approach before you spend
time on it.

- Keep pull requests small and focused on one topic.
- Code, comments, commit messages and documentation in English. `docs/HANDBUCH.md` is the German manual: if you
  change something users see, update `docs/MANUAL.md` and leave a note, the German text can follow.
- Update `CHANGELOG.md` (section `[Unreleased]`) and, if users notice the change, `WHATS-NEW.md` in plain words.
- `bash tests/perl-check.sh` must pass (it also runs in CI), and `node --check www/*.js` for GUI changes.
- By contributing you agree that your contribution is licensed under the project license, AGPL-3.0-or-later.

### Things that are easy to get wrong

- **Taint mode:** `pvedaemon` and `pveproxy` run Perl with `-T`. Values read from files, `/proc`, JSON configs or
  directory listings are tainted and must be untainted (regex capture) before they reach `run_command`, `kill`,
  `unlink`, `mkdir` and similar. `pvesh` runs without `-T` and does **not** show these errors: test write paths over
  the HTTPS API (e.g. with a temporary API token), and run `bash tests/smoke-test.sh` on the host.
- **`protected => 1`:** everything that needs root (`pct`, `qm`, `nft`, `systemctl`, `/etc/pve/priv`) must be
  protected, otherwise it runs in `pveproxy` as `www-data`.
- **Permissions:** every API method needs a `permissions` entry. Anything that effectively gives root on the host
  is additionally limited to `root@pam` (`_require_root_pam`).
- **ASCII only** in `PVE/API2/HomelabTools.pm`; non-ASCII literals arrive double-encoded in the GUI.
- **Lockout protection:** changes that can cut off access (network, firewall, forwards on the uplink) go through
  Safe Apply (preview + automatic rollback).
- **GUI:** escape user input with `Ext.htmlEncode`, confirm destructive actions, and do not evaluate user or runtime
  values in an `Ext.define` class body.

## Getting started

- `README.md` explains the modules and the file layout, `docs/API.md` the REST endpoints.
- Install from a checkout on a test host with `bash install.sh install`, remove with `bash install.sh uninstall`.
- `bash build-deb.sh` builds the `.deb` package into `dist/`.
