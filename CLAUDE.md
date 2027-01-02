# CLAUDE.md — Hotte Lab Tools for Proxmox VE (`hotte-pve-tools`)

Name gewählt 2026-11-27. Interne Kennungen bleiben bewusst `homelab`/`pve-homelab-tools` (Marker, API-Pfad
`/homelab-tools`, `/etc/pve/homelab-tools/`, `PVE.homelab`), damit bestehende Installationen kompatibel bleiben.
„Proxmox“ nur als „for Proxmox VE“ verwenden (Marke).

GUI-Plugin für **Proxmox VE 9.x**, das HomeLab-Funktionen als zusätzliche Tabs in der Node-Ansicht einbaut.
Stand: **v0.12.0-rc1** (2026-12-05: Backup Coverage, NPMplus-Zugriffsschutz, Quell-Einschränkung für Forwards, Meine Adressen, Login-Schutz/fail2ban), danach Bug-Review + Security-Audit (rc2) und optionaler Bann-Umfang alle Ports/Forwards (rc3), danach 1:1-NAT und Routing für Zusatz-IPs (rc4), Teststand + Rückmelde-Knöpfe (rc5); letzte finale Version v0.13.0 — Code gegen den Quellcode von pve-manager 9.3.1 geprüft (github.com/proxmox/pve-manager),
**teilweise auf dem Testhost geprüft** (was offen ist: Abschnitt „Bekannte Probleme“) → `docs/TESTING.md`,
`tests/smoke-test.sh`, `tests/safe-apply-test.sh`.
Release-Stand 2026-12-05 (abends): **v0.12.0 ist „latest“** (veröffentlicht auf Nutzerwunsch nach einer ersten öffentlichen Vorstellung,
damit die README-Installation per `wget` funktioniert); Testhost per 1-Klick-Update (`pvesh`) von rc6 auf 0.12.0, Task OK,
Smoke-Test 55/55, Beta-Kanal, Zählung an. **Ohne** die geplanten Prüfungen TESTING 87, 90 und 98 (Cluster) – bleiben offen
(TESTING-STATUS nennt Cluster als ungeprüft); Issue-Formulare einmal angemeldet auf GitHub ansehen (Nutzer).
2026-12-06: **v0.12.1-rc1** (Nutzerwunsch): Routen außerhalb des Plugins anzeigen + 1:1-NAT-Prüfung dagegen (TESTING 104).
2026-12-07: **v0.12.2-rc1** (Nutzerwunsch): Host Backup übernimmt einen PBS-Speicher aus PVE (TESTING 105); Doku: `.deb` aus `/tmp` installieren. rc2: Scroll-Fix. rc3: Spalte *Guest* in Port Forwarding (TESTING 106).
2026-12-10: **v0.12.2 war „latest“** (Nutzerwunsch, enthält 0.12.1, das nur als rc erschien).
2026-12-28: **v0.13.0 final** (Nutzerwunsch, Code = rc8, keine Fehlermeldungen). Ungeprüft: NPMplus je Knoten im
Cluster, Host-Backup-Restore/Prune/Verschlüsselung, NFS/SMB-Ausfall (TESTING-STATUS `[0.13.0]`).
2026-12-29: **v0.14.0-rc1** (Nutzerwunsch): Tabs *Scheduled Tasks* (cron, TESTING 114) und *DNS Aliases* (DynDNS in Firewall-Aliasen, TESTING 115).
2027-01-02: **v0.14.0-rc2** nach Issues 3-5 (Trevor, 2-Knoten-Cluster): dunkles Theme, `proxyto` bei DNS Aliases, `errText` (TESTING 116).
**rc3** (2027-01-02, Anlass: abgebrochenes System-Update auf einem Live-Knoten): `_check_apt_ready` (`apt-get check`) vor dem Update-Task (TESTING 117).
**rc4** (in Arbeit, nicht veröffentlicht): Installer-Farben nur im echten Terminal (`-t 1` **und** `TERM` nicht `dumb`, apt gibt dpkg immer ein Pseudo-Terminal).
**Beim finalen 0.14.0** (Nutzer-OK 2026-12-29): README-Modultabelle (nach Version sortiert) *Login Protection* und *Backup Coverage*
von „New“ auf „Active“ setzen, Installationsbefehle in README/HANDBUCH/MANUAL auf 0.14.0.
2026-12-19: **v0.13.0-rc1** (Nutzerwunsch): ein NPMplus je Knoten neben dem clusterweiten (TESTING 107).
2026-12-19: Discussion #2 (Trevor, will im nested 2-Node-Cluster testen, nannte PBS/Storage/Rollback ohne Details) →
eigenes Review per Agenten, kleine Fixes als **0.13.0-rc2** (TESTING 108, CHANGELOG `[0.13.0]` *Fixed*). Nutzer hat
ein echtes PBS-Host-Backup gemacht (eigene Umgebung, nicht Testhost): Backup lief, Restore/Prune/Verschlüsselung offen.
Größere Punkte aus dem Review noch offen, siehe „Offen aus dem Review 2026-12-19“.
**rc6** (2026-12-19, Nutzer meldete „Catalog is empty (500)“): community-scripts.org hat die öffentliche PocketBase-API
geschlossen (200 mit `totalItems` 0; upstream Issue community-scripts/ProxmoxVE#19500, Maintainer: wegen
Seiten mit fragwürdigen Absichten/Urheberrecht, Integrationen sollen sich auf deren Discord melden). Fix: klare Meldung,
Quelle `source=github` (Dateiliste per git-trees-API) umschaltbar, kein HTTP 500 mehr (TESTING 111). Private Kopie des
letzten vollen Katalogs (876 Skripte, 2026-12-10) liegt **außerhalb des Repos** in `U:\Dokumente\ClaudeCode\IT\PVETools-data\`
(nie committen oder ausliefern; Upstream will keine Spiegel). GUI-Prüfung im Browser noch offen.
**rc7** (2026-12-19): die Maintainer boten auf Discord den Skript-Index `https://community-scripts.org/api/scripts-index`
für Integrationen an (**Bedingung: das Projekt nennen**, Tab + Doku tun das). Neue Standardquelle `index`, dazu
`community-scripts-details` (Skript-Kopf von GitHub). TESTING 112.
**rc3** (Nutzer, Live-Host pve3: SMB-Freigabe auf dem Server entfernt → `NT_STATUS_BAD_NETWORK_NAME`, Reconnect hatte
das Stale-Mount ausgehängt und konnte nicht neu mounten): `_storage_probe` (Logik wie PVE `check_connection`, mit Grund)
vor dem `umount`, Spalte *Problem*; `storage-status` ist dafür `protected` (liest `/etc/pve/priv/storage/<id>.pw`).
**rc4** (Nutzerwunsch): Tab Network Storage zeigt alle Netzwerk-/SAN-Speicher (`_storage_is_network`) mit Spalte
*Guests*: `_storage_guest_usage` liest die aktuellen Abschnitte aller Gast-Configs aus pmxcfs (nie den Speicher,
also auch bei hängendem Mount sicher), `_storage_backup_jobs` liest `jobs.cfg`; Filter per `VM.Audit`, Laufstatus holt
die GUI aus `/cluster/resources`. Reconnect nur nfs/cifs (`reconnect`-Feld). TESTING 110.

Sprache mit dem Nutzer: Deutsch, kurz und direkt. Code, Kommentare, Commits und Doku: Englisch.
**Ausnahme: Benutzerhandbuch `docs/HANDBUCH.md` (Deutsch)** – bei jeder Änderung an Bedienung, GUI oder Installation mitpflegen,
**zusammen mit der englischen Fassung `docs/MANUAL.md`** (seit 2026-12-05, Nutzerentscheidung „A“: beide pflegen,
im GUI nach PVE-Sprache gewählt; gleiche Gliederung/Nummern, Englisch zuerst, Deutsch im selben Commit).

**Doku-Pflicht (Wunsch des Nutzers, 2026-12-03):** Jede Änderung pflegt im selben Commit `CHANGELOG.md`
(Abschnitt `[Unreleased]` bzw. die neue Version), **`WHATS-NEW.md`** (seit 2026-12-04: gleiche Abschnitte, kurz und in
einfacher Nutzersprache, Englisch, nur was Nutzer merken), diese `CLAUDE.md` (Architektur, Regeln, offene Punkte) und
je nach Thema `docs/HANDBUCH.md` + `docs/MANUAL.md`, `docs/API.md`, `docs/TESTING.md`, `README.md`.

**Testhost:** PVE 9.3.1 mit dem Plugin als .deb; Zugangsdaten nur lokal beim Betreuer (nicht im Repo).
Nur ungefährliche Tests (kein echtes Aussperren); Rollback nur mit harmlosen Änderungen prüfen.
GUI-Pfad testen über die HTTPS-API mit temporärem Token (`pveum user token add root@pam <name> --privsep 0`,
danach wieder löschen) – **nicht nur `pvesh`**, siehe Taint-Regel.

## Architektur

- **Backend:** ein Perl-Modul `PVE/API2/HomelabTools.pm` (`PVE::RESTHandler`), eingehängt als Subclass unter
  `/api2/json/nodes/{node}/homelab-tools/*`.
- **Frontend:** ExtJS-7-Panels in `www/*.js`, je Modul eine Datei. Jede Datei registriert ihren Tab per
  `Ext.define(..., { override: 'PVE.node.Config' })` und ruft nach `callParent()` `PVE.homelab.addNodeTab(me, {...})`
  auf (`www/00-HomelabCommon.js`, wird per Dateiname zuerst geladen). Nie `me.items.push` nach `callParent`:
  `PVE.panel.Config` löscht `me.items` und baut das Menü über `insertNodes()`.
- **Installation:** `install.sh install|uninstall|status|repatch` patcht zwei PVE-Dateien, jeweils als Block zwischen
  `BEGIN/END pve-homelab-tools`-Markern (Uninstall entfernt nur die Blöcke). Backups `.distrib-pve-homelab-tools`
  nur als Notfallkopie:
  - `/usr/share/pve-manager/index.html.tpl` → `<script>`-Tags vor `</head>` (nach pvemanagerlib.js), bei jedem Lauf neu
  - `/usr/share/perl5/PVE/API2/Nodes.pm` → Block direkt vor `package PVE::API2::Nodes;`, also am Ende von
    `PVE::API2::Nodes::Nodeinfo` (= `/nodes/{node}`). Installer prüft danach, dass `Nodes.pm` lädt, sonst Rollback.
  - Neustart von `pvedaemon` **und** `pveproxy` (protected Calls laufen im pvedaemon).
  - JS-Dateien werden per Wildcard `www/*.js` kopiert (neue Module brauchen keine Änderung am Installer).
  - Nach PVE-Updates (pve-manager) sind die Patches weg → Installer erneut ausführen, beim **.deb** automatisch.
- **Paket (seit 0.9.0):** `build-deb.sh` → `dist/hotte-pve-tools_<ver>_all.deb` (Version aus `install.sh`).
  Payload unter `/usr/share/hotte-pve-tools/`, `postinst configure` ruft `install.sh install`, `prerm remove`
  `install.sh uninstall`, dpkg-File-Trigger (`packaging/debian/triggers`) auf `index.html.tpl`/`Nodes.pm` →
  `postinst triggered` → `install.sh repatch`. `NONINTERACTIVE=1` verhindert Rückfragen. GitHub-Workflow
  `.github/workflows/build.yml` baut bei jedem Push, Release bei Tag `v*`.
