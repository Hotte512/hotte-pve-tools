# Handbuch — Hotte Lab Tools for Proxmox VE

Benutzerhandbuch für das Plugin (Stand **v0.14.0**, Proxmox VE 9.x).
Technische Details: `README.md`, `docs/API.md`; Testablauf: `docs/TESTING.md`.

> **Alpha-Version.** Bisher nur auf einem Testhost geprüft. Zuerst auf einem Testhost installieren, vorher ein
> Backup/einen Snapshot machen und bei Änderungen an Firewall, Netzwerk oder Portweiterleitungen einen Konsolenzugang
> (IPMI, KVM, Rescue-Konsole des Anbieters) bereithalten.
>
> **KI-Hinweis.** Code und Dokumentation sind zu großen Teilen mit Unterstützung von KI (Claude von Anthropic)
> entstanden und vom Betreuer geprüft und getestet. Fehler sind trotzdem möglich.
>
> **Haftungsausschluss.** Das Plugin ist ein kostenloses, privates Community-Projekt ohne kommerzielles Interesse,
> ohne bezahlten Support und ohne Servicevertrag. Nutzung auf eigenes Risiko, ohne Gewährleistung (AGPL-3.0, Abschnitte 15 und 16). Soweit
> gesetzlich zulässig, haften die Autoren nicht für Schäden durch die Nutzung, insbesondere Datenverlust, Ausfälle,
> verlorenen Netzwerkzugang zum Host oder Schäden durch darüber installierte Fremdsoftware (NPMplus, Community
> Scripts). Die Haftung für Vorsatz und grobe Fahrlässigkeit sowie zwingende gesetzliche Haftung bleiben unberührt.

---

## 1. Installation

### 1.1 Voraussetzungen

- Proxmox VE 9.x (geprüft gegen 9.3.1), Zugang als `root` per SSH
- Auf Windows: PowerShell (bringt `ssh`/`scp` mit) oder WinSCP + PuTTY

### 1.2 Empfohlen: als Paket (.deb) installieren

Das Paket übersteht PVE-Updates: Wenn ein Update von `pve-manager` die gepatchten Dateien ersetzt, trägt das Paket
die Patches automatisch wieder ein.

Am einfachsten direkt auf dem Host (Shell als `root`, z. B. *Knoten → Shell*). Die Versionsnummer steht beim
neuesten Release unter https://github.com/Hotte512/hotte-pve-tools/releases/latest:

```bash
cd /tmp
wget https://github.com/Hotte512/hotte-pve-tools/releases/download/v0.13.0/hotte-pve-tools_0.13.0_all.deb
apt install ./hotte-pve-tools_0.13.0_all.deb
```

Hat der Host keinen Zugang zu GitHub: die `.deb` im Browser bei *Releases* herunterladen, auf den Host kopieren und
dort installieren:

```powershell
scp hotte-pve-tools_0.13.0_all.deb root@192.168.1.10:/tmp/
```
```bash
apt install /tmp/hotte-pve-tools_0.13.0_all.deb
```

In der Web-Shell von PVE bricht die Verbindung beim Neustart der Dienste ab. Das ist normal, die Installation läuft trotzdem
zu Ende; danach die Seite neu laden. Per SSH bleibt die Verbindung bestehen.

Warum `/tmp` und nicht `/root`: apt liest lokale Pakete als Benutzer `_apt`, der `/root` nicht lesen darf. Aus
`/root` klappt die Installation trotzdem, apt zeigt nur den Hinweis *Download is performed unsandboxed as root* – den
kann man ignorieren.

Alternativ selbst bauen: `./build-deb.sh` im Plugin-Ordner auf einem Debian/PVE-System, die Datei liegt dann in
`dist/`.

Das Paket ruft dabei denselben Installer auf wie unten (mit allen Prüfungen). Update: in der Übersicht mit *Update*
(nur root@pam) oder die neue `.deb` genauso installieren. Entfernen: `apt remove hotte-pve-tools` (Einstellungen bleiben erhalten, siehe 1.7).

Die Abschnitte 1.3 bis 1.4 beschreiben den Weg ohne Paket.

### 1.3 Ohne Paket: Plugin-Ordner auf den Host kopieren

**PowerShell** (Beispiel-IP durch die des Testhosts ersetzen):

```powershell
scp -r C:\Pfad\zu\hotte-pve-tools root@192.168.1.10:/root/hotte-pve-tools
```

Wenn `/root/hotte-pve-tools` schon existiert (Update), vorher auf dem Host löschen:
`rm -rf /root/hotte-pve-tools` – sonst landet der Ordner als Unterordner darin.

**WinSCP:** Verbindung „SCP“ oder „SFTP“, Benutzer `root`, den Plugin-Ordner nach `/root/` ziehen und dort in
`hotte-pve-tools` umbenennen.

### 1.4 Ohne Paket: installieren

```bash
ssh root@192.168.1.10
cd /root/hotte-pve-tools
pveversion                  # erwartet: pve-manager/9.x
bash install.sh install
bash install.sh status      # zeigt, ob beide Patches aktiv sind
```

Der Installer prüft vorher, ob das Perl-Modul kompiliert und ob die gepatchte PVE-API lädt. Wenn nicht, macht er
die Änderung rückgängig und bricht ab. Am Ende startet er `pvedaemon` und `pveproxy` neu (laufende GUI-Sitzungen
bleiben bestehen).

Danach im Browser die PVE-Oberfläche mit **Strg+Shift+R** neu laden.

> Fehlermeldung `$'\r': command not found`? Dann wurden die Dateien unter Windows mit Windows-Zeilenenden
> gespeichert. Auf dem Host beheben: `sed -i 's/\r$//' install.sh tests/*.sh`

### 1.5 Prüfen

```bash
bash tests/smoke-test.sh    # alle Zeilen sollten [PASS] sein
```

### 1.6 Nach einem PVE-Update

- **Mit Paket:** nichts zu tun, die Patches werden automatisch neu eingetragen (im Update-Protokoll erscheint
  „Re-applying Hotte Lab Tools patches“). Danach die Oberfläche mit Strg+Shift+R neu laden.
- **Ohne Paket:** Updates von `pve-manager` überschreiben die gepatchten Dateien, das Menü *Hotte Lab Tools*
  verschwindet dann. Einfach erneut `bash install.sh install` ausführen.

### 1.7 Deinstallieren

```bash
apt remove hotte-pve-tools      # mit Paket
bash install.sh uninstall       # ohne Paket
```

Entfernt die Plugin-Blöcke aus den PVE-Dateien und die Plugin-Dateien. Gespeicherte Einstellungen in
`/etc/pve/homelab-tools/` und `/etc/pve/priv/homelab-tools/` sowie Firewall-Regeln bleiben erhalten,
ebenso ein angelegter NPMplus-Container.

- Der Zeitplan der **Host-Backups** wird beim Deinstallieren angehalten und bei der nächsten Installation wieder
  eingeschaltet.
- **Port-Weiterleitungen** bleiben aktiv, sie brauchen das Plugin nicht. Abschalten:
  `systemctl disable --now pve-homelab-nat.service`.
- Wartet gerade eine Änderung auf *Keep changes* (automatisches Zurücksetzen, siehe 2.1), wird der Countdown
  abgebrochen – die Änderung bleibt dann bestehen.

---

## 2. Bedienung

Alle Funktionen stehen im Menü eines Knotens (*Datacenter → Knoten*) unter dem Eintrag **Hotte Lab Tools** am Ende
der Liste. Der Eintrag selbst zeigt eine Übersicht mit Version und Update-Status, die einzelnen Werkzeuge stehen darunter.
Einträge erscheinen nur für Benutzer mit passenden Rechten (*Sys.Audit* auf dem Knoten, für *Network Storage*
*Datastore.Audit*). Ändern braucht *Sys.Modify*. `root@pam` sieht alles.

**Nur für `root@pam`** (seit 0.11.2), weil diese Aktionen praktisch Root-Rechte auf dem Host geben: Host-Backup
einrichten und Schlüssel exportieren, NPMplus-Container anlegen oder auswählen, Plugin-Update und Update-Einstellungen.
Für andere Benutzer und für API-Tokens sind diese Knöpfe ausgegraut bzw. die Aufrufe werden abgelehnt.

### 2.1 Schutz vor dem Aussperren (automatisches Zurücksetzen)

Drei Aktionen können die Verbindung zum Host kappen: der **Network Wizard**, **Lockdown** in *Simple Firewall* und
**Port-Weiterleitungen auf dem Uplink** (die Schnittstelle mit der Standardroute, meist `vmbr0`). Für sie gilt:

1. **Vorschau:** Vor dem Anwenden zeigt ein Fenster genau, was sich ändert (Netzwerk-Diff, nftables-Regeln,
   Firewall-Zeilen). *Cancel* verwirft alles.
2. **Zweite Bestätigung:** Rückfrage bzw. bei Lockdown das Wort `LOCKDOWN` eintippen.
3. **60-Sekunden-Countdown „Keep these changes?“:** Nach dem Anwenden läuft ein Countdown. Funktioniert die
   Seite noch, auf **Keep changes** klicken. Ohne Klick stellt der Host die vorherige Konfiguration nach
   60 Sekunden **selbst** wieder her – auch wenn der Browser die Verbindung verloren hat. **Revert now** setzt
   sofort zurück.

Lädt man die Seite während des Countdowns neu, erscheint das Fenster beim Öffnen des Tabs wieder. Es kann immer nur
eine Änderung pro Knoten auf Bestätigung warten. Startet der Host während des Countdowns neu, wird nicht
zurückgesetzt; der Tab zeigt die Änderung dann ohne Countdown an (*Keep* oder *Revert now* wählen). Klappt ein
Schritt des Zurücksetzens nicht (z. B. eine Datei lässt sich nicht zurückschreiben), meldet das Fenster das mit dem
Fehler statt „reverted“ - dann den Host an der Konsole prüfen. Bricht das Anwenden einer Änderung mittendrin ab, wird
der schon aktive Teil sofort zurückgesetzt.

Notfall ohne GUI (an der Konsole): `ls /var/lib/pve-homelab-tools/rollback/` und
`sh /var/lib/pve-homelab-tools/rollback/<id>/revert.sh` setzt die wartende Änderung sofort zurück.

### 2.2 Version prüfen und aktualisieren (Übersicht)

![Übersicht mit Version und Update-Status](screenshots/overview.png)

