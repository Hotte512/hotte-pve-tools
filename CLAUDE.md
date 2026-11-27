# CLAUDE.md — Hotte Lab Tools for Proxmox VE (`hotte-pve-tools`)

Name gewählt 2026-11-27. Interne Kennungen bleiben bewusst `homelab`/`pve-homelab-tools` (Marker, API-Pfad
`/homelab-tools`, `/etc/pve/homelab-tools/`, `PVE.homelab`), damit bestehende Installationen kompatibel bleiben.
„Proxmox“ nur als „for Proxmox VE“ verwenden (Marke).

GUI-Plugin für **Proxmox VE 9.x**, das HomeLab-Funktionen als zusätzliche Tabs in der Node-Ansicht einbaut.
Stand: **v0.7.0** — Code gegen den Quellcode von pve-manager 9.3.1 geprüft (github.com/proxmox/pve-manager),
**noch nicht auf einem echten PVE-Host getestet** → `docs/TESTING.md`, `tests/smoke-test.sh`.

Sprache mit dem Nutzer: Deutsch, kurz und direkt. Code, Kommentare, Commits und Doku: Englisch.
**Ausnahme: Benutzerhandbuch `docs/HANDBUCH.md` (Deutsch)** – bei jeder Änderung an Bedienung, GUI oder Installation mitpflegen.

## Architektur

- **Backend:** ein Perl-Modul `PVE/API2/HomelabTools.pm` (`PVE::RESTHandler`), eingehängt als Subclass unter
  `/api2/json/nodes/{node}/homelab-tools/*`.
- **Frontend:** ExtJS-7-Panels in `www/*.js`, je Modul eine Datei. Jede Datei registriert ihren Tab per
  `Ext.define(..., { override: 'PVE.node.Config' })` und ruft nach `callParent()` `PVE.homelab.addNodeTab(me, {...})`
  auf (`www/00-HomelabCommon.js`, wird per Dateiname zuerst geladen). Nie `me.items.push` nach `callParent`:
  `PVE.panel.Config` löscht `me.items` und baut das Menü über `insertNodes()`.
- **Installation:** `install.sh install|uninstall|status` patcht zwei PVE-Dateien, jeweils als Block zwischen
  `BEGIN/END pve-homelab-tools`-Markern (Uninstall entfernt nur die Blöcke). Backups `.distrib-pve-homelab-tools`
  nur als Notfallkopie:
  - `/usr/share/pve-manager/index.html.tpl` → `<script>`-Tags vor `</head>` (nach pvemanagerlib.js), bei jedem Lauf neu
  - `/usr/share/perl5/PVE/API2/Nodes.pm` → Block direkt vor `package PVE::API2::Nodes;`, also am Ende von
    `PVE::API2::Nodes::Nodeinfo` (= `/nodes/{node}`). Installer prüft danach, dass `Nodes.pm` lädt, sonst Rollback.
  - Neustart von `pvedaemon` **und** `pveproxy` (protected Calls laufen im pvedaemon).
  - JS-Dateien werden per Wildcard `www/*.js` kopiert (neue Module brauchen keine Änderung am Installer).
  - Nach PVE-Updates (pve-manager) sind die Patches weg → Installer erneut ausführen.
- **Persistente Daten** liegen in `/etc/pve/homelab-tools/` (pmxcfs, clusterweit synchron).

## Dateien

```
metadata.json                 Modul-Registry + Version
install.sh                    install | uninstall | status (Marker-Blöcke, Ladeprüfung, Rollback)
PVE/API2/HomelabTools.pm      alle API-Endpunkte (~2000 Zeilen)
www/00-HomelabCommon.js       gemeinsame Helfer (addNodeTab, startAutoRefresh) – muss zuerst laden
www/StorageReconnect.js       Tab "Network Storage"
www/BackupForceStop.js        Tab "Backup Tasks"
www/SingleNodeMode.js         Tab "Single Node" (Status + HA-Dienste an/aus)
www/SimpleFirewall.js         Tab "Simple Firewall"
www/ReverseProxy.js           Tab "Reverse Proxy"
docs/API.md                   REST-Referenz
docs/TESTING.md               Testanleitung für PVE-Testhost
docs/HANDBUCH.md              Benutzerhandbuch (Deutsch, Installation + Bedienung)
tests/smoke-test.sh           automatischer Smoke-Test (auf dem PVE-Host als root)
README.md, CHANGELOG.md
```

Aufbau von `HomelabTools.pm`: Index-Methode (Liste der `subdir`s) → je Modul ein Block
`# MODULE: <Name>` mit `register_method`-Aufrufen → `# HELPER FUNCTIONS` → Firewall-Helfer → `1;`.

## Module & Endpunkte

| Modul | Endpunkte | Rechte |
|---|---|---|
| Storage Reconnect | `GET storage-status`, `POST storage-reconnect` | Datastore.Audit / .Allocate |
| Backup Force Stop | `GET backup-status`, `POST backup-kill` (stop\|kill\|clean-locks) | Sys.Audit / Sys.Modify |
| Single Node Mode | `GET single-node-status`, `POST single-node-apply` (disable-ha\|enable-ha) | Sys.Audit / Sys.Modify |
| Simple Firewall | `GET firewall-overview`, `POST firewall-preset` | Sys.Audit / Sys.Modify |
| Reverse Proxy | `GET proxy-status`, `POST proxy-config`, `GET proxy-routes`, `GET proxy-access-lists`, `POST/DELETE proxy-route`, `POST proxy-create-lxc` (Worker-Task, gibt UPID zurück) | Sys.Audit / Sys.Modify (+VM.Allocate) |