- **Release-Ablauf / Vorabversionen (seit 2026-12-04, Nutzerentscheidung):** neue Versionen erst als Vorabversion
  taggen: `v<ver>-rcN` (auch `-betaN`/`-alphaN`), `<ver>` = `PLUGIN_VERSION`. Der Workflow prüft Tag gegen
  `PLUGIN_VERSION` (sonst Abbruch), baut mit `PRERELEASE=rcN` (Paketversion `<ver>~rcN` < `<ver>` für dpkg,
  Dateiname `hotte-pve-tools_<ver>-rcN_all.deb` passend zum Tag) und erstellt das Release mit `--prerelease`.
  `/releases/latest` (Update-Check im Plugin) ignoriert Vorabversionen → Nutzer bekommen sie nicht angeboten.
  Auf dem Testhost prüfen, dann `v<ver>` taggen.
- **Teststand + Rückmeldungen (seit 2026-12-05, Nutzerwunsch):** `TESTING-STATUS.md` (Englisch, Abschnitte
  `## [<ver>]` wie WHATS-NEW: „Checked on“ + „Not checked at all yet - feedback especially welcome“) **bei jedem Release/rc pflegen**.
  **Vorsichtig formulieren (Nutzerwunsch 2026-12-05):** nur ein Testhost, harmlose Testeinstellungen, kein
  Produktivbetrieb – nie „tested“/„works“ als Zusage schreiben
  (Offenes aus TESTING/„Bekannte Probleme“ in Nutzersprache, ohne Testhost-Details). Release-Text bekommt daraus
  `## Test status` (eigener Reiter im GUI). Issue-Formulare `.github/ISSUE_TEMPLATE/` (Feld-IDs `plugin-version`,
  `pve-version` werden per URL vorbelegt – bei Umbenennung `PVE.homelab.issueUrl` anpassen). Übersicht: Knöpfe
  *Report a problem*, *Give test feedback*, *Test status*, *User manual*; Hinweis bei Testversion. Im Repo seit
  2026-12-05 (Nutzerentscheidung): Label `test feedback`, Private vulnerability reporting, Discussions (in `config.yml`
  als „Questions and ideas“ verlinkt).
- **Release-Text (seit 2026-12-04):** Workflow baut ihn mit `packaging/release-notes.sh <tag ohne v>` (Abschnitt
  `[<ver>]`, sonst `[<ver ohne -rcN>]`, sonst `[Unreleased]` aus WHATS-NEW.md, TESTING-STATUS.md und CHANGELOG.md). Überschriften
  `## What's new` / `## Test status` / `## Technical changes` nicht ändern – die GUI teilt daran (`showNotes`, `PVE.homelab.miniMarkdown`:
  erst escapen, dann nur Listen/Überschriften/**fett**/`code`/https-Links). Plugin liefert ihn als `notes` (max. 30000
  Zeichen, im Update-Cache). Alte Releases nachträglich: `gh release edit vX --notes-file <(bash packaging/release-notes.sh X)`.
- **Update-Kanal (Stufe 2, seit 0.11.0):** `/etc/pve/homelab-tools/update-channel.json` `{channel: stable|beta}`
  (clusterweit, fehlt = stable), `POST plugin-update-channel` nur root@pam (API-Tokens sind nicht root@pam). Beta liest
  `/releases?per_page=30` und nimmt die höchste Version (ohne Drafts), `_version_cmp`: alpha < beta < rc, Nummer numerisch,
  Vorabversion < Release. Cache enthält `channel`, Kanalwechsel = neuer Abruf. Worker vergleicht `dpkg-deb` Version
  mit Tag-Version, `-` → `~`. Zurück auf stable stuft nicht herunter.
- **Anonyme Nutzungszählung (seit 2026-12-04, Nutzerentscheidung, Opt-out):** Workflow hängt an jedes Release
  (auch Vorabversionen) das 1-Byte-Asset `ping`. `_usage_ping` lädt es nur beim **automatischen** Abruf in
  `_plugin_update_info` (Cache abgelaufen, kein `force`, kein Fehler): erst `releases/download/v<installiert>/ping`
  (`~rcN` → `-rcN`), sonst `releases/latest/download/ping`; curl 5 s, Fehler ignoriert, **nie** ID/Hostname/Config
  mitschicken. Schalter = `usage_ping` in `update-channel.json` (fehlt = an), `POST plugin-update-channel usage_ping=`
  (root@pam, Datei wird unter `cfs_lock_domain` aus bekannten Schlüsseln neu geschrieben). Auswertung
  `tools/usage.sh`. Grenzen: Schätzung, Cluster-Knoten zählen einzeln, Offline-Hosts fehlen; GitHub aktualisiert
  `download_count` verzögert. Offenlegung in README/HANDBUCH/WHATS-NEW Pflicht; Änderungen daran mit dem Nutzer klären.
  Seit 2026-12-09 (Nutzerwunsch): Workflow `usage-stats.yml` (täglich 03:17 UTC + manuell, `contents: write` nur dort,
  keine fremden Actions) hängt je Release eine Zeile an `usage.csv` im Orphan-Branch `usage-stats`;
  `tools/usage.sh --daily [tage]` zeigt Pings/Downloads je Tag (+ Zeile „now“). Pings/Tag ≈ aktive Knoten (inkl. eigene).
  GitHub deaktiviert Zeitpläne nach 60 Tagen ohne Repo-Aktivität.
- **Täglicher Hintergrund-Check (seit 2026-12-04, Opt-out):** `install.sh` legt `hotte-pve-tools-update-check.{service,timer}`
  an (daily, `RandomizedDelaySec=6h`, Persistent) → `pvesh get /nodes/localhost/homelab-tools/plugin-update --background 1`;
  Uninstall entfernt beide. `background=1`: TTL 20 h (`$UPDATE_TTL_BG`), bei `auto_check` aus kein Abruf. Ohne den Timer
  lief der Check (und der Ping) nur beim Öffnen der Übersicht. GUI zeigt den Hinweis zur GitHub-Verbindung (IP sieht
  GitHub, Autor nur öffentliche Zähler) – bei Änderungen an Update/Zählung mitpflegen.
- **Menü (seit 0.9.0):** alle Tabs unter Gruppen-Eintrag `homelab` („Hotte Lab Tools“, `PVE.homelab.Overview`),
  `addNodeTab` setzt `groups: ['homelab']`. Neue Tabs zusätzlich in `PVE.homelab.overviewTools` in `00-HomelabCommon.js`
  (itemId, Icon, Name, Kurzbeschreibung ≤ 4 Wörter).