Oben auf der Seite **Hotte Lab Tools** stehen in einer Zeile die installierte Version, der Update-Status und (falls
aktiv) der Beta-Kanal; beim Darüberfahren erscheinen Details (z. B. Zeit der letzten Prüfung). Darunter stehen die
Tools als **Kacheln** – ein Klick öffnet den Reiter. Das Plugin fragt für den Update-Status
höchstens einmal pro Tag die GitHub-Releases (`Hotte512/hotte-pve-tools`) ab; **Check now** erzwingt eine
sofortige Prüfung.

Die **Einstellungen** liegen unter dem **Zahnrad** rechts oben. Sie gelten für alle Knoten, ändern kann sie nur
`root@pam`; beim Darüberfahren erscheint zu jeder Einstellung eine Erklärung.

**Channel: stable / beta** (Kanal):
- **stable** (Standard) – nur fertige Releases. Vorabversionen (z. B. `v0.11.0-rc1`, auf GitHub als *Pre-release*
  markiert) erscheinen nicht.
- **beta (pre-releases)** – auch Vorabversionen werden als Update angeboten („Update 0.11.0-rc1 available
  (pre-release)“). Nur für Testsysteme gedacht. Zurück auf *Stable* stuft eine installierte Vorabversion nicht
  zurück; das nächste fertige Release ersetzt sie.

**Check for updates daily in the background** (Standard: an):
Ein systemd-Timer (`hotte-pve-tools-update-check.timer`, einmal täglich zu einer zufälligen Uhrzeit) prüft auf neue
Versionen, auch wenn niemand die Übersicht öffnet. Ausgeschaltet prüft das Plugin nur beim Öffnen der Übersicht.

**Count this installation (anonymous)** (Standard: an):
Einmal am Tag lädt die automatische Update-Prüfung zusätzlich eine 1-Byte-Datei (`ping`) aus dem GitHub-Release
herunter. GitHub zählt diese Downloads; so sieht der Autor ungefähr, wie viele Installationen es gibt. Es wird **keine**
Kennung, kein Hostname und keine Konfiguration übertragen – GitHub sieht nur, was jeder Download zeigt (IP-Adresse,
Uhrzeit, Programmkennung `hotte-pve-tools/<Version>`). *Check now* zählt nicht mit. Häkchen im Zahnrad-Menü entfernen
schaltet es ab.

**Verbindung zu GitHub** (steht im Zahnrad-Menü; eine Kurzfassung mit den aktuellen Einstellungen und einem Link zu den
Einstellungen steht immer unten auf der Übersicht): Update-Prüfung, Update und Zählung verbinden sich mit GitHub (`api.github.com`,
`github.com`). Wie bei jedem Download sieht GitHub dabei die IP-Adresse des Hosts und die Uhrzeit (es gilt die
Datenschutzerklärung von GitHub). Der Autor bekommt keine IP-Adressen, nur die Zahl der Downloads je Release – und
diese Zahlen sind öffentlich (GitHub-API). Wer keinerlei Verbindung möchte, schaltet beide Häkchen ab und öffnet die
Übersicht nicht bzw. drückt nicht *Check now*.

- **What's new** – zeigt die Änderungen der neuesten Version in einem Fenster: Reiter *What's new* (kurz, in
  einfacher Sprache), *Test status* (was vor dem Release auf dem Testhost des Autors geprüft wurde und was noch gar nicht) und *Technical changes*
  (technische Details), dazu der Link zum Release auf GitHub.
- **Grün „Up to date“** – aktuelle Version.
- **Orange „Update x.y.z available“** – neue Version; *What's new in x.y.z* zeigt vorher, was sich ändert.
- **Grau „Check not possible“** – GitHub war nicht erreichbar (z. B. kein Internet
  oder Proxy fehlt; Grund beim Darüberfahren). Das ist kein Fehler, es erscheint kein Dialog.
- **Update** (erscheint nur, wenn es eine neue Version gibt) – lädt die neue `.deb` und die Prüfsummen-Datei `SHA256SUMS` des Release herunter, prüft die SHA-256-Prüfsumme,
  Paketname, Version und Architektur und installiert sie
  (`apt-get install`). Nur für `root@pam` und nur, wenn das Plugin als **Paket** installiert wurde (bei Installation mit
  `install.sh` bitte die neue Version herunterladen und `bash install.sh install` ausführen). Der Fortschritt
  erscheint als Task-Fenster. Am Ende startet der Task `pvedaemon` und `pveproxy` mit 5 Sekunden Verzögerung neu;
  etwa 10 Sekunden warten, dann Browser neu laden (Strg+Shift+R) und auf der Übersicht die Version prüfen.
  Beim Update **auf** 0.11.2 (noch mit dem alten Update-Code) endet der Task rot mit „TASK ERROR … received
  interrupt“ – das ist dort erwartet, die Installation läuft im Hintergrund fertig.
- **„An earlier package installation ... was interrupted“** – ein früheres System-Update auf diesem Knoten wurde
  abgebrochen. Bis es abgeschlossen ist, installiert apt nichts, auch keine PVE-Updates. Per SSH anmelden (nicht über die
  Web-Shell), nicht neu starten, `dpkg --configure -a` ausführen, dann das Update erneut starten. Meldet das Plugin, dass
  gerade eine andere Installation läuft, einfach warten, bis sie fertig ist.
- **Cluster:** ein Update gilt nur für den ausgewählten Knoten (steht beim Darüberfahren über den Update-Status). Auf jedem
  Knoten einzeln aktualisieren.

**Hilfe und Rückmeldung** (Links unten auf der Seite):
- **Report a problem** – öffnet auf GitHub (neuer Tab) ein Formular für eine Fehlermeldung; Plugin- und Proxmox-VE-Version sind schon eingetragen.
  Abgeschickt wird erst, wenn du auf GitHub auf *Create* klickst (GitHub-Konto nötig). Keine Passwörter, Schlüssel
  oder privaten IP-Adressen/Hostnamen hineinschreiben.
- **Give test feedback** – Formular auf GitHub für eine kurze Rückmeldung, ob eine Funktion bei dir funktioniert hat. Auch „hat einfach
  funktioniert“ hilft, weil ein Testhost nicht jede Umgebung abdeckt (Cluster, echte Zusatz-IPs beim Provider …).
- **Test status** – zeigt `TESTING-STATUS.md` der installierten Version in einem Fenster: was vor dem Release auf **einem** Testhost (ein Knoten, kein
  Produktivbetrieb, nur harmlose Testeinstellungen) ausprobiert wurde und was noch gar nicht. Das ist keine Garantie:
  im Produktivbetrieb ist noch keine Funktion erprobt.
- **User manual** – dieses Handbuch in einem Fenster mit Inhaltsverzeichnis, passend zur installierten Version und
  ohne Internet. Die Sprache richtet sich nach der Sprache der Proxmox-VE-Oberfläche (Deutsch → dieses Handbuch,
  sonst die englische Fassung `MANUAL.md`), oben im Fenster umschaltbar. Bilder gibt es nur auf GitHub
  (*Open on GitHub*).
- **Questions and ideas** – öffnet die *Discussions* des Repositorys auf GitHub.

Läuft eine **Testversion** (z. B. `0.13.0~rc4`), zeigt die Übersicht zusätzlich einen schmalen orangefarbenen Hinweis
mit den Links *Test status* und *Give test feedback*. Sicherheitsprobleme bitte **nicht** als öffentliches Issue melden, sondern über *Security → Report
a vulnerability* im GitHub-Repository.

### 2.3 Network Storage

![Network Storage](screenshots/storage-reconnect.png)

Zeigt die Netzwerk-Speicher dieses Knotens (NFS, SMB/CIFS, iSCSI, LVM auf iSCSI, Ceph, GlusterFS, ZFS over iSCSI,
PBS) mit Server, Freigabe und Status. Speicher, die auf andere Knoten beschränkt sind, fehlen. Den Verbindungsstatus
prüft das Plugin nur bei NFS und SMB/CIFS, und nur diese lassen sich neu verbinden.

**Guests** zeigt, wie viele VMs und Container etwas auf dem Speicher haben (in Klammern: wie viele laufen) und mit
dem Disketten-Symbol, wie viele Backup-Jobs dorthin sichern. Klick auf die Zelle (oder Doppelklick auf die Zeile,
oder *Show guests*) öffnet die Liste: Gast, Knoten, Status und was genau auf dem Speicher liegt - Disks, ISO-Images,
Cloud-Init-Laufwerk und -Snippets, EFI-/TPM-Disks, ungenutzte Disks, Hookscripts und Bind-Mounts von Containern unter
dem Speicherpfad. Die Angaben kommen aus den aktuellen Gast-Konfigurationen (ohne Snapshots) und funktionieren auch,
wenn der Speicher hängt. Vor dem Entfernen oder Umbauen einer Freigabe ansehen. Gäste ohne *VM.Audit*-Recht werden
nur mitgezählt. *Stale* heißt: das Mount hängt oder antwortet mit einem Fehler (z. B. „stale file handle“,
„host is down“).

- **Reconnect** – hängt den gewählten Speicher aus (auch bei hängender Verbindung) und wieder ein.
  Läuft gerade ein Backup auf diesen Speicher, verweigert das Plugin den Reconnect. Deaktivierte Speicher werden nicht
  verbunden. Vor dem Aushängen prüft das Plugin wie PVE, ob der Server die Freigabe anbietet; wenn nicht, wird nichts
  ausgehängt und die Meldung nennt den Grund. Die Spalte **Problem** zeigt denselben Grund bei Speichern, die nicht
  verbunden oder *stale* sind (z. B. Freigabe auf dem Server entfernt oder umbenannt, falsches Passwort, Server nicht
  erreichbar). **Vorsicht:** Laufende VMs und Container mit Disks auf dem Speicher können hängen oder abbrechen, solange
  er weg ist, und nutzen eventuell bis zum Neustart die alte Verbindung. Das Plugin prüft das nicht - wenn möglich
  vorher stoppen.
- **Force Reconnect** – wie Reconnect, auch wenn gerade ein Backup darauf läuft. Das Backup wird **nicht** gestoppt,
  es schlägt dann sehr wahrscheinlich fehl (vorher in *Backup Tasks* beenden).

### 2.4 Backup Tasks

![Backup Tasks](screenshots/backup-tasks.png)