Reverse Proxy (seit 0.7.0): **NPMplus · Hotte** (github.com/Hotte512/NPMplus) in eigenem LXC, Caddy komplett entfernt.
- Config `/etc/pve/homelab-tools/npmplus.json` `{ctid, port}` (Lock `cfs_lock_domain('homelab-tools')`),
  Login `/etc/pve/priv/homelab-tools/npmplus-credentials.json` (0600, nie an die GUI zurückgegeben).
- API-Client `_npm_api()`: `pct exec <ct> -- sh -c $NPMPLUS_API_SH` → curl auf `https://127.0.0.1:<port>/api`.
  Login-JSON und Body kommen per stdin (nie in argv). Token gibt NPMplus nur als httpOnly-Cookie
  `__Host-Http-token` → Cookie-Jar `/root/.pve-homelab-tools.cookies` im CT, bei 401 neu einloggen.
  Letzte Ausgabezeile = HTTP-Code, `LOGIN<code>` = Login fehlgeschlagen.
- LXC-Erstellung: Worker lädt `install/proxmox.sh` + `install/install.sh` vom gepinnten Commit
  (`$NPMPLUS_INSTALLER_REF`) und startet `proxmox.sh` mit `NONINTERACTIVE=1` + Env-Variablen.
- NPMplus hat keinen Default-Admin: Admin wird einmal im NPMplus-UI angelegt, dann Login im Tab eintragen.

## Neues Modul hinzufügen

1. `www/<Name>.js` mit Panel (`alias: 'widget.pveHomelab<Name>'`) + Override auf `PVE.node.Config`.
2. In `HomelabTools.pm`: `subdir` in der Index-Methode ergänzen, Block `# MODULE: <Name>` vor
   `# HELPER FUNCTIONS` einfügen. Schreibende Methoden mit `protected => 1` und `Sys.Modify`.
3. `metadata.json`, `install.sh` (`PLUGIN_VERSION`), `CHANGELOG.md`, `README.md`, `docs/API.md`, `docs/HANDBUCH.md` nachziehen.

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
- GUI-Integration ist nur gegen den Quellcode geprüft, nicht im Browser.
- NPMplus-API nur gegen einen Mock getestet: Login/Cookie, Proxy-Host anlegen (`certificate_id: "new"`), Löschen.
- `proxmox.sh` im Worker (kein TTY, `TERM=dumb`): läuft es ohne Rückfragen durch? Dauer < 60 min?
- `INITIAL_ADMIN_EMAIL/PASSWORD` wird vom NPMplus-Installer noch nicht durchgereicht → Admin manuell.
  Option: im NPMplus-Repo ergänzen (Nutzer entscheidet), dann Admin + Login automatisch setzen.
- Accounts mit 2FA (TOTP) können die API nicht nutzen → eigenen Account ohne 2FA verwenden.
- Installer-Ref ist gepinnt; bei neuen NPMplus-Installer-Versionen `$NPMPLUS_INSTALLER_REF` nachziehen.
- Alter Caddy-CT und `proxy-routes.json` aus ≤0.6.0 werden nicht mehr verwaltet (nicht gelöscht).

**Wichtig (noch nicht umgesetzt)**
- Firewall-Preset „Lockdown“ sperrt nichts (fügt nur ACCEPT 8006 hinzu). Regeln landen in `cluster.fw`
  (gelten für alle Hosts) — ggf. `host.fw` anbieten. Kein „Preset entfernen“ vorhanden.
  PVE schreibt `cluster.fw` beim Speichern im GUI neu und entfernt dabei unsere `# -- homelab-preset`-Kommentarzeilen
  (Regelkommentare bleiben) – Duplikat-Erkennung arbeitet deshalb pro exakter Regelzeile.
- Backup-Kill: Temp-Dateien liegen meist im Dump-Verzeichnis des Ziel-Storage, nicht in `/var/tmp`.
- Tabs werden unabhängig von Benutzerrechten angezeigt (API prüft Rechte, GUI nicht).
- Cluster: Reverse Proxy funktioniert nur auf dem Knoten, auf dem der NPMplus-CT liegt (`pct exec`, `/etc/pve/lxc` ist
  knotenlokal). Besser: Owner-Node per `PVE::Cluster::get_vmlist()` ermitteln und im Status anzeigen bzw. Aufruf an
  diesen Knoten weiterleiten (`proxyto`).

**Später**
- Geplante Module: Port Forwarding/NAT (#1), Hetzner-Netzwerk-Wizard (#2).
- Optional: als `.deb` paketieren statt Patch-Installer (übersteht Updates besser), apt-Hook für Re-Patch.

## Konventionen

- Nur PVE-eigene APIs/Tools (`PVE::Tools::run_command` mit `timeout`, `PVE::Storage`, `pct`, `pvecm`).
- Destruktive Aktionen im GUI immer mit `Ext.Msg.confirm`.
- Benutzereingaben im HTML immer `Ext.htmlEncode`.
- Versionierung semantisch; jede Modul-Version bekommt einen CHANGELOG-Eintrag.
- Lizenz: AGPL-3.0-or-later.