- **Übersicht + Doku-Fenster (seit 2026-12-05, Nutzerwunsch):** Kopfzeile mit Kennzeichen (`PVE.homelab.pill`, Details als
  `data-qtip`), Update-Einstellungen im Zahnrad-Menü (menucheckitems, `settingUsage` verhindert Rückkopplung beim Setzen),
  Kacheln nur für Tabs in `savedItems` (Klick = `selectById`), Hilfe-Links unten. *User manual*/*Test status* öffnen
  `PVE.homelab.showDoc` → `GET plugin-docs` (Dateien der installierten Version unter
  `/usr/share/pve-manager/js/homelab/docs/`, kopiert von `install_gui`; .deb: `/usr/share/hotte-pve-tools/docs/`).
  `miniMarkdown(text, opts)` kann Tabellen, verschachtelte Listen, Zitate, Code, Anker; `#anker`-Links nie als echte
  `href` (PVE nutzt den URL-Hash für die Navigation) → `data-hl-anchor`. PVE-Theme setzt `<b>` auf 400 → `font-weight` inline.
  JSON-Ausgabe von Dateiinhalten: erst `Encode::decode('UTF-8', ...)` (sonst Umlaute doppelt kodiert).
- **Persistente Daten** liegen in `/etc/pve/homelab-tools/` (pmxcfs, clusterweit synchron).

## Dateien

```
metadata.json                 Modul-Registry + Version
install.sh                    install | uninstall | status (Marker-Blöcke, Ladeprüfung, Rollback)
PVE/API2/HomelabTools.pm      alle API-Endpunkte (~3300 Zeilen)
www/00-HomelabCommon.js       gemeinsame Helfer (addNodeTab inkl. Rechteprüfung, formWindow, request, showTask, card, previewWindow, safeConfirm/safeCheckPending) – muss zuerst laden
www/StorageReconnect.js       Tab "Network Storage"
www/BackupForceStop.js        Tab "Backup Tasks"
www/SingleNodeMode.js         Tab "Single Node" (Status + HA-Dienste an/aus)
www/SimpleFirewall.js         Tab "Simple Firewall"
www/ReverseProxy.js           Tab "Reverse Proxy"
www/HostBackup.js             Tab "Host Backup" (proxmox-backup-client -> PBS)
www/PortForwarding.js         Tab "Port Forwarding" (nftables DNAT/masquerade, Hairpin, IPv6)
www/NetworkWizard.js          Tab "Network Wizard" (nur GUI: native /network-API + nat-masquerade/nat-options)
www/IpOverview.js             Tab "IP Overview"
www/DiskHealth.js             Tab "Disk Health"
www/Certificates.js           Tab "Certificates"
www/BackupCoverage.js         Tab "Backup Coverage" (nur GUI: native /cluster/backup, included_volumes, Storage-Inhalte)
www/CommunityScripts.js       Tab "Community Scripts" (Katalog, Befehl kopieren, Node-Shell öffnen)
www/ScheduledTasks.js         Tab "Scheduled Tasks" (cron-Übersicht, Editor für die Crontab von root, systemd-Timer)
www/DnsAliases.js             Tab "DNS Aliases" (Datacenter-Aliase folgen DNS-Namen)
www/LoginProtection.js        Tab "Login Protection" (fail2ban: PVE-Login + SSH, Banns, Fehlversuche)
templates/                    PVE-Notification-Templates (homelab-host-backup-*.hbs)
packaging/debian/, build-deb.sh, .github/workflows/build.yml   .deb-Paket
docs/API.md                   REST-Referenz
docs/TESTING.md               Testanleitung für PVE-Testhost
docs/HANDBUCH.md              Benutzerhandbuch (Deutsch, Installation + Bedienung)
docs/MANUAL.md                User manual (Englisch, Übersetzung von HANDBUCH.md, gleiche Gliederung)
docs/HETZNER.md               Anleitung Hetzner Dedicated (nur Englisch, Nutzerentscheidung 2026-12-19) - bei Änderungen an Wizard/NAT/Proxy mitpflegen; nicht bei Hetzner einreichen (dort keine KI-Texte, nichts schon Veröffentlichtes)
tests/smoke-test.sh           automatischer Smoke-Test (auf dem PVE-Host als root)
tests/safe-apply-test.sh      Safe-Apply-Test über HTTPS (harmlose Änderungen, ~6 Min, als root auf dem Host)
README.md, CHANGELOG.md
CONTRIBUTING.md               Beitragsregeln (Befunde als Issues, Testwünsche, PR-Regeln inkl. Taint/protected) - bei Regeländerungen mitpflegen
WHATS-NEW.md                  Nutzer-Changelog (einfache Sprache), gleiche Abschnitte wie CHANGELOG
TESTING-STATUS.md             je Version: getestet / noch nicht getestet (Bitte um Rückmeldung), im Release-Text
.github/ISSUE_TEMPLATE/       Issue-Formulare: bug_report, test_feedback, config (Sicherheit privat)
tools/usage.sh                Nutzungszählung: Downloads des Release-Assets `ping` je Release (gh api), optional Delta per State-Datei, `--daily` = je Tag aus Branch `usage-stats`
packaging/release-notes.sh    Release-Text = WHATS-NEW + CHANGELOG der Version (Workflow, Plugin zeigt ihn an)
```

Aufbau von `HomelabTools.pm`: Index-Methode (Liste der `subdir`s) → je Modul ein Block
`# MODULE: <Name>` mit `register_method`-Aufrufen → `# HELPER FUNCTIONS` → Firewall-Helfer → `1;`.

## Module & Endpunkte

| Modul | Endpunkte | Rechte |
|---|---|---|
| Storage Reconnect | `GET storage-status`, `POST storage-reconnect` | Datastore.Audit / .Allocate |
| Backup Force Stop | `GET backup-status`, `POST backup-kill` (stop\|kill\|clean-locks; `kill` liefert `cleaned_files`) | Sys.Audit / Sys.Modify (+VM.Config.Options auf dem Gast beim Entsperren) |
| Single Node Mode | `GET single-node-status`, `POST single-node-apply` (disable-ha\|enable-ha) | Sys.Audit / Sys.Modify |
| Simple Firewall | `GET firewall-overview`, `POST/DELETE firewall-preset` (scope cluster\|host, source) | Sys.Audit / Sys.Modify |
| Host Backup | `GET host-backup-status/-snapshots/-fingerprint/-key/-pbs-storages`, `POST host-backup-config/-test/-run/-restore` (run/restore = Worker-Task) | Sys.Audit / Sys.Modify auf `/nodes/{node}`; **config/fingerprint/key nur root@pam** |
| Port Forwarding | `GET nat-status`, `POST/PUT/DELETE nat-forward` (PUT = `sources`), `POST/DELETE nat-masquerade`, `POST/DELETE nat-onetoone`, `POST/DELETE nat-route`, `POST nat-options` | Sys.Audit / Sys.Modify auf `/nodes/{node}` |
| Reverse Proxy | `GET proxy-status`, `POST proxy-config`, `GET proxy-routes`, `GET proxy-access-lists`, `POST proxy-access-protection`, `POST proxy-route-access`, `POST/DELETE proxy-route`, `POST proxy-pve-route`, `POST proxy-create-lxc` (Worker-Task, gibt UPID zurück), `GET proxy-network`, `POST proxy-forward` | Sys.Audit / Sys.Modify; **create-lxc und proxy-config ctid/port nur root@pam** |
| Backup Coverage | keine eigenen (native API mit Nutzerrechten) | VM.Audit (Tab), Rest wie PVE |
| IP Overview / Disk Health / Certificates | `GET ip-overview`, `GET guest-ips`, `GET disk-health`, `GET certificates` | Sys.Audit (IP-Listen filtern Gäste nach VM.Audit) |
| Safe Apply (Rollback) | `GET safe-pending`, `POST safe-begin/-arm/-confirm/-revert` | Sys.Audit / Sys.Modify auf `/nodes/{node}` (+ `/` bei kind `firewall`) |
| Plugin Update | `GET plugin-update` (Version + Cache, `force=1`, `channel`, `usage_ping`), `POST plugin-update` (Worker-Task `homelabupdate`, UPID), `POST plugin-update-channel` (`channel` stable\|beta, `usage_ping`, `auto_check`), `GET plugin-docs` (`doc` manual\|manual-de\|test-status) | Sys.Audit / **nur root@pam**; plugin-docs alle Nutzer |
| My Addresses | `GET my-addresses` (+ `client_ip`), `POST my-addresses` | Sys.Audit / Sys.Modify auf `/` (protected) |
| Login Protection | `GET/POST login-protection`, `POST login-protection-install` (Worker `homelabfail2ban`, UPID), `POST login-protection-unban` (protected, proxyto node) | Sys.Audit / Sys.Modify auf `/nodes/{node}` |
| Scheduled Tasks | `GET cron-jobs`, `POST cron-job` (add\|update\|enable\|disable\|delete, `preview`) (protected, proxyto node) | Sys.Audit / **nur root@pam** |
| DNS Aliases | `GET dns-aliases`, `POST/DELETE dns-alias`, `POST dns-alias-run` (Timer) (protected, proxyto node) | Sys.Audit / Sys.Modify auf `/` |
| Community Scripts | `GET community-scripts[?force=1][&source=index\|github]`, `GET community-scripts-details?type=&slug=` (beide protected, proxyto node, Cache 24 h bzw. 7 Tage) | Sys.Audit auf `/nodes/{node}` (Shell-Knopf im GUI: Sys.Console) |

Reverse Proxy (seit 0.7.0): **NPMplus · Hotte** (github.com/Hotte512/NPMplus) in eigenem LXC, Caddy komplett entfernt.
- **Instanzen (seit 0.13.0, Nutzerwunsch 2026-12-19):** clusterweit `npmplus.json` + `npmplus-credentials.json` (wie bisher),
  dazu je Knoten `/etc/pve/homelab-tools/npmplus/<node>.json` + `npmplus-credentials-<node>.json`. Ein Knoten nutzt seine eigene,
  wenn die Datei eine `ctid` hat, sonst die clusterweite. Auswahl über `our $PROXY_NODE` (= `{node}` des API-Pfads, bleibt
  beim Weiterleiten gleich): **jeder Proxy-Endpunkt (und `certificates`, `$proxy_proxyto`) setzt `local $PROXY_NODE =
  $param->{node}`** – neue Proxy-Endpunkte genauso. `_proxy_scope(undef|'node'|'cluster')`, `_proxy_get_config($sc)`,
  `_proxy_save_config($cfg, $sc)`, `_proxy_instances()` (alle, für Login-Schutz). `proxy-config`/`proxy-create-lxc` `scope`,
  `proxy-config remove-node-instance`. Kein Abgleich zwischen Instanzen. Migration eines CT: NAT-Forward bleibt auf dem alten Knoten.
- Config `/etc/pve/homelab-tools/npmplus.json` `{ctid, port}` (Lock `cfs_lock_domain('homelab-tools')`),
  Login `/etc/pve/priv/homelab-tools/npmplus-credentials.json` (0600, nie an die GUI zurückgegeben).
- API-Client `_npm_api()`: `pct exec <ct> -- sh -c $NPMPLUS_API_SH` → curl auf `https://127.0.0.1:<port>/api`.
  Login-JSON und Body kommen per stdin (nie in argv). Token gibt NPMplus nur als httpOnly-Cookie
  `__Host-Http-token` → Cookie-Jar `/root/.pve-homelab-tools.cookies` im CT, bei 401 neu einloggen.
  Letzte Ausgabezeile = HTTP-Code, `LOGIN<code>` = Login fehlgeschlagen.
- LXC-Erstellung: Worker lädt `install/proxmox.sh` + `install/install.sh` vom gepinnten Commit
  (`$NPMPLUS_INSTALLER_REF`) und startet `proxmox.sh` mit `NONINTERACTIVE=1` + Env-Variablen.
- **Netzwerkwahl beim Erstellen** (`network` = `private` (GUI-Default) | `lan` (API-Default, altes Verhalten) | `both`):
  der Installer legt genau eine NIC an (`net0`, `BRIDGE/IP/GATEWAY/VLAN`, kein Nameserver). `private`: `BRIDGE` =
  `private_bridge`, `IP` = `private_ip` (statisch, Subnetz der Bridge, frei laut `_used_ipv4` = Host-IPs + alle
  statischen `ip=` der LXC/QEMU-Configs aller Knoten), `GATEWAY` = Bridge-Adresse; ohne Masquerade-Regel für das Subnetz
  bricht die API ab (Installer braucht Internet; DHCP auf einer Bridge ohne Ports → Installer wartet 120 s und stirbt).
  `both`: LAN-NIC als `eth0` für den Installer, danach im Worker `pct set <ctid> -net1 name=eth1,bridge=..,ip=..`.
  Private Bridge = Bridge mit IPv4 und ohne Nicht-Gast-Ports (`_host_bridges`, `/sys/class/net/<br>/brif` ohne
  tap/veth/fw*) oder die in `npmplus.json` gespeicherte `private_bridge`. `npmplus.json` enthält zusätzlich
  `network`, `private_bridge`, `private_ip`. `GET proxy-network` liefert Bridges + `suggested_ip` für den Dialog.
- `_proxy_ct_ips` (ersetzt `_proxy_ct_ip`): liest `pct config` (netN bridge/ip, statisch genügt, sonst Live-Abfrage
  je Interface) → `private_ip`/`lan_ip`; `ip` = private bevorzugt (Ziel für Forwards). Der Button „Open NPMplus“ nutzt
  `lan_ip`; bei rein privatem CT erklärt er den SSH-Tunnel. Port 81 nur auf ausdrücklichen Klick (Nutzerwunsch 2026-12-04):
  *Setup → Forward admin UI* = GUI-only über `nat-forward` (Knoten des CT, Vorschau + `rollback=60` auf dem Uplink,
  Pflicht-Häkchen „Passwort + 2FA“, Warnung: keine Quell-IP-Beschränkung, Host-Firewall greift nicht); prüft vorher
  `nat-status` auf eine bestehende Weiterleitung zum Admin-Port. `proxy-forward` selbst leitet nie 81 weiter.
- NPMplus-CT: Installer setzt **kein Root-Passwort** (`/etc/shadow` `*`, gesperrt), kein SSH-Server → Zugang `pct enter`;
  Worker-Log und HANDBUCH sagen das.
- Add Host: Gast-Auswahl aus `guest-ips` des CT-Knotens (ohne den NPMplus-CT, Adressen an `private_bridge` zuerst),
  füllt nur `forward_host`. Access-List-Combo: Wertfeld `acl` statt `id` (ein Record mit leerer `id` bekommt eine
  generierte `extModel...`-ID → „none“ schickte die als Wert).
- **`proxy-forward`** (protected, `proxyto_callback` → CT-Knoten, Sys.Modify): Interface = Default-Route-Interface,
  Ziel = `ip` des CT; ruft `_proxy_forward_apply` (ein `_nat_update`-Lock: Konflikte prüfen/ersetzen, tcp 80+443
  anlegen, Hairpin an). Konflikt (80/443 auf dem Interface zeigen woanders hin) → Fehler mit Liste, `replace=1`
  ersetzt. `preview=1` liefert die nftables-Regeln (Trockenlauf über `_proxy_forward_modify` auf einer Kopie der
  Config), `rollback=N` ruft wie `nat-forward` `_safe_begin('nat', ...)`/`_safe_discard` (Safe-Apply-Modul); die GUI
  nutzt `PVE.homelab.previewWindow` + `safeConfirm` (60 s). `_proxy_forward_apply` = ein `_nat_update`-Lock. NAT-Config ist je Knoten → immer
  `PVE::INotify::nodename()` des CT-Knotens. `proxy-status.forward` = `_proxy_forward_plan` (active/missing/conflict).
- NPMplus hat keinen Default-Admin: Admin wird einmal im NPMplus-UI angelegt, dann Login im Tab eintragen.
- **Proxmox VE Route** (`proxy-pve-route`): Proxy-Host → `https://<node-ip>:8006` mit `npmplus_acme_passthrough`
  (Port 80) und `npmplus_disable_proxy_request_buffering`. Die GUI setzt danach über die **native** API die Domain
  (`PUT /nodes/{node}/config`, `acme=account=..,domains=a;b`, Standalone/http-01 – nicht `acmedomainN`, das ist
  nur für DNS-Plugins) und bestellt (`POST .../certificates/acme/certificate`). ACME-Konto legt der Nutzer selbst
  an (ToS-Bestätigung).
- **Zugriffsschutz** (Nutzerentscheidung 2026-12-04: „IP oder Passwort“): `proxy-access-protection` legt/ändert eine
  NPMplus-Access-List (`satisfy_any` + `allow <ip>` je Eintrag + **`deny all` am Ende** – ohne das lässt nginx bei
  `satisfy any` alle durch; ohne IPs nur Passwort), `pass_auth` false, ein Benutzer. Passwort: 24 Zeichen aus
  `/dev/urandom` (`_random_password`), nur bei Erzeugung **einmal** in der Antwort, nie gespeichert (NPMplus hasht,
  bcrypt → max. 72 Byte). Leeres Passwort beim PUT behält das alte (nur für bekannte Benutzer). IPs per
  `_proxy_parse_allow` (inet_pton, kein /0, max. 32). Default-Liste = `npmplus.json` `default_access_list_id`,
  GUI wählt sie in Add Host/PVE Route vor. Liste nur mit Zertifikat + Force SSL (Backend-Prüfung in `proxy-route`,
  `proxy-pve-route`, `proxy-route-access`). NPMplus-Felder für Hosts: `npmplus_access_list_type`
  `custom` + `npmplus_access_list_ids` (Array, min. 1), ohne Liste `public` + `[]` – **nur die IDs ohne `custom` ignoriert
  NPMplus stillschweigend** (Host bleibt offen, gefunden im Live-Test 2026-12-04); PUT mit Teil-Body geht. ACME-Pfad bleibt frei (eigene location im NPMplus-Template).

**Taint-Modus (gefunden 2026-12-03 auf dem Testhost):** `pvedaemon` und `pveproxy` laufen mit `perl -T`.
Werte aus Dateien (JSON-Configs, `/proc`, Befehlsausgaben) und deren Hash-*Werte* sind tainted; als Argument an
`run_command`/`exec` → `Insecure dependency in exec`. `pvesh` läuft ohne `-T` und sieht den Fehler nicht.
Daher: jeden solchen Wert vor `run_command` per Regex untainten (`($x) = $x =~ /^(\d+)$/`), Fehler nie still
schlucken (mindestens loggen / im Ergebnis melden). Hash-Schlüssel sind nie tainted.
Audit 2026-12-03 (auf dem Testhost mit `perl -T` gemessen): **tainted** sind `file_get_contents`, `file_read_firstline`
(`/proc`), damit auch alle JSON-Werte aus Dateien, `readdir()`-Einträge und `%ENV`. **Clean** sind API-Parameter
(`PVE::RESTHandler` untaintet validierte Params), Befehlsausgaben (`outfunc`), `get_vmlist`, `PVE::Storage::config`,
LXC-/QEMU-Configs. Regex-Captures (`$1`) sind clean, `int($x)` bleibt tainted. Senken: `exec`/`system`
(`run_command`-Argumente), `kill`, `unlink`/`mkdir`/`rename`/`rmdir`, Schreib-`open`; Datei-*Inhalt* und Lesen
mit tainted Pfad sind erlaubt. Zentral: `run_command` in `HomelabTools.pm` ist ein Wrapper um `PVE::Tools::run_command`
(nicht mehr importiert!) und untaintet tainted Argumente per Zeichen-Allowlist; für typisierte Werte zusätzlich
`_untaint_re` / `_untaint_vmid` / `_untaint_int` am Ursprung (z. B. `_proxy_get_ctid`, `_proxy_port`). Neuer Code, der
Dateiwerte an `kill`/`unlink`/`mkdir` gibt, muss selbst untainten. `tests/smoke-test.sh` ruft alle GET-Endpunkte per
HTTPS mit Temp-Token auf und vergleicht mit `pvesh` (fängt Taint-Fehler); Schreib-Endpunkte unter Taint nur per
`perl -T`-Snippet gegen die Helfer testen (`-I<dir>` mit dem geänderten Modul, `$ENV{PATH}` setzen).
Weitere Fallen: `lxc-info -H` behält die Labels (`State:`, `IP:`); `PVE::Storage::storage_path` gibt es nicht
(Mountpoint = `$scfg->{path} // "/mnt/pve/$sid"`).

Community Scripts (seit 0.10.0, nur Katalog – **führt nie etwas aus**):
- Nutzerentscheidung: Katalog + Befehl kopieren + Node-Shell öffnen, **keine unbeaufsichtigte Ausführung** (kein
  Worker, kein `qm`/`pct`/`bash`-Aufruf mit Skript-Inhalt). PVE-termproxy kann keinen eigenen Befehl starten
  (`cmd` nur login|upgrade|ceph_install) → GUI öffnet nur `PVE.Utils.openDefaultConsoleWindow(true, 'shell', undefined, node)`.
- Datenquelle: öffentliche PocketBase-API `https://db.community-scripts.org` (`script_scripts`, `script_categories`,
  nicht versioniert → tolerant parsen, jedes Feld längenbegrenzt/zeichengeprüft, Unbekanntes verwerfen). Das GitHub-Repo
  hat keine JSON-Metadaten mehr. Fehlerhafte Antworten (sporadisch 400/500) → 3 Versuche. Abruf per LWP im Prozess
  (kein exec, kein Taint-Problem, Datacenter-`http_proxy` wie beim Update); `fields=` hält die Antwort klein (~1,3 MB für ~890 Skripte, 2 Seiten à 500).
- Cache `/var/cache/hotte-pve-tools/community-scripts.json` (24 h, atomar per rename, knotenlokal → deshalb `protected`).
  `force=1` wird bei Cache < 60 s ignoriert (Rate-Limit). Bei Abruffehler: alter Cache mit `stale`+`error`.
  `PVE::Tools::file_get_contents` hat Standard-Limit 32 KB → für den Cache explizit 32 MB übergeben.
- Befehl wird serverseitig gebaut (`_cs_command`): `bash -c "$(curl -fsSL <raw-base>/<dir>/<datei>.sh)"`; dir je Typ
  lxc→ct, vm→vm, pve→tools/pve, addon→tools/addon, turnkey→turnkey; Datei = `install_methods[].script` (kann schon
  `ct/…`/`vm/…`/`tools/…` enthalten) sonst `<slug>.sh`; Alpine ohne eigenes Skript → Präfix `var_os=alpine `.
  Slug/Pfad nur `[a-z0-9._/-]`, kein `..`. `is_dev`-Skripte liegen im Repo `ProxmoxVED` (geprüft 2026-12-03: ~860 von
  865 URLs 200; 4 dev-Skripte + `alpine-openbao` sind upstream inkonsistent/404). Deleted und `platforms` ohne `pve`
  werden verworfen, `is_disabled` bleibt (Flag, keine Befehle).
- **Skript-Index (seit 0.13.0-rc7, Standardquelle):** Die PocketBase-API ist seit 2026-12-19 zu (upstream
  ProxmoxVE#19500); die Maintainer boten `https://community-scripts.org/api/scripts-index` an (Bedingung: Projekt
  nennen). `source` = `index` (Default; `api` bleibt als alter Name) | `github`. Ein Abruf, Cache 24 h
  `community-scripts-index.json` (der alte `community-scripts.json` wird nach dem ersten erfolgreichen Abruf gelöscht),
  liefert slug, name, type, status, resources; deleted verworfen, disabled markiert, Kategorien = Skripttypen, Logos aus
  dem Namen geraten (selfh.st, ~70 % Treffer, sonst aus). Der alte PocketBase-Code und `api_closed` sind entfernt.
  `GET community-scripts-details` (protected, proxyto node, Sys.Audit): liest den Kopf der Skriptdatei von
  raw.githubusercontent.com (nur Regex, nie ausgeführt), Cache 7 Tage je Skript in `community-scripts-details/`;
  `found` 0 = gelistet ohne Skriptdatei (z. B. `freebsd-vm`). GUI lädt die Details bei Auswahl; Spalten Category/Updated
  entfernt. **rc8:** Details auch `web_scheme/port/path` (Schlusszeile „Access it using the following URL“) und
  `github_description` (Beschreibung des App-Repos per `api.github.com/repos/<owner>/<repo>`, GUI nennt die Quelle –
  Nutzerwunsch: nicht als Text von community-scripts ausgeben); Cache-Einträge mit `v` < 2 werden neu gelesen.
  Stichprobe 40 LXC: Adresse 35, GitHub-Link 28. Hinweise/Standard-Logins gibt es nur upstream (Nutzer fragt dort an,
  Optionen: Felder im Index, Endpunkt je Skript, Seite beim Klick lesen nur mit OK; iframe unmöglich: `X-Frame-Options:
  DENY`). Der Rest dieses Absatzes (rc6) beschreibt nur noch die GitHub-Quelle.
- **Katalog geschlossen (seit 2026-12-19, 0.13.0-rc6):** die alte PocketBase-API liefert `totalItems` 0 (inzwischen
  entfernt, siehe rc7). Parameter `source` = `github`. `_cs_fetch_github`: ein Aufruf der GitHub-git-trees-API (`main`, recursive);
  `ct/*.sh`→lxc, `vm/*.sh`→vm, `turnkey/*.sh`, `tools/pve/*.sh`→pve, `tools/addon/*.sh`→addon, Slug = Dateiname, Typ =
  Kategorie, Befehl über denselben `_cs_command`, Zusatzfeld `source_url`; keine Beschreibung/Logos/Ressourcen/Hinweise/
  disabled. Eigener Cache `community-scripts-github.json` (24 h, gleiche `force`-Regeln); Felder `source_kind`,
  `truncated`. Testhost: 846 Skripte (748 LXC, 24 VM, 37 Add-ons, 36 PVE tools, 1 TurnKey). GUI: Umschalter *Source*
  (Browser-State `hotte-cs-source`), Statuszeile/Detailbereich erklären die Schließung, bei GitHub Warnung + Link.
  Nicht mitliefern: der Katalog gehört nicht ins Paket (Upstream will keine Spiegel).
- Lizenz MIT (Katalogdaten/Skripte), Hinweis „nicht verbunden mit community-scripts“ und Root-Warnung im Tab Pflicht.
  Logos nur per Hotlink (jsdelivr/selfh.st) aus dem Browser, lazy, nicht gebündelt.
- Kopieren (seit 0.11.0): *Copy command* und *Open Shell* (kopiert vor dem Öffnen, Clipboard braucht den Fokus der
  Seite) zeigen den Befehl markiert in einem Fenster + Einfüge-Hinweis: im xterm.js-Fenster fügt Strg+V meist nicht
  ein (Rechtsklick, Shift+Einfg, Strg+Shift+V). Nutzer meldete 2026-12-04: kopiert, aber Einfügen ging nicht; uBlock
  Origin hatte etwas geblockt (vermutlich die Logos) – im Browser nachprüfen.

Login-Schutz (seit 2026-12-05, Nutzerwunsch, Block `# MODULE: Login Protection` vor My Addresses):
- fail2ban je Knoten. Debian-Paket (`fail2ban` 1.1 auf trixie) bringt `jail.d/defaults-debian.conf` mit (`banaction =
  nftables`, `[sshd]` mit `backend = systemd` an). Unsere Datei heißt `zz-hotte-pve-tools.conf`, damit sie danach gelesen
  wird; sie setzt je Jail `ignoreip` (**nicht** `[DEFAULT]`, sonst ändert sie fremde Jails) und maxretry/findtime/bantime
  (`jail.local` des Nutzers gewinnt). `[sshd]` bekommt `journalmatch = _SYSTEMD_UNIT=ssh.service + _COMM=sshd +
  _COMM=sshd-session` (= Default aus Debians `filter.d/sshd.conf`; `defaults-debian.conf` überschreibt ihn ohne
  `sshd-session`). OpenSSH 10 loggt als `sshd-session` in Unit `ssh.service` → Debians Default trifft auf Standard-Hosts
  über die Unit trotzdem (per `fail2ban-regex` mit Temp-Filtern geprüft 2026-12-05; die Review-Aussage „sah nie etwas“
  war falsch). Unser Zusatz hilft nur bei anderer Unit (Socket-Aktivierung). Bann gilt für `port = ssh` (22).
- Filter `hotte-pve`: `^\s*(?:\S+ )?pvedaemon\[\d+\]: authentication failure; rhost=(?:::ffff:)?<ADDR> user=`, journalmatch
  `_SYSTEMD_UNIT=pvedaemon.service`, `usedns = no`. **Verankert** (Security-Audit 2026-12-05): ohne `^` lieferte ein
  Benutzername oder eine geloggte VM-Beschreibung mit `... rhost=<ip> user=` eine beliebige Adresse zum Sperren (auf dem
  Testhost nachgestellt). Nur das erste `rhost=` nach dem Präfix zählt; nichts hinter `user=` auswerten. `\s*` = Logdateien
  (`fail2ban-regex <datei>`), im Journal steht der Hostname davor. Das `::ffff:`-Präfix muss weg, sonst landet die Adresse im IPv6-Set und der Bann
  greift nicht. Die pam-Zeile (`IPCC.xs`) hat denselben Text, matcht aber wegen `pvedaemon[` nicht → 1 Treffer je Versuch.
  Test: `fail2ban-regex systemd-journal /etc/fail2ban/filter.d/hotte-pve.conf`.
- Werte aus der JSON-Datei landen in der fail2ban-Config → jeder Wert wird beim Lesen erneut geprüft (Zahlen per Regex,
  Adressen per `_proxy_parse_allow`, Liste nochmal per Regex), kein Freitext. Vor dem Reload `fail2ban-client --test`,
  bei Fehler alte Dateien zurück.
- Immer ignoriert: Loopback und die Adressen des NPMplus-CT auf diesem Knoten (PVE vertraut keinem X-Forwarded-For, über
  die Proxy-Route sieht pvedaemon den CT als Client → sonst sperrt ein Angreifer den Proxy für alle). Folge: Logins über
  den Proxy begrenzt fail2ban nicht (Doku sagt: Access protection).
- `my-addresses` POST wendet den Schutz auf **jedem** Knoten mit `ignore_mine` neu an (lokal direkt, andere per
  `pvesh create /nodes/<n>/homelab-tools/login-protection`, Knotenname per Regex untaintet); Meldung nennt Erfolg/Fehler.
  `journalctl --grep` gibt nicht immer in Zeitordnung aus → `last` per Vergleich.
- Schreiben (POST, Install-Worker, my-addresses-Hook) unter `_lp_locked` (`/run/lock/hotte-pve-tools-login.lck`).
  *Never ban* nur bis /8 (IPv4) bzw. /16 (IPv6) (`_lp_too_broad`, auch beim Lesen gefiltert).
- `GET login-protection`: `recent_failures` (Adressen + probierte Benutzernamen) nur mit `Sys.Syslog` (`$rpcenv->check(..., 1)`),
  sonst `recent_failures_hidden`. Param `client`: die GUI holt `client_ip` aus `my-addresses` des eigenen Knotens (mit
  `proxyto` sähe der Zielknoten nur den weiterleitenden Knoten), ungültig → Aufrufer-Adresse.
- **Bann-Umfang** (Nutzerwunsch 2026-12-05, beides optional, aus): `all_ports` → `nftables[type=allports]`, `forwards` →
  zweite Aktion mit eigenem Set in Kette `f2b-forward` (Hook `forward`, nach DNAT, Quelle = Angreifer). Jede Variante hat
  eigenes `actname` (`hotte-port`/`hotte-allports`/`hotte-forward`): fail2ban hält eine Aktion pro Name. **fail2ban 1.1
  `reload` mit geänderten Aktionen ließ die Jails ohne wirksame Aktion (Schutz aus, auf dem Testhost gesehen)** →
  `_lp_apply` vergleicht die `action`-Zeilen alt/neu und macht dann `systemctl restart fail2ban` (Bans aus der DB).
  Aktionen starten bei fail2ban erst beim ersten Bann (`f2b-table` fehlt bis dahin). Cluster-Knoten-IPs
  (`get_members`) stehen immer auf der Ausnahmeliste. Ohne Option bleibt `banaction` des Nutzers (Debian: nftables).
- Bekannte Grenze (akzeptiert): CT mit DHCP → seine aktuelle Live-IP steht auf der Ausnahmeliste.
- Uninstall des Plugins lässt fail2ban + Dateien aktiv (wie NAT). Testhost hat fail2ban seit 2026-12-05.
- Ideen: Benachrichtigung bei Bann (PVE::Notify), Lockdown-Quelle = Meine Adressen.

Scheduled Tasks (seit 0.14.0, Nutzerwunsch „mit Schutz, doppelte Frage“):
- Geschrieben wird **nur** die Crontab von root über `crontab -u root <datei>` (nie direkt in `/var/spool/cron`, nie
  `/etc/crontab`/`cron.d`; `/etc/cron.d/vzdump` ist von PVE generiert), nur root@pam. Ablauf unter `$CRON_LOCK`: Digest (sha1 von `crontab -l`),
  eigener Parser, `crontab -n`, Backup (max. 20), Schreiben, Gegenlesen. Aus = Präfix `#disabled# `. Befehle nie loggen (Passwörter).
- Befehle aus nicht weltlesbaren Dateien nur für root@pam (`hidden`). Doppelter Schutz im GUI: Vorschau mit Pflicht-Häkchen (bei `level=error`
  zusätzlich `root` tippen), dann Yes/No. `_cron_hints` erkennt nur typische Fälle, nie als Sicherheitsprüfung darstellen.

DNS Aliases (seit 0.14.0, Nutzerwunsch):
- PVE-Aliase und -Regeln nehmen nur Adressen (`parse_ip_or_cidr`) → `hotte-pve-tools-dns.timer` (5 Min, `ConditionPathExists` auf
  `dns-aliases.json`, leer = Datei gelöscht) ruft `dns-alias-run`; geschrieben wird über `PVE::API2::Firewall::ClusterAliases` (Lock + Format von
  PVE), verglichen mit dem echten Alias, nicht mit unserem Stand. Namensauflösung per `getent` (nimmt also auch `/etc/hosts`).
- `node` in der Datei arbeitet, andere nur wenn er offline ist (`get_members`). Fehler → letzte Adresse bleibt. `_dns_bad_address`
  lehnt Loopback/Link-Local/Multicast immer ab, private nur mit `private`. `local_network` nie (Lockdown).
- `PVE::Firewall`/`PVE::API2::Firewall::Aliases` nur per Laufzeit-`require` (keine Stubs in der CI).
- Ideen: Port-Forward-`sources` und „Meine Adressen“ mit DNS-Namen; Namen mit mehreren Adressen als IPSet.

Weitere Regeln (seit 0.8.0):
- **root@pam-only (Security-Audit 2026-12-04, 0.11.2):** Was praktisch Root auf dem Host gibt, prüft zusätzlich zur
  `permissions`-Angabe `_require_root_pam('<was>')` im Code (API-Tokens sind nie root@pam): Host-Backup-Einstellungen,
  -Fingerprint, -Schlüsselexport (Pfade + Server = Exfiltration von `/etc/shadow`, `authkey.key`), `proxy-create-lxc`
  (Installer aus GitHub als root, `installer-ref`), `proxy-config` mit ctid/port, Plugin-Update/-Kanal. GUI graut die
  Knöpfe für andere Nutzer aus (`Proxmox.UserName !== 'root@pam'`). Neue Endpunkte dieser Art genauso behandeln.
  Wechselt der NPMplus-CT, löscht `_proxy_save_config` den gespeicherten Login. `backup-kill` mit `upid` nur für Tasks
  aus `/var/log/pve/tasks/active`, deren PID `_is_vzdump_argv` erfüllt; Entsperren braucht `VM.Config.Options`.
  Daten aus Gästen (Agent, `ip -j`) begrenzen (`$GUEST_OUT_MAX`, Zeitbudget in `_ip_guest_rows`). Keine `stat()`/`-d`
  auf Netzwerk-Mounts in pveproxy (`_is_mounted` nur `/proc/mounts`, `_is_stale` per `timeout stat`).
  CI: Workflow standardmäßig read-only, nur Job `release` hat `contents: write`, Actions per SHA gepinnt.
- **protected vs. pveproxy:** nicht-protected Calls laufen in pveproxy als `www-data`. Alles, was root braucht
  (`pct`, `qm guest`, `smartctl`, `nft`, `systemctl enable`, `/etc/pve/priv`), muss `protected => 1` haben.
- **Knotenlokales** (Host Backup, NAT, IP Overview, Disk Health, seit 0.11.2 auch storage-*, backup-*, single-node-*,
  firewall-overview) hat `proxyto => 'node'`; Reverse Proxy nutzt
  `proxyto_callback` → Knoten des NPMplus-CT (`get_vmlist`). Plugin muss auf allen Knoten installiert sein.
- **Firewall-Presets:** Tag `(homelab-preset:<id>)` im Regelkommentar (bleibt beim Neuschreiben durch PVE erhalten),
  Erkennen/Entfernen nur über den Tag. Lockdown = Alias `local_network` (PVE fügt ihn immer ins `management`-IPSet
  ein) + `policy_in: DROP`; vorherige Policy in `/etc/pve/homelab-tools/firewall-state.json`.
- **Host Backup:** Restore-Ziel seit 0.13.0 `/var/lib/pve-homelab-tools/host-backup-restore` (nie unter einem
  Standard-Backup-Pfad); pxar-`--exclude` gilt relativ zu jedem Archiv (`/.cache`, nicht `/root/.cache`) - so in der GUI
  erklärt (unbestätigt gegen echten PBS, TESTING 108). Config `/etc/pve/homelab-tools/host-backup/<node>.json`, Secret/Key in `/etc/pve/priv/homelab-tools/`
  (Key erst in `/run` erzeugen, pmxcfs kann kein chmod). Timer `pve-homelab-host-backup.timer` ruft
  `pvesh create /nodes/<node>/homelab-tools/host-backup-run` (Task im Log). Uninstall deaktiviert den Timer,
  Install aktiviert ihn wieder. Secret nur per `PBS_PASSWORD`-Env, nie argv.
  Seit 0.12.2: *Copy from PBS storage* (`host-backup-pbs-storages`, root@pam, ohne Passwörter) füllt die Felder;
  `secret-storage` = Passwort aus `/etc/pve/priv/storage/<id>.pw`, bei jedem Lauf gelesen, Benutzer muss zum Speicher
  passen, eigenes `secret` hebt die Verknüpfung auf. Eigener Verschlüsselungsschlüssel bleibt (nicht der `.enc` des Speichers).
- **Hairpin:** zweite DNAT-Regel je Forward nur für die *expliziten* öffentlichen IPs der Eingangs-Schnittstelle
  (nicht `fib daddr type local`, sonst würde die ACME-Weiterleitung an die private Host-IP:80 umgebogen) +
  `ct status dnat ip saddr <netz> ip daddr <netz> masquerade`. IPs werden bei jedem Apply gelesen.
- **IPv6-Forwarding:** `/etc/sysctl.d/99-pve-homelab-ipv6.conf`, `accept_ra=2` auf dem Uplink; Option in
  `nat/<node>.json` → `options`.
- **Host-Backup-Benachrichtigung:** `PVE::Notify::notify(sev, 'homelab-host-backup', data, {type, hostname})`,
  Templates in `/usr/share/pve-manager/templates/default/` (Installer kopiert sie).
- **Fremde DNAT-Regeln (seit 0.11.0, nur lesen):** `_nat_external_rules` liest `iptables-legacy-save` und
  `iptables-nft-save` **ohne `-t`** (nur vorhandene Tabellen, lädt kein `iptable_nat`-Modul; Abschnitt `*nat`, `-j DNAT`,
  ohne Kette OUTPUT) und `nft -j list ruleset` (Regeln mit `dnat`, nicht `ip pve_homelab_nat`, keine output-Hooks, keine
  `xt`-Regeln = iptables-nft, Doppelte per Schlüssel raus). Negierte Matches = „any“. Überschneidung
  (`_nat_external_conflicts`: Interface inkl. `+`/`*`, Protokoll, Portbereich) → `nat-forward`/`proxy-forward` brechen
  ohne `ignore_external` ab, Vorschau liefert `external[]`. Grund: zwei NAT-Ketten an prerouting/dstnat → nur eine greift,
  Reihenfolge undefiniert. Manuelle Regeln werden nie geändert. Testhost nutzt iptables **legacy**.
- **Fremde Routen (seit 0.12.1, nur lesen, Nutzerwunsch):** `_nat_external_routes` = `ip -j -4 route show table all`,
  nur `unicast`, ohne `proto kernel` (Interface-Netze), ohne eigene `proto 201`, ohne default und Tabelle `local`, max. 200.
  `ip -j` lässt `proto boot` weg (= `up ip route add` aus interfaces) → leer wird `boot`. `nat-status` `external_routes[]`
  (GUI-Tabelle *Routes outside this plugin*). `nat-onetoone`: Route (/8 oder länger, VPN-`0.0.0.0/1` zählt nicht) mit der
  Zusatz-IP → Abbruch ohne `ignore_external`, Vorschau `external_routes[]`. `nat-route` prüfte schon immer gegen alle
  aktiven Routen. Nur aktueller Zustand: Routen einer gerade inaktiven Schnittstelle sieht das Plugin nicht.
- **Quell-Einschränkung (seit 2026-12-05, Nutzerwunsch):** Forward-Feld `sources` (IPv4, max. 32, `_nat_parse_sources`
  über `_proxy_parse_allow`, Netzadresse normalisiert, kein IPv6/`/0`), Regel `iifname .. ip saddr { .. }` per
  `_nat_saddr_match` (prüft Werte aus der JSON-Datei erneut, sie landen in der nft-Datei). Hairpin-Regel bleibt
  uneingeschränkt (interne Netze). `proxy-forward sources` nur für 443 (80 für ACME offen) und nur beim Anlegen: besteht
  443 schon, bricht der Aufruf ab (vorher still ignoriert); Grenzen in der Doku: Port 80 ohne Force SSL, Hairpin, IPv6. „Meine Adressen“:
  `/etc/pve/homelab-tools/my-addresses.json`, GUI-Baustein `PVE.homelab.addressField` (Einfügen/aktuelle IP/Speichern;
  IPv4-Felder behalten gespeicherte IPv6 beim Speichern). Ideen: auch Firewall-Lockdown-Quelle, IPv6-Weiterleitung.
- **NAT:** eigene Tabelle `ip pve_homelab_nat`, Datei `/etc/pve-homelab-tools/nat.nft`, `pve-homelab-nat.service`;
  Änderung wird erst mit `nft -c` geprüft, Config nur bei Erfolg gespeichert. Bleibt nach Uninstall aktiv.
- **1:1 NAT (seit 2026-12-05, Nutzerwunsch „Beides“: erst 1:1-NAT, dann Routing):** `onetoone[]` in `nat/<node>.json`
  (`_nat_onetoone_list` prüft Werte aus der Datei erneut). Reihenfolge in `_nat_ruleset`: 1:1-DNAT (+ Hairpin bei Option)
  **vor** den Forwards, 1:1-SNAT **vor** Masquerade. Haupt-IP des Uplinks immer abgelehnt, andere Host-IPs nur mit
  `force`, fremde DNAT-Regeln auf dem Interface mit `ignore_external`; Rollback wie Forwards (GUI: nur Uplink).
  Bridged mit virtueller MAC (Hetzner) nur Doku, kein Code.
- **Routing (seit 2026-12-05):** `routes[]` in `nat/<node>.json` (`_nat_route_list` prüft erneut), `_nat_apply_routes`
  schreibt `/etc/pve-homelab-tools/routes.sh` (ohne Argument alle + veraltete `proto 201` löschen, mit Interface nur
  dessen Routen) und einmalig den Hook `/etc/network/if-up.d/hotte-pve-routes` (ifupdown2 `addon_scripts_support=1`,
  auf PVE Standard). Kein Eingriff in `/etc/network/interfaces`. Gast: `/32` + Gateway = Bridge-IP (PVE-LXC setzt die
  on-link-Route selbst, `PVE::LXC::Setup::Debian`). Safe Apply sichert `routes.sh`, revert.sh führt es aus bzw. flusht
  `proto 201`. Ablehnung: private Netze, Überschneidung mit allen Host-Routen (`table all`), 1:1, Client-IP, Uplink.
  IPv6-Routing gab es schon (Network Wizard + `ipv6_forward`). Test-Gast: Netns an `vmbr1`, nicht CT 100.
- **Safe Apply (seit 0.10.0, Block `# MODULE: Safe Apply` in HomelabTools.pm):** Schutz vor Aussperren für
  Network Wizard, Firewall-Lockdown und Port-Forwards auf dem Uplink (Schnittstelle mit Default-Route) – **nicht** für
  harmlose Presets, Masquerade, Optionen. Ablauf: Vorschau → zweite Bestätigung → `_safe_begin(kind, node, ...)`
  kopiert die Dateien nach `/var/lib/pve-homelab-tools/rollback/<id>/files/`, schreibt `meta.json` + generiertes
  `revert.sh` (nur konstante Pfade, id/node untainted, `_safe_sh_quote`) und startet einen transienten Timer
  `systemd-run --unit=pve-homelab-rollback-<id>-<expires> --on-active=60s /bin/sh revert.sh` **außerhalb** von
  pvedaemon/pveproxy. GUI-Dialog `PVE.homelab.safeConfirm` (00-HomelabCommon.js, Countdown) → `safe-confirm`
  (Timer stoppen, Snapshot löschen) oder `safe-revert` (`systemd-run --wait`). Regeln:
  - Nur **ein** wartender Rollback pro Knoten (`_safe_lock`), sonst Fehler – sonst würde ein Revert einen
    veralteten Stand zurückspielen.
  - `revert.sh` und `safe-confirm` nutzen dieselbe `flock`-Datei `<id>/lock`; Marker `armed` entscheidet, wer
    gewinnt (Confirm löscht ihn, Revert löscht ihn vor dem Restore). Ohne `files/` beendet sich `revert.sh`.
  - Schreibende Endpunkte bekommen `rollback` (Sekunden, 0 = aus, Default 0 für API-Kompatibilität) und `preview`;
    die GUI sendet immer `rollback=60`. Fehler nach `_safe_begin` → `_safe_abort` (seit 0.13.0, s. u.).
  - Wizard: `safe-begin kind=network timeout=180` als Sicherheitsnetz vor `PUT /network`, nach allen Schritten
    `safe-arm timeout=60` (neue Unit je Arm) → Dialog. Fehler eines Schritts → sofort `safe-revert`.
  - Lockdown läuft **ohne proxyto** auf dem Knoten, der die Anfrage bekommt; Snapshot liegt dort
    (`rollback.node` = `PVE::INotify::nodename()`), cluster.fw wird dort zurückgeschrieben (pmxcfs verteilt).
    Client-IP: `PVE::RPCEnvironment::get()->get_client_ip()` – pveproxy setzt Header `PVEClientIP`, pvedaemon
    (trusted_env) übernimmt ihn. Mit `proxyto` sähe der Zielknoten nur die IP des ersten Knotens → nie für
    Lockdown `proxyto` setzen. Lockdown-Dialog prüft `safe-pending` auf `Proxmox.NodeName`.
  - Uplink-Forwards: TCP-Ports 22, 8006, 3128, 5900-5999, 60000-60050 (`$NAT_CRITICAL_PORTS`, Bereiche per Überlappung)
    nur mit `force`.
  - `revert.sh` sammelt Fehler (`fail`) in `<id>/errors`, schreibt dann `failed` (+ `reverted`) und endet mit 1;
    `safe-pending` → `state=failed`. Fehler nach `_safe_begin` → `_safe_abort` (vergleicht die Dateien: unverändert =
    verwerfen, sonst sofort revert.sh), nicht mehr `_safe_discard`. `_safe_arm` startet den neuen Timer vor dem
    Stoppen des alten, Timer mit `RemainAfterElapse=no`.
  - Transiente Timer überleben keinen Reboot: Snapshot bleibt `pending` mit `timer_active=0`, GUI zeigt ihn ohne
    Countdown. Uninstall stoppt Timer und löscht `/var/lib/pve-homelab-tools/rollback` (Änderung bleibt).
- **Tabs mit `vbox`-Layout** (mehrere Tabellen untereinander) brauchen `scrollable: 'y'` und `minHeight` je `flex`-Tabelle,
  sonst wird unten abgeschnitten (Nutzer meldete es 2026-12-07 bei Port Forwarding; seit 0.12.2 auch Login Protection, Disk Health).
- **Dunkles Theme:** nie feste helle Hintergründe ohne Textfarbe; halbtransparent (`rgba(...)`) + geerbte Textfarbe, gedämpfter Text `#888`.
- **Fehlertexte:** `response.htmlStatus` ist schon HTML-kodiert → an `hint()`/`resultHtml()`/`Ext.htmlEncode` immer `PVE.homelab.errText(response)`.
- **Nur ASCII in `HomelabTools.pm`** (kein `use utf8`): Nicht-ASCII-Literale (z. B. Gedankenstrich) kommen in der GUI doppelt
  kodiert an („â□□“). Texte an die GUI mit `-` statt `—`. JS-Dateien dürfen UTF-8 enthalten.
- **Pflichthinweise** (seit 2026-12-04, Nutzerwunsch): README oben Alpha- + KI-Hinweis, Abschnitt *Disclaimer* mit
  Haftungsausschluss (AGPL 15/16, Vorsatz/grobe Fahrlässigkeit unberührt); HANDBUCH-Kopf auf Deutsch. Beim Ende der
  Alpha-Phase (z. B. 1.0) Hinweise anpassen, nicht stillschweigend entfernen.
- **Screenshots** (`docs/screenshots/*.png`, 1600x1000, im README + HANDBUCH + MANUAL): bei sichtbaren GUI-Änderungen neu aufnehmen.
  Bewährt (2026-12-05): lokales headless Chrome (`--remote-debugging-port`) + kleines CDP-Skript (Node, `Emulation.setDeviceMetricsOverride`
  1600x1000, Cookie `PVEAuthCookie` aus `PVE::AccessControl::assemble_ticket('root@pam')` auf dem Host, Datei danach löschen),
  je Tab `about:blank` → `#v1:0:=node%2Fpve:4:=<itemId>`; jedes Bild ansehen, Disk-Seriennummer schwärzen.
  **Nie echte IP-Adressen oder persönliche Details** (Nutzerwunsch 2026-12-29): nur Testhost, IPs/MACs/E-Mails vor der Aufnahme im DOM durch
  Beispielwerte (`192.0.2.x`) ersetzen. Das Browser-Pane liefert oft nur 800x500.
- **Lokaler Test ohne PVE:** echte `pve-common`-Quellen (`git clone github.com/proxmox/pve-common`) + Stubs für
  `PVE::Cluster`/`PVE::RPCEnvironment`/`PVE::Storage`, dann `PVE::RESTHandler::validate_method_schemas()` und die Methoden direkt aufrufen (`PVE::API2::HomelabTools->firewall_preset({...})`). JS: `node --check www/*.js`.
  **Seit 2026-12-04 fest eingebaut:** `tests/perl-check.sh` (Stubs in `tests/stubs/PVE/`, pve-common gepinnt per
  `PVE_COMMON_REF`) prüft ASCII, `perl -T -c`, Schemas, `protected` bei POST/PUT/DELETE und `permissions` – läuft in der CI
  (`build.yml`, Perl-Pakete per apt) und vor jedem Deploy auf den Testhost (Host hat kein git: `PVE_COMMON_DIR` mit
  kopiertem Checkout). Braucht ein Stub eine neue Funktion (Laufzeit-`require` zählt nicht), dort ergänzen.
- **Fehler an die API:** Ablehnungen per `PVE::Exception->new($msg, code => 403)` (`_require_root_pam`), ein normales
  `die` wird HTTP 500.

Backup-Kill-Aufräumen (seit 0.10.0): vzdump legt `vzdump-<qemu|lxc>-<vmid>-<ts>.tmp` (Verzeichnis) und `.dat`
(Teilarchiv; komprimiert `<ts>.vma.dat`/`.tar.dat`, vzdump ersetzt nur die letzte Endung) im Dump-Verzeichnis des Ziel-Storage an (`PVE::Storage::get_backup_dir`, nur Storages mit `path`; PBS nur
lokales tmpdir), bei `--tmpdir`/PBS/Nicht-POSIX `<tmpdir|/var/tmp>/vzdumptmp<pid>_<vmid>`. `_vzdump_tmp_context` liest
**vor dem Kill** Storage/`--dumpdir`/`--tmpdir`/VMIDs/`--all` aus `/proc/<pid>/cmdline`, der Task-Log-Zeile
`starting new backup job: vzdump ...` (GUI-/Zeitplan-Jobs: der Worker-cmdline sagt nur `task UPID:...`; Log-Pfad aus
`upid_decode` im List-Kontext) und `/etc/vzdump.conf`; `_cleanup_vzdump_tmp` löscht nur exakt diese Namen, nie Archive/Logs,
nur mtime >= Task-Start, keine Symlinks, Pfade per `_safe_dir`/Regex-Capture untaintet. Bei `--all` wird nichts gelöscht,
solange ein fremder vzdump-Prozess läuft. `backup-status` listet bewusst **keine** Reste (Scan von ggf. hängenden
NFS-Verzeichnissen in pveproxy ist nicht billig).

Plugin-Update (seit 0.10.0): `GET plugin-update` (protected wegen Cache-Schreiben, `proxyto node`) fragt
`https://api.github.com/repos/Hotte512/hotte-pve-tools/releases/latest` per `curl` (UA `hotte-pve-tools/<ver>`, Timeout 15 s,
Datacenter-`http_proxy`), Cache `/var/cache/hotte-pve-tools/update.json` (OK 24 h, Fehler 1 h; `force=1` ignoriert ihn).
404/403/Netzfehler → `error` gesetzt, Aufruf bleibt erfolgreich, GUI zeigt grau.
Installierte Version: `dpkg-query` (install_method `deb`) sonst die Konstante `$PLUGIN_VERSION` in `HomelabTools.pm` —
**bei jedem Release mit `install.sh` PLUGIN_VERSION, `metadata.json` und `PVE.homelab.version` synchron halten.**
`POST plugin-update` ist auf **root@pam** beschränkt (installiert als root ein Paket aus dem Internet; ohne Signatur,
nur HTTPS zu github.com + Prüfung der Download-URLs per Regex + SHA-256 gegen das Release-Asset `SHA256SUMS`, seit 0.10.1;
ohne `SHA256SUMS`/Eintrag/bei Abweichung kein Install), Worker `homelabupdate`: `.deb` nach
`/var/tmp/hotte-pve-tools-update-*`, `dpkg-deb -f` (Package/Version/Architecture), `apt-get install -y` mit
`DEBIAN_FRONTEND=noninteractive` + `NONINTERACTIVE=1`. Ohne dpkg-Paket (`install.sh`) → Fehler mit Hinweis. Gilt nur für
den angesprochenen Knoten (Cluster: je Knoten wiederholen). Seit 0.11.2: Worker setzt `HOTTE_DEFER_RESTART=1` für
`apt-get` → `install.sh restart_services` überspringt den Neustart; der Worker plant ihn danach per
`systemd-run --on-active=5 --timer-property=AccuracySec=1s` (Unit `hotte-pve-tools-restart-*`, sonst bis zu 1 min Verzug)
und endet mit OK. Ältere Pakete ignorieren die Variable (Task endet dann rot, Installation läuft trotzdem durch).

## Neues Modul hinzufügen

1. `www/<Name>.js` mit Panel (`alias: 'widget.pveHomelab<Name>'`) + Override auf `PVE.node.Config`.
2. In `HomelabTools.pm`: `subdir` in der Index-Methode ergänzen, Block `# MODULE: <Name>` vor
   `# HELPER FUNCTIONS` einfügen. Schreibende Methoden mit `protected => 1` und `Sys.Modify`.
3. `metadata.json`, `install.sh` (`PLUGIN_VERSION`), `PVE.homelab.version` + Übersichtsliste in `00-HomelabCommon.js`,
   `CHANGELOG.md`, `README.md`, `docs/API.md`, `docs/HANDBUCH.md`, `docs/TESTING.md` nachziehen.

## Testen (auf einem PVE-Testhost, nie zuerst produktiv)

```bash
perl -c /usr/share/perl5/PVE/API2/HomelabTools.pm      # nur auf PVE-Host sinnvoll (PVE-Module nötig)
bash install.sh install                                 # startet pvedaemon + pveproxy neu
bash tests/smoke-test.sh [--write]                      # alle GET-Endpunkte, ausgelieferte JS, Logs
journalctl -u pveproxy -u pvedaemon -f                  # Fehler beim Laden
bash install.sh uninstall                               # Rollback prüfen
```
Browser: Hard-Reload (Strg+Shift+R), Konsole auf ExtJS-Fehler prüfen.

## Bekannte Probleme / offene Punkte (vor erstem Einsatz prüfen)

**Erledigt in 0.6.0:** Tabs (`insertNodes`), Nodes.pm-Registrierung (Nodeinfo-Package), Root-Passwort per
stdin + Worker-Task, Locking `cluster.fw`, `PVE.dc.Health`-Override entfernt, Backup-Kill (killte bei fehlender
VMID alle vzdump-Prozesse; erkannte keine echten Locks). **0.7.0:** Caddy → NPMplus.

**Offen – zuerst auf dem Testhost verifizieren**
- GUI im Browser geprüft (2026-12-04): Menü/Übersicht, Update/Kanal/What's new/Häkchen, Safe-Apply-Dialog. Andere Tabs
  nur teilweise (siehe unten).
- NPMplus-API nur gegen einen Mock getestet: Login/Cookie, Proxy-Host anlegen (`certificate_id: "new"`), Löschen.
- `proxmox.sh` im Worker (kein TTY, `TERM=dumb`): läuft es ohne Rückfragen durch? Dauer < 60 min?
- `INITIAL_ADMIN_EMAIL/PASSWORD` wird vom NPMplus-Installer noch nicht durchgereicht → Admin manuell.
  Option: im NPMplus-Repo ergänzen (Nutzer entscheidet), dann Admin + Login automatisch setzen.
- Accounts mit 2FA (TOTP) können die API nicht nutzen → eigenen Account ohne 2FA verwenden.
- Installer-Ref ist gepinnt; bei neuen NPMplus-Installer-Versionen `$NPMPLUS_INSTALLER_REF` nachziehen.
- Alter Caddy-CT und `proxy-routes.json` aus ≤0.6.0 werden nicht mehr verwaltet (nicht gelöscht).

**Erledigt in 0.8.0:** Lockdown wirksam (Alias `local_network`), Presets für `host.fw`, Preset entfernen,
Tabs nach Rechten, Reverse Proxy im Cluster (`proxyto_callback`), fehlendes `protected` bei proxy-GETs.

**Offen aus 0.8.0 – auf dem Testhost verifizieren**
- Host Backup gegen echten PBS: Archive (`/etc/pve` als pxar auf FUSE), Prune-Rechte, Verschlüsselung,
  `snapshot list`-JSON (Feld `files`), Timer → `pvesh` → Task im Log, Restore.
- NAT: Zusammenspiel mit aktiver PVE-Firewall (iptables/nftables) bei weitergeleitetem Verkehr; kein Hairpin-NAT.
- IP Overview: `qm guest cmd` nur bei `agent: 1` und laufender VM (Timeout 8 s, in `guest-ips` 4 s); Fehler landen als
  `live_status=agent-error` + `live_error` je Zeile. QEMU-Agent und `lxc-info` liefern keine NIC-Zuordnung für CTs:
  CT-Adressen kommen per `nsenter --net=/proc/<initpid>/ns/net ip -j addr` (PID aus `lxc-info -p -H`) und werden
  über die MAC der NIC zugeordnet (auf dem Testhost verifiziert, auch bei Alpine/busybox-CTs, da `ip` vom Host
  läuft). `_ip_guest_rows` ist die gemeinsame Quelle für `ip-overview` und `guest-ips` (Picker im
  Port-Forward-Dialog, `effective_ip` = statische IPv4 aus der Config, sonst Live-IPv4).
  Seit 0.12.2 (Nutzerwunsch 2026-12-07) auch Spalte *Guest* in Port Forwarding (Forwards, 1:1, Routen /32):
  `loadGuestMap` im GUI (IP → Gäste, max. 1x/Minute, *Refresh* erzwingt), nur Anzeige – Regeln speichern weiter nur die IP.
- Disk Health: `smartctl -j` Felder bei SAS/USB-Platten.
- GUI aller neuen Tabs nur per `node --check` geprüft, nicht im Browser.

**Erledigt in 0.9.0:** .deb mit Re-Patch-Trigger, Menü-Gruppe, Hetzner/Network Wizard, Hairpin-NAT,
IPv6-Forwarding, Host-Backup-Benachrichtigung, Proxmox-VE-Route mit ACME-Weiterleitung.

**Erledigt in 0.10.0:** Taint-Audit, Safe Apply (Vorschau + 60-s-Rollback), NPMplus-Netzwahl + 1-Klick-Weiterleitung, IP Overview effektive IPs + Gast-Auswahl, Backup-Kill-Aufräumen, Plugin-Update, Community Scripts.

**Offen aus 0.9.0 – auf dem Testhost verifizieren**
- dpkg-Trigger: `apt install --reinstall pve-manager` **geprüft 2026-12-07** (Trigger feuert, Marker zurück, Smoke-Test 55/55);
  echtes pve-manager-Versions-Upgrade noch offen. Kein apt-`Post-Invoke`-Hook nötig: `repatch`
  startet immer pvedaemon/pveproxy neu, ein Hook nach jedem apt-Lauf bräuchte eine Markerprüfung. Offen: `prerm` beim Entfernen, Installer ohne TTY.
- ACME: NPMplus-Weiterleitung an Knoten:80 + PVE-Standalone-Order; `digest` beim `PUT /nodes/{node}/config`.
- Menü-Gruppe: Auswahl-Wiederherstellung nach F5, Darstellung der Gruppe im Baum.
- Network Wizard: `POST /nodes/{node}/network` ohne `bridge_ports`, Reload-Task, `result.changes`-Erkennung.
- PVE::Notify-Template-Suche (`/usr/share/pve-manager/templates/default/`) und Matcher-Feld `type`.

**Offen aus 0.10.0 – auf dem Testhost verifizieren**
- **Reverse Proxy, Netzwerk** (nur lokal/`perl -T` geprüft):
  - `proxy-create-lxc` mit `network=private` (Installer läuft auf der NAT-Bridge mit statischer IP und Masquerade
    durch), `both` (`pct set -net1` im Worker, Hotplug im laufenden CT), `lan` unverändert.
  - GUI-Dialog im Browser: Moduswechsel, Vorbelegung (Bridge/IP/Gateway), Warnung bei DHCP ohne Ports, Sperre ohne Masquerade.
  - `proxy-forward` über die HTTPS-API (Taint): Anlegen, Idempotenz (`active`), Konflikt + `replace=1`, Hairpin;
    Zusammenspiel mit dem Sicherheitsnetz für Uplink-Forwards (anderer Agent) nach dem Merge.
  - Testhost-Stand: CT 101 hat `net1` auf vmbr1; Forwards 80/443 auf vmbr0 → 172.10.10.20 (Konflikt-Fall vorhanden).
- **Community Scripts** (im Browser prüfen):
  - GUI nur per `node --check` geprüft: Segmented-Button der Varianten, `Ext.toast`, Open Shell (xterm.js-Fenster),
    Clipboard-API, Logo-Lazy-Loading, Kategorie-Auswahl/Filter. Erstladen dauert bis ~1 Min (API langsam/flaky).
- **Safe Apply** (`docs/TESTING.md` 52-65): **auf dem Testhost verifiziert 2026-12-04** per `tests/safe-apply-test.sh`
  (HTTPS/Taint: `systemd-run` aus pvedaemon, Auto-Revert, Revert now, Keep, `flock`, Lockdown-Revert von cluster.fw,
  Wizard-Ablauf inkl. Entfernen der Bridge, keine Taint-Fehler) und im Browser (Countdown, Dialog nach F5, Revert now,
  `get_client_ip()` = Browser-IP). Dabei gefunden: Rollback-IDs wiederholten sich (`rand()`-Seed der geforkten
  pvedaemon-Worker) → jetzt `/dev/urandom`. Offen:
  - Wizard-Dialog im Browser, Dialog bei Verbindungsverlust, Uninstall während des Countdowns (TESTING 64).
  - `get_client_ip()` hinter NPMplus (Proxy-IP), IPv4-in-IPv6 `::ffff:`.
  - Bekannte Grenzen: Reboot während des Countdowns → kein Revert; Revert von cluster.fw braucht Quorum
    (pmxcfs schreibbar); Lockdown wirkt erst mit eingeschalteter Datacenter-Firewall.
- **Backup Force Stop:**
  - Backup-Kill-Aufräumen (TESTING 39-40): echtes Backup auf Dir-Storage, Multi-Gast-Job aus der GUI, `tmpdir`; Format der Task-Log-Zeile `starting new backup job`.
  - Nicht umgesetzt: Reste-Liste in `backup-status`.
- **Plugin Update:**
  - Plugin-Update (TESTING 41-45): Repo seit 2026-12-04 öffentlich, Update-Check gegen das echte Release v0.10.0 auf dem
    Testhost geprüft (`update_available=0`, `deb_url` korrekt). **Echtes 1-Klick-Update 0.10.1~rc1 → 0.10.1 im Browser
    geprüft (2026-12-04):** Prüfsumme OK, Task endet mit dem Neustart nach „running in unit …“, Unit läuft fertig
    (`Result=success`), Version 0.10.1. Dabei gefunden: Download-Verzeichnis blieb liegen → `ExecStopPost` der Unit löscht es.
    Hinweis:
    `apt-get` läuft per `systemd-run --wait` in eigener Unit, **ohne `--pipe`** (Ausgabe ins Journal, danach `journalctl -u` ins Task-Log; mit `--pipe` bekäme dpkg beim Tod des Workers SIGPIPE) (pvedaemon hat `KillMode=control-group`, der `postinst`-Neustart würde sonst dpkg abbrechen) – prüfen, dass die Installation auch bei abgebrochenem Task fertig wird;
    `apt-get install ./datei.deb` als root mit `_apt`-Hinweis; Release muss das Asset `hotte-pve-tools_<ver>_all.deb` enthalten
    und `SHA256SUMS` enthalten (Workflow `build.yml` bei Tag `v*`, `sha256sum` im Build). Kein Signatur-Check (Idee: GPG-signierte
    SHA256SUMS mit Schlüssel im Paket).

**Erledigt in 0.10.1–0.11.1:** SHA256-Prüfung beim Update, Vorabversionen (`-rcN`) + Beta-Kanal, fremde DNAT-Regeln
erkennen, Release-Text aus WHATS-NEW + CHANGELOG im Plugin, Community-Scripts-Kopierfenster, anonyme Zählung (`ping`),
täglicher Hintergrund-Check (Timer). 1-Klick-Update über den Beta-Kanal mehrfach im Browser geprüft (rc → final).

**0.11.2 (Security-Audit 2026-12-04, per Agent):** Befunde 1-12 umgesetzt (siehe CHANGELOG `[0.11.2]`), auf dem Testhost
per HTTPS/Taint geprüft (Smoke-Test 49/49, TESTING 82). v0.11.2-rc1 per Workflow-Umbau (Job `release`) veröffentlicht und
per 1-Klick-Update (Beta) im Browser installiert (2026-12-04, Smoke-Test 49/49, Tabs ohne Konsolenfehler). Update rc2 → 0.11.2
im Browser: `TASK OK`, Neustart ~6 s danach per Timer (TESTING 84 erledigt). TESTING 83 erledigt 2026-12-04
(Testnutzer mit eigener Rolle + Token über HTTPS, GUI per gesetztem `Proxmox.UserName`): API lehnt alles Richtige ab (als
HTTP 500 per `die`, nicht 403), IP-Listen gefiltert. Dabei gefunden: `Proxmox.UserName` im Klassen-Body (wird beim Laden des
Skripts ausgewertet) → jetzt im Controller-`init`; **Regel: Benutzer-/Laufzeitwerte nie im Klassen-Body auswerten.**
Gefunden mit rc1: Update-Tasks endeten immer rot mit `received
interrupt` → seit rc2 `HOTTE_DEFER_RESTART=1` (s. Plugin-Update). Logo-Allowlist blendet 7 von 873 Katalog-Logos
(fremde Hosts) bewusst aus. Nicht umgesetzt: GPG-signierte `SHA256SUMS` (Update-Echtheit hängt am
GitHub-Konto), Rechteprüfung Storage/SDN in `proxy-create-lxc` (durch root@pam-only erledigt).

**Offen aus 0.11.x – prüfen**
- Zählung: erster echter Ping von v0.11.1 (Testhost, Timer) in `tools/usage.sh` sichtbar? GitHub zeigt `download_count`
  verzögert (bei Tests > 10 Min). Bei 0 nach einem Tag: `journalctl -u hotte-pve-tools-update-check` auf dem Host.
- Uninstall entfernt den Timer (`remove_update_timer`) – nur per `bash -n` geprüft.
- Port Forwarding: Tabelle „outside this plugin“ und Vorschau-Warnung im Browser (Backend per HTTPS geprüft).
- Community Scripts: Kopierfenster im Browser; Nutzer meldete, dass uBlock Origin etwas blockiert (vermutlich Logos) – offen.

**Offen aus dem Review 2026-12-19 (größere Punkte, nicht in rc2)**
- Safe Apply: Reboot während des Countdowns → kein Revert (Boot-Unit, die abgelaufene `armed`-Snapshots zurückspielt);
  Revert überschreibt fremde Änderungen derselben Dateien während des Countdowns (auch `cluster.fw` von anderen Knoten,
  Lockdown-Snapshot außerhalb `_fw_lock`, revert.sh ohne `cfs_lock_domain`); Network Wizard: `waitTask` kann länger als
  der 180-s-Timer laufen, danach laufen NAT-Schritte ohne Schutz; `_safe_arm` prüft `armed` nicht unter `<id>/lock`;
  Uninstall stoppt nur `.timer`, nicht laufende Revert-Services.
- Storage Reconnect: Gäste mit Disks auf dem Speicher anzeigen/prüfen, Worker-Task + Lock je Speicher, Status parallel/gecacht (viele hängende Mounts blockieren pveproxy), Mount-Erkennung auch per
  fstype/device (`PVE::ProcFSTools::parse_proc_mounts`), nur NFS/CIFS (CephFS/Gluster/PBS nicht).
- Host Backup: Schlüssel-Import (nach Neuinstallation sonst kein GUI-Restore verschlüsselter Backups),
  Verschlüsselung als Default/Warnung (`/etc/pve/priv/authkey.key` im Klartext auf dem PBS), PBS-Owner-Check beim
  Wechsel der Zugangsdaten (Hinweis/Doku), Restore-Anleitung im Handbuch (`--ns`, `PBS_FINGERPRINT`, Token-ACL,
  Rollen statt „Datastore.Prune“), `running`-Status außerhalb des Locks, Platzprüfung vor Restore.

**Später**
- Ideen: IPv6-Portweiterleitung (ip6-Tabelle); Proxy-ARP für Provider, die Zusatz-IPs nicht routen (OVH u. a.).
- **apt-Quelle (optional, Nutzerentscheidung 2026-12-04: später):** signiertes Repo (z. B. GitHub Pages) statt .deb-Update.
  Vorteil: PVE-Updates-Tab/`apt upgrade`, Cluster, Signatur. Nachteil: GPG-Schlüsselverwaltung, Nutzer muss Quelle+Schlüssel
  einrichten; 1-Klick-Update gibt es schon. Günstigere Zwischenlösung für Echtheit: GPG-signierte `SHA256SUMS`.
  Frühestens um 1.0 oder wenn Cluster-Nutzer fragen.
- Geplant (Nutzerwunsch 2026-12-04, Reihenfolge): Backup-Lücken-Bericht (Tab `BackupCoverage.js`, nur GUI, **fertig 2026-12-04**, TESTING 85 im Browser geprüft;
  `not-backed-up` von PVE zählt deaktivierte Jobs als gesichert → eigene Auswertung per `included_volumes`),
  Login-Schutz mit fail2ban (**fertig 2026-12-05**, TESTING 93-95), IPv6 (Routing + Firewall-Freigabe statt NAT66; NAT66 nur bei einzelner /128),
  NPMplus-Zugriffsschutz (Access List per GUI, Default für neue Proxy-Hosts) – **gebaut 2026-12-04, Backend live getestet** (TESTING 86-87: API per HTTPS, nginx 401/200 an einem Host ohne SSL mit
  direkt angehängter Liste). Dialoge im Browser geprüft (TESTING 86-89). Offen: `proxy-route-access` an einem Host mit echtem Zertifikat.

## Konventionen

- Nur PVE-eigene APIs/Tools (`PVE::Tools::run_command` mit `timeout`, `PVE::Storage`, `pct`, `pvecm`).
- Destruktive Aktionen im GUI immer mit `Ext.Msg.confirm`.
- Benutzereingaben im HTML immer `Ext.htmlEncode`.
- Versionierung semantisch; jede Modul-Version bekommt einen CHANGELOG-Eintrag.
- Lizenz: AGPL-3.0-or-later.