Zeigt laufende Backup-Jobs und Gäste, die noch eine Backup-Sperre haben.

- **Stop Task** – beendet den gewählten Backup-Task sauber.
- **Force Kill** – beendet hängende Backup-Prozesse des gewählten Gastes hart und räumt danach auf.
  Dabei werden auch übrig gebliebene Temp-Dateien des Backups gelöscht (`vzdump-…-<vmid>-<Zeitstempel>.tmp`-Ordner und
  unvollständige `.dat`-Archive im Backup-Verzeichnis des Ziel-Speichers bzw. im `tmpdir`, auch bei Jobs mit mehreren
  Gästen). Fertige Archive und Logs bleiben unberührt; die gelöschten Pfade werden unter der Statuszeile angezeigt.
  Läuft bei einem „alle Gäste“-Job gleichzeitig ein anderes Backup, wird nichts gelöscht.
- **Clean Locks** – entfernt nur übrig gebliebene Backup-Sperren (`lock: backup`), ohne Prozesse zu beenden.

Alle Aktionen fragen vorher nach. Es werden nur Prozesse des gewählten Tasks bzw. Gastes beendet.

### 2.5 Single Node

![Single Node](screenshots/single-node.png)

Für Einzelknoten ohne Cluster: zeigt Cluster-/Quorum-Status und die HA-Dienste.

- **Disable HA Services** – stoppt und deaktiviert `pve-ha-crm` und `pve-ha-lrm` (spart Ressourcen, keine
  unnötigen Schreibzugriffe).
- **Enable HA Services** – macht das rückgängig.

### 2.6 Simple Firewall

![Simple Firewall](screenshots/simple-firewall.png)

Übersicht über den Firewall-Status (Datacenter, dieser Knoten, Eingangs-Policy, Verwaltungsnetz, Backend) und
die Gäste, dazu Vorlagen (Presets) per Klick:
Web Server / Reverse Proxy, SSH, Mail Server, DNS, Database, Monitoring, PVE Access, Cluster network,
Backup Server (8007), Ping, WireGuard und Lockdown.

**Preset anwenden:** Karte anklicken, dann wählen

- *Apply to*: **alle Knoten** (`/etc/pve/firewall/cluster.fw`) oder **nur diesen Knoten** (`host.fw` des Knotens),
- *Only from*: optional eine Quelle, z. B. `192.168.1.0/24`, eine einzelne IP oder ein IPSet (`+name`).
  Leer = von überall. Bei *Cluster network* und *Lockdown* Pflicht.

Schon vorhandene identische Regeln werden nicht doppelt angelegt.

**Preset entfernen:** Unter *Applied presets* stehen alle angewendeten Presets mit Ziel (alle Knoten / dieser
Knoten). *Remove* löscht genau die Regeln dieses Presets, andere Regeln bleiben unberührt.

**Lockdown (Verwaltung nur aus einem Netz):** PVE erlaubt den Zugriff auf GUI (8006), SSH, SPICE, VNC-Konsole und
Migration automatisch aus dem „lokalen Netz“. Lockdown legt dieses Netz fest (Firewall-Alias `local_network`),
z. B. auf `192.168.1.0/24` oder nur auf die IP deines Admin-PCs (`192.168.1.20/32`), und stellt die Eingangs-Policy
auf `DROP`. Danach kommt man nur noch aus diesem Netz an die Verwaltung.

Sicherungen (siehe 2.1): Die Vorschau zeigt die Zeilen für `cluster.fw` und deine IP-Adresse, wie der Host sie
sieht. Liegt sie **nicht** im angegebenen Netz, lehnt das Plugin Lockdown ab – außer du setzt ausdrücklich den Haken
*Apply anyway*. Zum Anwenden `LOCKDOWN` eintippen, danach 60 Sekunden Zeit für *Keep changes*, sonst wird die
vorherige Firewall-Konfiguration wiederhergestellt.

> **Achtung, Aussperr-Gefahr:** Der Rechner, an dem du sitzt, muss in diesem Netz liegen. Wirksam wird Lockdown
> erst, wenn die Datacenter-Firewall eingeschaltet ist (der Countdown schützt also nur, wenn sie schon an ist). Vorher testen: Lockdown anwenden, Firewall einschalten,
> in einem **zweiten** Browserfenster neu anmelden. Notfalls an der Konsole des Hosts: `pve-firewall stop`.
> Presets wie *SSH* oder *PVE Access* ohne Quelle öffnen 22/8006 wieder für alle und heben Lockdown damit auf.

Entfernen von Lockdown stellt die vorherige Policy wieder her. Ein schon vorhandener, selbst angelegter Alias
`local_network` wird nie überschrieben (dann Fehlermeldung).

### 2.7 Reverse Proxy (NPMplus)

![Reverse Proxy (NPMplus)](screenshots/reverse-proxy.png)

Steuert **NPMplus · Hotte** (github.com/Hotte512/NPMplus) in einem eigenen LXC-Container.

**Einrichtung (einmalig)**

1. *Setup → Create NPMplus LXC*: freie CT-ID, Speicher und **Netzwerk** wählen. Das Plugin startet
   den NPMplus-Installer als PVE-Task. Das Task-Fenster zeigt den Fortschritt, das dauert einige Minuten.
   Alternativ *Setup → Use existing NPMplus LXC*, wenn NPMplus schon in einem Container läuft.
   Beides geht nur als `root@pam`. Wechselt der Container, löscht das Plugin den gespeicherten NPMplus-Login;
   trag ihn danach neu ein (*Setup → NPMplus Login*).
   Die **Netzwerk**-Auswahl:
   - *Private only* (Voreinstellung): der CT hängt nur an einer privaten NAT-Bridge (Bridge ohne physische
     Ports, z. B. aus dem Network Wizard). Bridge, feste IP (nächste freie Adresse im Subnetz) und Gateway
     (= Adresse der Bridge) werden vorbelegt. Der Installer braucht Internet: gibt es für das Subnetz keine
     Masquerade-Regel, sperrt der Dialog mit einem Hinweis – zuerst unter *Port Forwarding* bzw. im *Network Wizard*
     den Internetzugang anlegen. Erreichbar wird NPMplus von außen über *Port forward 80/443* (siehe unten).
   - *LAN only*: Bridge mit der Default-Route, DHCP oder feste IP (wie bisher).
   - *Both*: LAN-Karte (`eth0`) für die Installation, danach wird zusätzlich eine zweite Karte (`eth1`) mit fester
     IP an der privaten Bridge ergänzt.

   Warnung im Dialog: „dhcp“ auf einer Bridge ohne Ports (kein DHCP-Server) lässt den Installer 120 s warten und
   scheitern – dort eine feste IP verwenden.
2. *Open NPMplus* öffnet `https://<LAN-IP>:81`. Dort einmal das Admin-Konto anlegen. Bei einem rein privaten CT
   ist die Oberfläche (Port 81) standardmäßig nicht von außen erreichbar; der Button zeigt dann den passenden
   SSH-Tunnel (`ssh -L 8081:<private IP>:81 root@<Host>`, dann `https://localhost:8081/`). Alternative:
   *Setup → Forward admin UI (port 81)* (siehe unten).

   **Root-Passwort des CT:** Der Installer setzt keins (Login gesperrt), und im CT läuft kein SSH-Server. Eine Shell
   bekommst du auf dem Host mit `pct enter <CTID>` (z. B. über *Shell* des Knotens); dort kannst du mit `passwd` ein
   Passwort setzen, falls du die Konsole des CT in der PVE-Oberfläche nutzen willst.
3. *Setup → NPMplus Login*: E-Mail und Passwort eines NPMplus-Kontos eintragen. Das Plugin prüft den Login
   sofort. Das Konto darf **keine 2FA** haben, sonst kann das Plugin die API nicht nutzen.

**Ein NPMplus für den Cluster oder einer je Knoten**

Beim Anlegen oder Verknüpfen eines Containers legt *Used for* fest, welche Knoten er bedient:
- *Cluster-wide*: alle Knoten ohne eigenen NPMplus nutzen ihn. Passt, wenn alle Knoten hinter einem Router mit einer
  öffentlichen IP stehen: alle Proxy-Hosts und Zertifikate an einer Stelle; NPMplus erreicht die Gäste aller Knoten über das LAN.
- *Only this node*: der Knoten bekommt einen eigenen NPMplus. Passt, wenn die Knoten eigene öffentliche IPs haben (z. B.
  mehrere gemietete Server in einem Cluster) oder ihre Gäste in einem eigenen privaten Netz liegen: jeder Knoten leitet
  80/443 dann an seinen eigenen NPMplus weiter, und ein ausgefallener Knoten nimmt den Proxy der anderen nicht mit.

Beides lässt sich mischen, z. B. ein clusterweiter NPMplus und ein Knoten mit eigenem. Der Tab zeigt immer den NPMplus,
der für den gewählten Knoten zuständig ist (Kachel *Used for*), und nennt darunter die anderen. Jeder NPMplus hat eigenen
Login, eigene Proxy-Hosts und Zertifikate; sie werden nicht abgeglichen. *Setup → Remove own NPMplus of this node* lässt
den Knoten wieder den clusterweiten nutzen; Container und Proxy-Hosts bleiben, nur Verknüpfung und gespeicherter Login
werden entfernt.

Der Login wird nur für root lesbar auf dem Host gespeichert und nie an den Browser geschickt.

**Port forward 80/443 (ein Klick)**

Die Schaltfläche *Port forward 80/443* leitet tcp 80 und 443 der öffentlichen Schnittstelle des Knotens
(Default-Route) an den NPMplus-CT weiter (bei privatem Netz an dessen private IP) und schaltet Hairpin-NAT ein.
Optional *443 only from*: HTTPS nur von bestimmten Adressen (z. B. wenn die Proxy-Hosts nur für dich sind). Port 80
bleibt offen – Let's Encrypt braucht ihn, und er leitet nur auf HTTPS um. Besteht die 443-Weiterleitung schon, bricht
der Knopf mit einem Hinweis ab: dann die Einschränkung im Tab *Port Forwarding* → *Allowed sources* an der 443-Regel
setzen. Grenzen: Gäste im eigenen Netz (Hairpin) und IPv6 sind nicht eingeschränkt, und über Port 80 sind die
Proxy-Hosts weiter erreichbar, solange sie nicht *Force SSL* haben. Für echten Schutz der Hosts *Access protection*
(siehe unten) verwenden.
Wie bei jeder Weiterleitung auf der Uplink-Schnittstelle zeigt zuerst eine Vorschau die nftables-Regeln; nach dem
Anwenden läuft ein 60-Sekunden-Countdown „Keep the port forward?“, sonst stellt der Host den alten Zustand selbst
wieder her (automatisches Rollback). Zeigen auf dieser Schnittstelle schon Weiterleitungen für 80/443 auf
ein anderes Ziel, werden sie aufgelistet und nur nach Bestätigung **ersetzt**. Leitet eine Regel außerhalb des Plugins
(z. B. eine `post-up iptables`-Zeile in `/etc/network/interfaces`) 80/443 schon weiter, zeigt die Vorschau sie als
Warnung; das Plugin ändert sie nicht, und weiterleiten geht nur mit dem Haken *Forward anyway* – besser die andere
Regel vorher entfernen. Port 81 (NPMplus-Oberfläche) leitet dieser Knopf nicht weiter. Die Regeln erscheinen im Tab *Port Forwarding* und lassen sich dort auch wieder löschen.

**Forward admin UI (port 81)** (*Setup*-Menü, optional)

Macht die NPMplus-Oberfläche von außen erreichbar: eine normale Portweiterleitung auf der Default-Route-Schnittstelle
an den CT, Port 81 (öffentlicher Port wählbar, z. B. 8181; nicht 80/443 und keine Verwaltungsports des Hosts). Ablauf wie
oben: Vorschau, dann 60-Sekunden-Countdown mit automatischem Rollback. **Achtung:** Die Login-Seite ist dann für jeden
erreichbar, der die Schnittstelle erreicht, außer du trägst unter *Only from* deine festen Adressen ein (empfohlen; die
Host-Firewall greift bei weitergeleitetem Verkehr nicht). Deshalb nur mit langem, eigenem Passwort und 2FA in NPMplus
(*Users → 2FA*; der Dialog verlangt die Bestätigung). Sicherer: SSH-Tunnel oder ein Proxy-Host für die Oberfläche
(Ziel `https://127.0.0.1:81`) mit Zugriffsschutz „IP oder Passwort“. Gibt es schon eine Weiterleitung auf den
Admin-Port, zeigt der Knopf sie nur an. Entfernen im Tab *Port Forwarding*.

**Statuskarten** oben im Tab: Container läuft (mit privater und LAN-IP)? NPMplus läuft? Admin angelegt?
Plugin-Login gespeichert? Port forward 80/443 (*active → IP*, *missing* oder *points elsewhere*)?
Hinweise darunter sagen, was als Nächstes zu tun ist. Kann das Plugin den Zustand nicht ermitteln (z. B. `pct`-Fehler),
erscheint ein rotes Feld „Status problem“ mit der Ursache; dieselbe Meldung steht im Journal von `pvedaemon`.

**Proxy-Hosts**

- **Add Host** – Domain(s), Ziel (`http`/`https`, Host/IP, Port), optional:
  - *Guest*: wählt eine VM oder einen CT des Knotens aus und trägt dessen IP als Ziel ein (Adressen an der privaten
    Bridge von NPMplus zuerst). Das Feld *Target host/IP* bleibt frei editierbar.
  - *SSL*: holt ein Let's-Encrypt-Zertifikat. Die Domain muss per DNS schon auf den Proxy zeigen, Port 80 muss
    erreichbar sein. Für Wildcard-Domains nicht möglich.
  - *Force HTTPS*: leitet HTTP auf HTTPS um.
  - *Access List*: Zugriffsschutz (siehe unten). Vorausgewählt ist die Standardliste aus *Setup → Access protection*.
    Geht nur zusammen mit *SSL* und *Force HTTPS*, sonst liefe das Passwort unverschlüsselt durchs Netz.
- **Access** – setzt oder entfernt die Zugriffsliste des gewählten Hosts. Hosts ohne Schutz stehen in der Tabelle
  orange als *unprotected*.
- **Delete** – löscht den gewählten Host (das Zertifikat bleibt in NPMplus).
- **Open NPMplus** – für alles Weitere (Zertifikate, Streams, Weiterleitungen, Einstellungen).

**Zugriffsschutz (Setup → Access protection)**

Legt einmal eine Zugriffsliste in NPMplus an (Name *Hotte Lab Tools*), die für neue Proxy-Hosts vorausgewählt ist.
Prinzip **„IP oder Passwort“**:

- Wer von einer der eingetragenen Adressen kommt (*Without password from*), kommt direkt durch. Hier gehören feste
  öffentliche IPv4-/IPv6-Adressen oder Netze hin, z. B. die IP des Büros (`203.0.113.10`, `2001:db8:1::/48`), eine pro
  Zeile. Bei wechselnder IP vom Anbieter passt der Eintrag nach dem nächsten Wechsel nicht mehr – dann fragt der
  Browser eben nach dem Passwort.
- Alle anderen müssen sich anmelden (Benutzer + Passwort, Browser-Anmeldedialog). Bleibt die Adressliste leer, gilt
  das Passwort für alle.
- Passwort: standardmäßig erzeugt das Plugin ein zufälliges (24 Zeichen) und zeigt es **genau einmal** an, mit
  Kopier-Knopf – sofort im Passwortmanager speichern. NPMplus speichert nur einen Hash, das Plugin gar nichts.
  Vergessen? Dialog erneut öffnen und *generate a random password* wählen. Alternativ eigenes Passwort (12–72 Zeichen).
- Erneutes Öffnen ändert die bestehende Liste (z. B. neue IP); alle Hosts mit dieser Liste übernehmen das sofort.
- Let's-Encrypt-Prüfungen (`/.well-known/acme-challenge/`) bleiben erreichbar, Zertifikate verlängern sich weiter.

Grenzen: Apps mit eigenem Client (Handy-Apps, Sync-Programme, API-Tokens, z. B. für die PVE-API über die Proxmox VE
Route) können sich meist nicht per Browser-Anmeldung anmelden, und der Anmelde-Header wird nicht an die App
weitergegeben. Solche Hosts ohne Liste lassen oder die Adressen dieser Clients eintragen.

**Proxmox VE Route (Zugang zur PVE-Oberfläche + Zertifikat für den Knoten)**

Wenn NPMplus die Ports 80 und 443 belegt (z. B. per Port Forwarding auf den NPMplus-CT), kann der Knoten sein
Let's-Encrypt-Zertifikat nicht mehr selbst über Port 80 holen. Die Schaltfläche **Proxmox VE Route** löst das:

1. Sie legt in NPMplus einen Proxy-Host `https://pve.example.com` → `https://<IP des Knotens>:8006` an
   (Konsole/noVNC und ISO-Uploads funktionieren). Dabei ist die NPMplus-Funktion **ACME-Weiterleitung** an: NPMplus
   beantwortet seine eigenen Challenges, alle anderen gehen an Port 80 des Knotens.
2. Ist *Node certificate* angehakt, trägt sie die Domain in die ACME-Einstellungen des Knotens ein (wie unter
   *Knoten → System → Certificates → ACME*) und bestellt das Zertifikat. Das Task-Fenster zeigt den Ablauf.

Voraussetzungen:
- Die Domain zeigt per DNS auf die öffentliche IP, die bei NPMplus ankommt.
- Ein ACME-Konto gibt es schon: einmal unter *Datacenter → ACME → Accounts → Add* anlegen (dabei die
  Nutzungsbedingungen von Let's Encrypt bestätigen).
- *Node IP* ist die Adresse des Knotens, die der NPMplus-CT erreicht (meist die IP auf derselben Bridge,
  z. B. `10.10.10.1` beim privaten Netz). Port 80 dieser Adresse darf nicht selbst weitergeleitet sein; das ist
  bei Weiterleitungen über die öffentliche Schnittstelle der Fall.
- PVE verlängert das Zertifikat später selbst, die Weiterleitung bleibt dafür bestehen.

Im Cluster: für jeden Knoten eine eigene Route mit eigener Domain anlegen, jeweils im Menü dieses Knotens.

### 2.8 Host Backup (Proxmox Backup Server)

![Host Backup](screenshots/host-backup.png)

Sichert Dateien des Hosts selbst (nicht die VMs) auf einen Proxmox Backup Server. Gut für den Fall, dass der Host
neu installiert werden muss: Netzwerk-Konfiguration, VM-/CT-Konfigurationen, Skripte usw. sind dann gesichert.

*Configure* und *Export key* gehen nur als `root@pam`: Die Einstellungen bestimmen, welche Dateien des Hosts (z. B.
`/etc` mit Passwörtern und Schlüsseln) an welchen Server gehen. Sichern, testen und wiederherstellen dürfen auch
Benutzer mit *Sys.Modify* auf dem Knoten.

**Vorbereitung auf dem PBS (einmalig)**

1. Unter *Configuration → Access Control* einen Benutzer anlegen (z. B. `backup@pbs`) und für ihn ein **API-Token**
   erzeugen (z. B. `pve-host`). Das Secret wird nur einmal angezeigt.
2. Unter *Datastore → Permissions* dem Token die Rolle **DatastoreBackup** geben. Soll das Plugin auch alte Backups
   aufräumen (Aufbewahrung, siehe unten), zusätzlich **DatastorePowerUser** (enthält *Datastore.Prune*).

**Einrichten im Tab:** *Configure*

- **PBS schon in PVE eingerichtet?** Dann oben bei *Copy from PBS storage* den Speicher wählen (*Rechenzentrum →
  Speicher*). Server, Port, Datastore, Namespace, Benutzer und Fingerprint werden übernommen, das Passwort bleibt auf
  dem Host: Die Host-Sicherung liest es bei jedem Lauf aus dem Speicher, ein geändertes Passwort gilt also sofort.
  Alles lässt sich danach noch ändern. Trägst du ein eigenes Passwort ein, nutzt die Host-Sicherung dieses (z. B.
  für ein eigenes API-Token, empfohlen, wenn die Gast-Backups nicht mit denselben Rechten laufen sollen). Ein anderer
  Benutzer als der des Speichers geht nur mit eigenem Passwort. Ist der Speicher verschlüsselt, behält die
  Host-Sicherung trotzdem ihren eigenen Schlüssel (*Encryption*).
- *Backup Server*: Server, Port (8007), Datastore, optional Namespace, Benutzer bzw. Token
  (`backup@pbs!pve-host`) und Passwort bzw. Token-Secret. Bei selbstsigniertem Zertifikat den **Fingerprint**:
  *Read* holt ihn vom Server, vergleiche ihn mit dem Dashboard des PBS (*Show Fingerprint*), bevor du ihn übernimmst.
  *Encryption* verschlüsselt die Backups auf dem Host (siehe unten).
- *Paths*: Vorschläge zum Anhaken, voreingestellt sind
  - `/etc` – Systemkonfiguration, u. a. **`/etc/network/interfaces`**, hosts, fstab, apt, ssh
  - `/etc/pve` – PVE-Konfiguration (VM-/CT-Konfigurationen, storage.cfg, Firewall, Benutzer)
  - `/root`, `/var/spool/cron` (Crontabs), `/usr/local` (eigene Skripte)

  Optional: `/var/lib/pve-cluster`, `/var/lib/vz/snippets`, `/opt`, `/home`. Darunter beliebige **weitere Pfade**
  (ein Pfad pro Zeile, ohne Leerzeichen) und **Ausschlüsse** (z. B. `*.tmp`). Ausschlüsse gelten für jedes Archiv und
  **relativ zum Archiv**, nicht zum Host: `/.cache` schließt im Archiv von `/root` den Ordner `/root/.cache` aus,
  `/root/.cache` träfe nichts.
  Jeder Pfad wird ein eigenes Archiv. `/etc/pve` ist ein eigenes Dateisystem und steckt deshalb **nicht** in `/etc`,
  es muss extra angehakt sein (ist voreingestellt).
- *Schedule & Retention*: **Zeitplan** an/aus und wann (z. B. täglich 02:30, alle 6 Stunden, sonntags 03:00 oder
  eigene Angabe in systemd-Schreibweise wie `Mon..Fri *-*-* 22:00`). War der Host zur geplanten Zeit aus, wird das
  Backup nach dem Start nachgeholt. **Aufbewahrung** (keep last/daily/weekly/monthly/yearly): leer lassen, wenn du
  auf dem PBS einen Prune-Job eingerichtet hast.

*Save* speichert und richtet den Zeitplan ein. Danach *Test connection*: zeigt den freien Platz auf dem Datastore.

**Bedienung**

- **Back up now** – startet sofort ein Backup, das Task-Fenster zeigt den Fortschritt. Geplante Backups stehen
  genauso unter *Knoten → Tasks* („Host backup“).
- Statuskarten: Ziel, Zeitplan mit nächstem Lauf, letztes Ergebnis, Verschlüsselung.
- Die Liste zeigt alle Host-Backups dieses Knotens auf dem PBS.
- **Restore archive** – stellt ein Archiv (z. B. `etc.pxar`) aus dem gewählten Backup in einen **neuen Ordner**
  `/var/lib/pve-homelab-tools/host-backup-restore/<Zeit>-<Archiv>` wieder her (bis 0.12: unter `/root`, das selbst
  gesichert wird - alte Restore-Ordner dort löschen). Am laufenden System wird nichts überschrieben; die
  benötigten Dateien kopierst du selbst zurück (z. B. `/etc/network/interfaces`). Schlägt ein Restore fehl, wird der
  halbe Ordner gelöscht. Verschlüsselte Backups werden mit dem Schlüssel wiederhergestellt, auch wenn die
  Verschlüsselung inzwischen aus ist.

**Verschlüsselung:** Beim ersten Speichern mit *Encryption* erzeugt das Plugin einen Schlüssel. **Sofort mit
*Export key* sichern** (Passwortmanager oder Ausdruck des Paper-Keys). Ohne den Schlüssel lassen sich die Backups
nicht wiederherstellen, und nach einer Neuinstallation des Hosts ist er sonst weg.

Nutzt die Host-Sicherung das Passwort eines PVE-Speichers, brauchst du nach einer Neuinstallation dasselbe Passwort
(bzw. Token-Secret) – es liegt dann nur in `/etc/pve/priv/storage/<speicher>.pw`. Notiere es separat.

**Wiederherstellen nach Neuinstallation** (Plugin noch nicht installiert), auf dem neuen Host:

```bash
export PBS_REPOSITORY='backup@pbs!pve-host@192.168.1.50:datastore1'
export PBS_PASSWORD='<token-secret>'
proxmox-backup-client snapshot list
proxmox-backup-client restore host/<knoten>/<zeit> etc.pxar /root/restore-etc     # ggf. --keyfile <schlüssel>
```

**Benachrichtigung:** Unter *Schedule & Retention → Notification* einstellen, wann PVE eine Nachricht schickt
(Standard: bei Fehler oder Warnung). Der Versand läuft über *Datacenter → Notifications*, also an die dort
eingerichteten Ziele (z. B. E-Mail an root). Wer nur diese Meldungen gezielt umleiten will, legt dort einen
Matcher mit dem Feld `type` = `homelab-host-backup` an.

### 2.9 Port Forwarding

![Port Forwarding](screenshots/port-forwarding.png)

Für Gäste in einem privaten Netz hinter einer öffentlichen IP, z. B. ein Root-Server mit `vmbr0` (öffentlich) und
`vmbr1` (privat, `10.10.10.1/24`). Die Bridge `vmbr1` legst du vorher unter *System → Network* oder mit dem *Network Wizard* (2.10) an.

- Oben: Status (Regeln aktiv, IP-Forwarding) und die IP-Adressen des Hosts.
- **Port forwards → Add**: eingehende Schnittstelle (öffentlich, vorausgewählt die mit der Standardroute), Protokoll
  (TCP, UDP, beides), öffentlicher Port oder Bereich (`60000-60010`), Ziel-IP des Gastes und optional Ziel-Port.
  Die Ziel-IP wählst du über *Guest* (VM/CT dieses Knotens) und *Guest address* aus – bevorzugt Adressen im privaten
  Netz, nicht an der Uplink-Bridge – oder trägst sie von Hand ein. Die Tabelle zeigt dann neben der Ziel-IP den Gast
  (Spalte *Guest*: ID und Name); *unknown* heißt, keine VM/kein CT dieses Knotens hat (noch) diese Adresse oder du darfst
  ihn nicht sehen.
  **Presets**: Web (80 + 443), SSH auf 2222 → 22, WireGuard (51820/udp), Plex (32400), Minecraft (25565) – dann nur
  noch Schnittstelle und Ziel-IP angeben.
- **Masquerading → Add**: privates Netz (`10.10.10.0/24`) und ausgehende Schnittstelle (`vmbr0`). Damit kommen die
  Gäste ins Internet.
- **Nur von bestimmten Absendern** (*Only from*, optional): IPv4-Adressen oder Netze, eine pro Zeile. Dann wird nur
  Verkehr dieser Absender weitergeleitet; alle anderen landen am Host selbst (dort meist ein geschlossener Port). Leer =
  von überall. Nachträglich ändern: Regel wählen → **Allowed sources**. Die Spalte *From* zeigt die Einschränkung.
  Gäste, die den Dienst über die öffentliche IP erreichen (Hairpin), sind nicht eingeschränkt. Bei einer wechselnden
  IP vom Provider greift die Regel nach dem nächsten Wechsel nicht mehr – dann die Adresse anpassen.
- **Meine Adressen**: Unter dem Feld *Only from* (und *Without password from* beim Zugriffsschutz) gibt es drei Knöpfe:
  *Insert my addresses* fügt deine gespeicherten Adressen ein, *Insert current IP* die Adresse, von der dein Browser
  gerade kommt (hinter VPN oder Router kann das von deiner öffentlichen IP abweichen), *Save as my addresses* speichert
  den Inhalt des Feldes für alle Dialoge (clusterweit). So musst du deine feste IP nur einmal eintippen.
- **Delete** entfernt die gewählte Regel sofort.
- **Weiterleitung auf dem Uplink** (Schnittstelle mit der Standardroute): Vorschau der nftables-Regeln, Rückfrage,
  danach 60 Sekunden Countdown *Keep changes* (siehe 2.1). Ports, über die du den Host selbst verwaltest
  (TCP 22, 8006, 3128, 5900-5999, 60000-60050 – auch als Teil eines Bereichs), werden dort abgelehnt; nur mit dem
  Haken *I know what I am doing* möglich. Tipp: SSH eines Gastes z. B. über das Preset *SSH on 2222 → 22*.

**Zusätzliche öffentliche IP (1:1 NAT)**, z. B. eine bei Hetzner gebuchte Zusatz-IP: Tabelle *1:1 NAT (additional
public IPs)* → **Add**. Eingehende Schnittstelle (meist `vmbr0`), die Zusatz-IP und die private IP des Gastes (über
*Guest*/*Guest address* auswählbar). Dann gehen **alle Ports** der Zusatz-IP an diesen Gast, und der Gast geht mit der
Zusatz-IP ins Internet (statt mit der Haupt-IP des Hosts). Der Gast bleibt im privaten Netz (Gateway = Host), eine
virtuelle MAC ist nicht nötig. Voraussetzungen:
- Der Provider leitet die Zusatz-IP an den Host (bei Hetzner Dedicated ist das bei Zusatz-IPs ohne eigene MAC so).
  Die Zusatz-IP **nicht** zusätzlich am Host eintragen – sonst landet sie beim Host (das Plugin fragt dann nach).
- Masquerading für das private Netz und – falls Gäste die Zusatz-IP von innen erreichen sollen – *Hairpin NAT*.
- Der Gast ist mit allen Ports offen im Internet: Firewall im Gast oder Gast-Firewall in PVE einschalten. Die
  Firewall des Hosts filtert diesen Verkehr nicht.

Abgelehnt werden die Haupt-IP des Hosts und doppelte Zuordnungen (eine Zusatz-IP je Gast). Ist die Zusatz-IP schon
von Hand an einen Gast geroutet (z. B. `up ip route add 203.0.113.20/32 dev vmbr1` in `/etc/network/interfaces`),
warnt die Vorschau: Das 1:1 NAT würde den Verkehr vor dieser Route abfangen. Anlegen geht dann nur mit dem Haken
*Add it anyway*; besser die Route vorher entfernen. Auf dem Uplink gibt es wie
bei Weiterleitungen Vorschau und 60-Sekunden-Countdown. Portweiterleitungen auf die Haupt-IP gelten weiter.

**Zusatz-IP oder Subnetz direkt für Gäste (Routing, ohne NAT)**: Tabelle *Routed public addresses (no NAT)* →
**Add**. Adresse (`203.0.113.20`) oder Netz (`203.0.113.16/29`, /24 bis /32) und die Bridge der Gäste (z. B. `vmbr1`
aus dem Network Wizard). Der Host leitet die Adressen dann an diese Bridge weiter; der Gast verwendet die öffentliche
Adresse selbst und sieht sie auch (wichtig z. B. für Mailserver, VPN, VoIP). Bei einem Subnetz sind alle Adressen
nutzbar, keine virtuelle MAC nötig. Gast-Einstellungen (zeigt auch die Vorschau):
- IPv4 `203.0.113.20/32`, Gateway = Adresse des Hosts auf der Bridge (z. B. `10.10.10.1`).
- Container in Proxmox VE: einfach so eintragen, PVE setzt die nötige Route selbst. VM: im Gast das Gateway als
  „on-link“ eintragen (Netplan `on-link: true`, `ip route add 10.10.10.1 dev eth0` + `default via 10.10.10.1`).
- Der Gast ist mit allen Ports offen im Internet – Firewall im Gast oder Gast-Firewall in PVE einschalten.

Voraussetzung wie bei 1:1 NAT: Der Provider routet die Adressen an den Host (Hetzner Dedicated: Zusatz-IPs und
Subnetze ohne eigene MAC). Die Adressen **nicht** am Host eintragen. Die Route gilt sofort, nach jedem Neustart und
wenn die Bridge neu startet; Spalte *Route* zeigt, ob sie gerade gesetzt ist. Vorschau und 60-Sekunden-Countdown wie
oben. Abgelehnt werden private Netze, Überschneidungen mit Netzen des Hosts, anderen Routen oder 1:1 NAT und Netze,
die deine eigene Adresse enthalten. **1:1 NAT oder Routing?** 1:1 NAT, wenn der Gast seine private IP behalten soll;
Routing, wenn er die öffentliche Adresse selbst braucht oder du ein ganzes Subnetz hast. **IPv6** brauchst du hier
nicht: dafür gibt es *IPv6 forwarding* (Optionen) bzw. den Network Wizard (2.10).

**Weiterleitungen außerhalb des Plugins** (z. B. von Hand gesetzte `post-up iptables -t nat ... -j DNAT`-Zeilen in
`/etc/network/interfaces`, andere nftables-Tabellen) erkennt das Plugin und zeigt sie in der Tabelle *Port forwards
outside this plugin (read only)* mit einem Hinweis oben. Es ändert oder löscht sie nie. Willst du denselben Port
(gleiche Schnittstelle, gleiches Protokoll, überlappender Port) auch hier weiterleiten, warnt die Vorschau: dann
greift nur eine der beiden Regeln, und welche, ist nicht vorhersehbar. Anlegen geht nur mit dem Haken *Add the
forward anyway*. Empfehlung: die manuelle Regel entfernen (Zeile in `interfaces` löschen, Regel mit
`iptables -t nat -D ...` entfernen) und die Weiterleitung hier anlegen – oder beides nur mit verschiedenen Ports.

**Routen außerhalb des Plugins** (z. B. `up ip route add 203.0.113.8/29 dev vmbr1` in `/etc/network/interfaces`)
zeigt die Tabelle *Routes outside this plugin (read only)*, mit Gateway, Schnittstelle und Herkunft (*boot* = beim
Start gesetzt, z. B. eine `up`-Zeile; *static* = von Hand oder von einem Werkzeug; *dhcp* = vom DHCP-Server). Die
Netze der Schnittstellen selbst und die Standardroute fehlen dort. Das Plugin ändert diese Routen nie. Es liest nur
den aktuellen Zustand: Routen einer Schnittstelle, die gerade nicht aktiv ist, sieht es nicht. Eine geroutete Adresse
(oben), die sich mit einer dieser Routen überschneidet, lehnt es ab; bei 1:1 NAT warnt die Vorschau.

Die Regeln liegen in einer eigenen nftables-Tabelle und gelten sofort und nach jedem Neustart. Weitergeleitete Ports
gehen am Host vorbei direkt zum Gast – den Gast selbst schützen (Firewall im Gast oder Gast-Firewall in PVE).
Gäste im privaten Netz brauchen als Gateway die IP des Hosts auf `vmbr1` (z. B. `10.10.10.1`).

**Options** (oben in der Leiste):
- **Hairpin NAT**: Gäste im privaten Netz erreichen weitergeleitete Dienste auch über die öffentliche IP (z. B.
  `https://app.example.com` aus dem LAN heraus). Braucht eine Masquerading-Regel für ihr Netz. Ändert sich die
  öffentliche IP, die Optionen einmal neu speichern.
- **IPv6 forwarding**: Gäste bekommen IPv6-Adressen aus einem an den Host gerouteten Netz, ohne NAT. Die gewählte
  Uplink-Schnittstelle behält dabei ihre automatische IPv6-Konfiguration (`accept_ra=2`).

### 2.10 Network Wizard (privates Netz, z. B. Hetzner)

![Network Wizard](screenshots/network-wizard.png)

Für gemietete Server mit einer öffentlichen IP. *Create private NAT network* richtet in einem Schritt ein:

1. eine neue Bridge ohne Netzwerkkarte (Vorschlag: nächste freie `vmbrN`, `10.10.10.1/24`, optional IPv6),
2. lädt die Netzwerkkonfiguration neu,
3. Masquerading des Netzes über die Uplink-Schnittstelle und auf Wunsch Hairpin NAT,
4. bei einer IPv6-Adresse auch IPv6-Forwarding.

Ablauf: Formular ausfüllen → *Next* → **Vorschau** (Änderung an `/etc/network/interfaces` und die NAT-Regeln) →
*Apply* und Rückfrage bestätigen → 60 Sekunden Countdown *Keep changes* (siehe 2.1). *Cancel* in der Vorschau
verwirft die vorbereitete Änderung. Ohne *Keep* werden Netzwerk und NAT automatisch auf den vorherigen Stand
zurückgesetzt.

Prüfungen: Ein Netz, das sich mit einer vorhandenen Schnittstelle überschneidet, wird abgelehnt. Liegt es nicht in
einem privaten Bereich (`10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`), fragt der Assistent nach – z. B. ist
`172.10.10.0/24` **kein** privates Netz, sondern gehört jemandem im Internet.

Bestehende Schnittstellen werden nicht verändert. Gibt es unter *System → Network* noch nicht angewendete
Änderungen, bricht der Assistent ab, weil er sonst auch diese anwenden würde.

Danach: Gäste mit `vmbr1`, IP z. B. `10.10.10.10/24` und Gateway `10.10.10.1` anlegen. Eingehende Verbindungen
über *Port Forwarding* oder den *Reverse Proxy* einrichten.

> Schritt für Schritt für einen Hetzner-Dedicated-Server (Englisch): [HETZNER.md](HETZNER.md).

> Hetzner: Gäste mit eigener öffentlicher Zusatz-IP direkt an der Uplink-Bridge brauchen die virtuelle MAC aus dem
> Robot, sonst sperrt Hetzner den Verkehr. Für das private Netz ist das nicht nötig.

### 2.11 IP Overview

![IP Overview](screenshots/ip-overview.png)

Alle Netzwerkkarten aller Gäste dieses Knotens: Bridge, VLAN, MAC, eingestellte IP (bei CTs `ip=`, bei VMs
Cloud-Init) und die tatsächlich genutzte IP (bei VMs nur mit installiertem und aktiviertem QEMU Guest Agent). Oben
die IPs des Hosts. **Doppelt vergebene Adressen** werden rot markiert.

Steht bei *Configured* `dhcp` (oder nichts), zeigt die Spalte `dhcp → 10.0.0.42/24`, also die Adresse, die der Gast
wirklich benutzt. In der Spalte *Live* steht bei fehlenden Werten der Grund: *QEMU Guest Agent is disabled* (in den
VM-Optionen *QEMU Guest Agent* aktivieren und den Agent im Gast installieren), *guest agent not reachable* (mit
Fehlertext) oder *stopped*. Der Agent wird nur gefragt, wenn er in der VM-Konfiguration aktiviert ist. CT-Adressen
werden je Netzwerkkarte über die MAC zugeordnet.

### 2.12 Disk Health

![Disk Health](screenshots/disk-health.png)

SMART-Werte aller Platten auf einen Blick: Zustand, Temperatur, Betriebsstunden, Verschleiß (SSD/NVMe),
defekte/ausstehende Sektoren, NVMe-Medienfehler. Auffällige Werte stehen in der Spalte *Warnings*. Platten im
Standby werden nicht aufgeweckt (*standby*). Darunter ZFS-Pools mit Zustand, Belegung und letztem Scrub.

### 2.13 Certificates

![Certificates](screenshots/certificates.png)

Ablaufdaten der Zertifikate: PVE-Zertifikate aller Cluster-Knoten (selbstsigniert und eigenes/ACME), die Cluster-CA
und alle Zertifikate in NPMplus. Weniger als 30 Tage Restlaufzeit werden orange, weniger als 14 Tage rot angezeigt.

### 2.14 Backup Coverage (Backup-Lücken)

![Backup Coverage](screenshots/backup-coverage.png)

Zeigt für jeden Gast, ob er wirklich gesichert wird:

- **No backup job** (rot): der Gast steckt in keinem Backup-Job (*Datacenter → Backup*).
- **Job disabled** (rot): der Gast steckt nur in Jobs, die ausgeschaltet sind – eine häufige Falle.
- **Never backed up** (rot): Job vorhanden, aber auf keinem Backup-Storage liegt ein Backup.
- **Last backup too old** (orange): das neueste Backup ist älter als die eingestellte Grenze (*Warn if older than*,
  Standard 2 Tage, wird im Browser gemerkt).
- **OK** (grün); Vorlagen (Templates) werden grau angezeigt.

Gezählt werden alle Backups auf allen Storages mit Inhalt „Backup“ (auch manuelle und PBS), mit Anzahl, Storages und
Prüfstatus (*Verified*) des neuesten Backups. Backups von Gast-IDs, die es nicht mehr gibt, stehen als Hinweis oben.
Der Tab nutzt nur die PVE-eigene API mit deinen Rechten: Gäste und Storages ohne Leserecht fehlen; ohne Recht auf die
Job-Liste (*Sys.Audit* auf `/`) wird „in Job“ aus der PVE-Liste „nicht gesicherte Gäste“ genommen (ohne Unterscheidung
aktiv/deaktiviert). *Only guests on this node* blendet Gäste anderer Knoten aus.

### 2.15 Community Scripts

![Community Scripts](screenshots/community-scripts.png)

Katalog des Projekts [community-scripts/ProxmoxVE](https://community-scripts.org) (LXC, VMs, Add-ons, PVE-Tools).

**Wichtig:** Das sind Skripte von Dritten, die **als root auf dem Proxmox-Host** laufen. Das Plugin führt nie selbst
ein Skript aus und ist nicht mit dem Projekt verbunden. Lies das Skript vor dem Start (Link *Review script*) und lege
vorher ein Backup oder einen Snapshot an.

1. Links filtern: Suchfeld, Typ (LXC containers, Virtual machines, Add-ons, PVE tools, TurnKey; mit Anzahl). Deaktivierte Skripte
   sind standardmäßig ausgeblendet (*Show disabled scripts*).
2. Skript in der Liste wählen: rechts stehen die Angaben, die das Plugin aus der Skriptdatei auf GitHub liest
   (wird nie ausgeführt): Betriebssystem, Ressourcen, Adresse der Weboberfläche, Container unprivilegiert/privilegiert,
   Architektur (arm64), ob sich das Skript selbst aktualisieren kann (LXC), Tags, Skript-Autor und Links (Website,
   Projekt auf GitHub, community-scripts.org, Skript auf GitHub). Verlinkt das Skript das GitHub-Repository der App,
   steht oben eine kurze Beschreibung von dieser GitHub-Seite, mit Angabe der Quelle. Ist ein Skript gelistet, hat aber (noch) keine Datei im Repository,
   sagt der Tab das.
3. **Copy command** kopiert den Installationsbefehl und
   zeigt ihn zusätzlich markiert in einem Fenster (falls der Browser oder eine Erweiterung das Kopieren verhindert:
   dort Strg+C drücken).
4. **Open Shell** kopiert den Befehl ebenfalls und öffnet die Shell des Knotens (braucht das Recht `Sys.Console`,
   sonst ist der Knopf grau). **Einfügen in der Shell:** Rechtsklick → *Einfügen*, Shift+Einfg oder Strg+Shift+V –
   Strg+V fügt im xterm.js-Fenster meist nicht ein. Dann Enter und den Fragen des Skripts folgen.

**Datenquelle:** Das Projekt hat seine volle Katalog-Schnittstelle am 2026-12-19 geschlossen. Die Betreiber haben danach
einen Skript-Index für Integrationen angeboten (unter der Bedingung, das Projekt zu nennen - der Tab tut das und zeigt
in der Statuszeile "Data: community-scripts.org"). Dieser Index ist die Standardquelle: Namen, Typen, Status
(deaktivierte Skripte sind markiert) und Ressourcen, aber **keine Beschreibungen, Hinweise, Standard-Zugänge oder
Kategorien des Projekts**. Die Kategorien links sind deshalb die Skripttypen. Logos werden aus dem Skriptnamen
erraten und ausgeblendet, wenn es keins gibt. Der Umschalter **Source -> GitHub file list** baut stattdessen eine Liste
aus den Dateinamen im GitHub-Repository des Projekts (keine Ressourcen, keine Deaktiviert-Markierungen). Die Wahl merkt
sich dein Browser; das Plugin liefert keine eigene Kopie des Katalogs mit. Lies das Skript (Link *Review script*) in
jedem Fall sorgfältig.

Der Index wird 24 Stunden auf dem Knoten zwischengespeichert (*Refresh catalog* lädt neu), die GitHub-Liste genauso,
getrennt, die Angaben zu einem Skript 7 Tage. Ist die Quelle nicht erreichbar, siehst du den letzten Stand mit einem
Hinweis. Der Knoten braucht ausgehendes HTTPS (community-scripts.org, GitHub). Im Hintergrund wird nichts aktualisiert:
nur wenn du den Tab nach dieser Zeit öffnest oder *Refresh catalog* klickst. Der kopierte Befehl lädt beim Ausführen
immer die aktuelle Fassung des Skripts – einer einen Tag alten Liste kann höchstens ein ganz neues Skript fehlen oder
ein entferntes noch drinstehen. Die Logos lädt dein Browser direkt von `cdn.jsdelivr.net` (nur Anzeige, nichts wird
gespeichert). Skripte mit Entwicklungs-Kennzeichen (Kolben-Symbol) stammen aus dem Entwicklungs-Repository und können
fehlen oder instabil sein.

### 2.16 Login Protection (fail2ban)

![Login Protection](screenshots/login-protection.png)

Sperrt Adressen, die immer wieder falsche Passwörter probieren – für die Anmeldung an Proxmox VE (GUI und API,
Port 8006) und für SSH. Wichtig für Knoten, die aus dem Internet erreichbar sind.

1. **Install and enable** (nur solange fail2ban fehlt): Einstellungen prüfen, dann installiert der Knoten fail2ban aus
   den Debian-Paketquellen (Task im Log) und schaltet den Schutz ein. Später änderst du alles über **Settings**.
2. Einstellungen:
   - *Protect*: Proxmox-VE-Anmeldung und/oder SSH (Debian schaltet den SSH-Schutz bei der Installation selbst ein; das
     Plugin stellt ihn so ein, dass er Fehlversuche von OpenSSH 10 auch bei abweichendem SSH-Start sieht). Gesperrt
     wird der SSH-Port 22; läuft SSH auf einem anderen Port, den Port in `/etc/fail2ban/jail.local` unter `[sshd]`
     eintragen.
   - *Failed logins until ban* / *Within* / *Ban for*: Standard 5 Fehlversuche in 10 Minuten → 60 Minuten Sperre.
     *Ban repeat offenders longer* verdoppelt die Sperre bei Wiederholungstätern (höchstens 1 Woche).
   - *A ban blocks*: normalerweise nur den angegriffenen Port (8006 bzw. SSH). Optional:
     - *All ports of this node*: die gesperrte Adresse erreicht keinen Dienst des Knotens mehr. Vorsicht: sperrst du
       dich versehentlich selbst aus, ist auch SSH zu – dann hilft nur die Konsole des Hosters/IPMI.
     - *Also forwarded traffic*: die Adresse erreicht auch weitergeleitete Dienste nicht mehr (Port-Weiterleitungen an
       Gäste, z. B. 80/443 an NPMplus). Gäste direkt an einer Bridge ohne NAT erfasst das nur bei eingeschalteter
       Proxmox-VE-Firewall.
     Beides ist standardmäßig aus. Beim Umschalten startet fail2ban neu (bestehende Sperren bleiben).
   - *Never ban*: deine gespeicherten Adressen (*Meine Adressen*, siehe 2.9), private Netze (10.x, 172.16-31.x,
     192.168.x, 100.64.x, IPv6 fc00::/7 und fe80::/10) und weitere Adressen. Mit **Insert current IP** trägst du die
     Adresse ein, von der du gerade zugreifst. Bereiche größer als /8 (IPv4) bzw. /16 (IPv6) lehnt der Tab ab. Der
     Knoten selbst (localhost), der NPMplus-Container und die Knoten des Clusters werden nie gesperrt.
3. Oben siehst du, ob fail2ban läuft, und je Schutz, wie viele Adressen gesperrt sind. Steht deine aktuelle Adresse
   nicht auf der Ausnahmeliste, zeigt der Tab eine Warnung.
4. *Banned addresses*: gesperrte Adressen mit Ende der Sperre. **Unban** hebt eine Sperre auf, **Unban all** alle.
5. *Failed Proxmox VE logins*: Fehlversuche der letzten 24 Stunden je Adresse mit den probierten Benutzernamen. Nur
   für Benutzer mit dem Recht *Sys.Syslog* auf dem Knoten (wie das Systemprotokoll), sonst bleibt die Liste leer.

**Ausgesperrt?** Über die Konsole des Hosters/IPMI oder per SSH: `fail2ban-client unban --all`. Eine Sperre blockiert
nur den Port des Schutzes (8006 bzw. SSH) für diese Adresse.

**Hinter dem Reverse Proxy:** Meldest du dich über NPMplus (*Proxmox VE Route*) an, sieht Proxmox VE den Container
als Absender. Der wird nie gesperrt – Anmeldungen über den Proxy begrenzt dieser Schutz daher nicht. Schütze die Route
mit *Access protection* (2.7).

fail2ban arbeitet **pro Knoten**: im Cluster auf jedem Knoten einrichten, der von außen erreichbar ist. Änderst du
*Meine Adressen*, übernimmt jeder Knoten mit eingeschaltetem *My addresses* die neue Liste sofort; klappt das auf einem
Knoten nicht, nennt die Meldung ihn – dort einmal *Settings* speichern. Beim
Deinstallieren des Plugins bleibt fail2ban mit diesen Einstellungen aktiv (entfernen: `apt remove fail2ban`).

### 2.17 Scheduled Tasks (Cronjobs)

![Scheduled Tasks](screenshots/scheduled-tasks.png)

Zeigt alles, was auf diesem Knoten nach Zeitplan läuft: Cronjobs mit Zeitplan (auch in Worten), nächstem Lauf, Benutzer,
Befehl und Quelle, darunter die systemd-Timer. Backup-Jobs der Gäste stehen unter *Datacenter → Backup*.

**Was du ändern kannst:** nur die Crontab von root (dieselbe wie `crontab -e` in der Shell) und nur, wenn du als
**root@pam** angemeldet bist. Einträge mit Schloss gehören dem System, Paketen oder anderen Benutzern; das Plugin ändert
sie nie. Andere Benutzer sehen die Liste, aber keine Befehle aus Benutzer-Crontabs (darin können Passwörter stehen).

**Add**, **Edit**, **Disable**/**Enable** und **Remove** laufen immer in zwei Schritten:

1. **Vorschau:** zeigt die Zeilen, die sich ändern, die nächsten drei Läufe und Warnungen, z. B. wenn der Befehl Daten löscht, den
   Host neu startet, Code aus dem Internet ausführt oder einen vollen Pfad braucht. *Continue* geht erst mit Häkchen; bei gefährlichen Befehlen
   tippst du zusätzlich `root` ein.
2. **Zweite Rückfrage** vor dem Speichern.

Der Zeitplan hat fünf Felder: Minute, Stunde, Tag, Monat, Wochentag. Beispiele: `0 3 * * *` = täglich um 03:00,
`*/15 * * * *` = alle 15 Minuten, `0 3 * * 0` = sonntags um 03:00, `@reboot` = bei jedem Start.

> **Achtung:** Der Befehl läuft unbeaufsichtigt als root. Probiere ihn vorher in der Shell aus. Die Warnungen erkennen
> nur typische Fälle; keine Warnung heißt nicht, dass ein Befehl harmlos ist.

Vor jeder Änderung wird die alte Crontab in `/var/lib/pve-homelab-tools/cron-backup/` gesichert (die letzten 20).
Zurückspielen: `crontab /var/lib/pve-homelab-tools/cron-backup/<datei>`.

### 2.18 DNS Aliases (DynDNS in Firewall-Regeln)

![DNS Aliases](screenshots/dns-aliases.png)

Firewall-Regeln von Proxmox VE nehmen nur Adressen an, keine Namen. Hat dein Anschluss zu Hause eine wechselnde
Adresse, verbindest du hier einen **Firewall-Alias** mit deinem DynDNS-Namen. Das Plugin prüft den Namen alle 5 Minuten
und aktualisiert den Alias.

1. **Add:** DNS-Name (z. B. `home.example.org`), Name des Alias (z. B. `home`), IPv4 oder IPv6. Die Vorschau zeigt die gefundene
   Adresse. Wählst du einen vorhandenen Alias, wird seine Adresse ersetzt.
2. Den Alias in einer Firewall-Regel verwenden: *Datacenter → Firewall → Add*, Feld *Source*: `dc/home`. Das geht auch bei Knoten und Gästen.

Gut zu wissen:

- Lässt sich der Name nicht auflösen, **bleibt die letzte Adresse**, und *Status* nennt den Grund.
- Ein Alias enthält eine Adresse. Für IPv4 und IPv6 legst du zwei Aliase an. Hat ein Name mehrere Adressen, wird nur eine davon verwendet.
- Nach einem Adresswechsel kann es ein paar Minuten dauern, bis du wieder hineinkommst (5 Minuten plus die Lebensdauer des DNS-Eintrags).
  *Resolve now* prüft sofort.
- Private Adressen werden abgelehnt, außer du erlaubst sie (nur für Namen aus deinem eigenen DNS-Server).
- Der Alias `local_network` (Lockdown, 2.6) kann keinem Namen folgen, und Port-Weiterleitungen (2.9) nutzen keine Aliase.
- **Remove** beendet nur die Aktualisierung; der Alias bleibt mit der letzten Adresse. Ohne Regeln kannst du ihn gleich mit löschen.

> **Achtung:** Wer den DNS-Namen kontrolliert, bestimmt, welche Adresse deine Regeln durchlassen. Schütze dein DynDNS-Konto und
> behalte einen zweiten Weg zum Host (VPN, Konsole des Hosters).

---

## 3. Betrieb im Cluster (z. B. 2 Knoten)

- **Auf jedem Knoten installieren.** Die Patches liegen in lokalen Dateien jedes Knotens. Fehlt das Plugin auf
  einem Knoten, sind die Tabs zwar sichtbar, aber die Aufrufe für diesen Knoten schlagen fehl.
  Ablauf: Ordner auf jeden Knoten kopieren und dort `bash install.sh install` ausführen.
- **Tabs gelten pro Knoten.** *Network Storage*, *Backup Tasks*, *Single Node*, *Host Backup*, *Port Forwarding*,
  *IP Overview*, *Disk Health*, *Scheduled Tasks* und *Login Protection* (seit 0.11.2 auch die Gäste-Liste in *Simple Firewall*) zeigen und ändern nur den Knoten, den du links ausgewählt hast (die Anfrage wird an
  diesen Knoten weitergeleitet, dort muss das Plugin also auch installiert sein). Host-Backups und Port-Weiterleitungen
  richtest du je Knoten einzeln ein.
- **Firewall-Presets** gelten wahlweise für den ganzen Cluster (`cluster.fw`) oder nur für einen Knoten (`host.fw`).
  Lockdown gilt immer für alle Knoten: das Verwaltungsnetz muss dann alle Knoten enthalten (Cluster-Kommunikation
  über Corosync erlaubt PVE automatisch). Gleichzeitige Änderungen werden clusterweit gesperrt (Lock).
- **Reverse Proxy:** CT-ID und NPMplus-Login liegen in `/etc/pve` und sind auf allen Knoten gleich. Der Tab
  funktioniert auf jedem Knoten: Das Plugin leitet die Anfragen automatisch an den Knoten weiter, auf dem der
  NPMplus-CT gerade läuft (Karte *Node*), auch nach einer Migration.
- **HA ausschalten (*Single Node*)** ist für einen echten Cluster meist nicht sinnvoll. Wenn doch, auf beiden Knoten
  ausschalten und nur, wenn keine HA-Ressourcen eingerichtet sind.
- **Quorum bei 2 Knoten:** Fällt ein Knoten aus, verliert der andere das Quorum. Dann ist `/etc/pve` nur lesbar,
  alles Speichernde im Plugin schlägt fehl (Presets, Reverse-Proxy-Einstellungen), und Gäste lassen sich nicht
  starten. Abhilfe: ein QDevice als dritte Stimme (z. B. auf einem Raspberry Pi), siehe Proxmox-Doku
  „Corosync External Vote Support“. Für einen Notfall: `pvecm expected 1` auf dem verbliebenen Knoten.

---

## 4. Gespeicherte Daten

| Ort | Inhalt |
|---|---|
| `/etc/pve/homelab-tools/npmplus.json` | CT-ID und Port des clusterweiten NPMplus-Containers |
| `/etc/pve/homelab-tools/npmplus/<knoten>.json` | dasselbe für den eigenen NPMplus eines Knotens |
| `/etc/pve/priv/homelab-tools/npmplus-credentials.json`, `npmplus-credentials-<knoten>.json` | NPMplus-Login (nur root) |
| `/etc/pve/firewall/cluster.fw`, `/etc/pve/nodes/<knoten>/host.fw` | Regeln aus den Firewall-Presets, Lockdown-Alias |
| `/etc/pve/homelab-tools/firewall-state.json` | vorherige Eingangs-Policy (für das Entfernen von Lockdown) |
| `/etc/pve/homelab-tools/host-backup/<knoten>.json` | Host-Backup-Einstellungen (ohne Passwort) |
| `/etc/pve/priv/homelab-tools/host-backup-<knoten>.json` / `.key` | PBS-Passwort/Token-Secret, Schlüssel (nur root) |
| `/etc/systemd/system/pve-homelab-host-backup.timer` | Zeitplan der Host-Backups (pro Knoten) |
| `/etc/pve/homelab-tools/nat/<knoten>.json` | Port-Weiterleitungen und Masquerading |
| `/etc/pve-homelab-tools/nat.nft`, `pve-homelab-nat.service` | erzeugte nftables-Regeln, Laden beim Start (pro Knoten) |
| `/var/lib/pve-homelab-tools/rollback/<id>/` | Sicherung einer Änderung, die auf *Keep changes* wartet, mit `revert.sh` (pro Knoten, wird nach Bestätigung gelöscht) |
| `/etc/pve/homelab-tools/login-protection/<knoten>.json` | Einstellungen des Login-Schutzes |
| `/etc/fail2ban/filter.d/hotte-pve.conf`, `/etc/fail2ban/jail.d/zz-hotte-pve-tools.conf` | erzeugte fail2ban-Konfiguration (pro Knoten) |
| `/etc/pve/homelab-tools/dns-aliases.json` | Firewall-Aliase, die einem DNS-Namen folgen |
| `/etc/systemd/system/hotte-pve-tools-dns.timer` | prüft diese Namen alle 5 Minuten (pro Knoten) |
| `/var/lib/pve-homelab-tools/cron-backup/` | alte Fassungen der Crontab von root (letzte 20, pro Knoten) |
| `/var/cache/hotte-pve-tools/community-scripts-index.json` | Zwischenspeicher des Community-Scripts-Index (24 h, kann gelöscht werden; pro Knoten) |
| `/var/cache/hotte-pve-tools/community-scripts-github.json` | Zwischenspeicher der GitHub-Dateiliste (24 h, kann gelöscht werden; pro Knoten) |
| `/var/cache/hotte-pve-tools/community-scripts-details/` | Zwischenspeicher der Skript-Angaben von GitHub (7 Tage, kann gelöscht werden; pro Knoten) |

`/etc/pve` wird im Cluster automatisch auf alle Knoten verteilt.

---

## 5. Probleme

| Problem | Lösung |
|---|---|
| Tabs fehlen | Strg+Shift+R; `bash install.sh status`; nach PVE-Update neu installieren |
| Fehler im Tab | Browser-Konsole (F12) und `journalctl -u pveproxy -u pvedaemon -n 50` ansehen |
| „NPMplus login failed“ | E-Mail/Passwort prüfen; Konto ohne 2FA verwenden |
| Zertifikat schlägt fehl | DNS-Eintrag und Port 80/443 zum Proxy prüfen; Details in NPMplus |
| Container-Erstellung bricht ab | Task-Log ansehen (*Knoten → Tasks*), Internetzugang des Hosts prüfen |
| Host-Backup: „fingerprint … not verified“ | Fingerprint im Tab eintragen (*Read*) |
| Host-Backup: „permission check failed“ | Rechte des Tokens auf dem Datastore prüfen (DatastoreBackup) |
| Host-Backup: Prune schlägt fehl | Token braucht *Datastore.Prune* oder Aufbewahrung leer lassen |
| Zeitplan läuft nicht | `systemctl status pve-homelab-host-backup.timer`, `systemctl list-timers` |
| Port-Weiterleitung geht nicht | Gateway des Gastes = Host-IP auf der privaten Bridge? Firewall im Gast? `nft list table ip pve_homelab_nat` |
| Lockdown hat ausgesperrt | 60 Sekunden warten (automatisches Zurücksetzen); sonst an der Host-Konsole: `pve-firewall stop`, dann Lockdown im Tab entfernen |
| „Another change … is still waiting for confirmation“ | Erst die wartende Änderung bestätigen oder zurücksetzen (Tab neu öffnen zeigt das Fenster) |
| Countdown abgelaufen, Seite reagiert nicht | 1 Minute warten, Seite neu laden – der Host hat zurückgesetzt; Protokoll: `journalctl -t pve-homelab-tools` |
