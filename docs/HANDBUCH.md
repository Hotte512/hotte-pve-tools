# Handbuch — Hotte Lab Tools for Proxmox VE

Benutzerhandbuch für das Plugin (Stand **v0.7.0**, Proxmox VE 9.x).
Technische Details: `README.md`, `docs/API.md`; Testablauf: `docs/TESTING.md`.

> Noch nicht auf einem echten Host getestet. Zuerst auf einem Testhost installieren, vorher einen Snapshot machen.

---

## 1. Installation

### 1.1 Voraussetzungen

- Proxmox VE 9.x (geprüft gegen 9.3.1), Zugang als `root` per SSH
- Auf Windows: PowerShell (bringt `ssh`/`scp` mit) oder WinSCP + PuTTY

### 1.2 Plugin-Ordner auf den Host kopieren

**PowerShell** (Beispiel-IP durch die des Testhosts ersetzen):

```powershell
scp -r C:\Pfad\zu\hotte-pve-tools root@192.168.1.10:/root/hotte-pve-tools
```

Wenn `/root/hotte-pve-tools` schon existiert (Update), vorher auf dem Host löschen:
`rm -rf /root/hotte-pve-tools` – sonst landet der Ordner als Unterordner darin.

**WinSCP:** Verbindung „SCP“ oder „SFTP“, Benutzer `root`, den Plugin-Ordner nach `/root/` ziehen und dort in
`hotte-pve-tools` umbenennen.

### 1.3 Installieren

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

### 1.4 Prüfen

```bash
bash tests/smoke-test.sh    # alle Zeilen sollten [PASS] sein
```

### 1.5 Nach einem PVE-Update

Updates von `pve-manager` überschreiben die gepatchten Dateien, die Tabs verschwinden dann. Einfach erneut
`bash install.sh install` ausführen.

### 1.6 Deinstallieren

```bash
bash install.sh uninstall
```

Entfernt die Plugin-Blöcke aus den PVE-Dateien und die Plugin-Dateien. Gespeicherte Einstellungen in
`/etc/pve/homelab-tools/` und `/etc/pve/priv/homelab-tools/` sowie Firewall-Regeln bleiben erhalten,
ebenso ein angelegter NPMplus-Container.

---

## 2. Bedienung

Alle Funktionen erscheinen als zusätzliche Einträge im Menü eines Knotens (*Datacenter → Knoten*), am Ende der Liste.

### 2.1 Network Storage

Zeigt alle NFS-/CIFS-Speicher mit Server, Freigabe und Status.

- **Reconnect** – hängt den gewählten Speicher aus (auch bei hängender Verbindung) und wieder ein.
  Läuft gerade ein Backup auf diesen Speicher, verweigert das Plugin den Reconnect.
- **Force Reconnect** – wie Reconnect, auch wenn gerade ein Backup darauf läuft (das Backup bricht dann ab).

### 2.2 Backup Tasks

Zeigt laufende Backup-Jobs und Gäste, die noch eine Backup-Sperre haben.

- **Stop Task** – beendet den gewählten Backup-Task sauber.
- **Force Kill** – beendet hängende Backup-Prozesse des gewählten Gastes hart und räumt danach auf.
- **Clean Locks** – entfernt nur übrig gebliebene Backup-Sperren (`lock: backup`), ohne Prozesse zu beenden.

Alle Aktionen fragen vorher nach. Es werden nur Prozesse des gewählten Tasks bzw. Gastes beendet.

### 2.3 Single Node

Für Einzelknoten ohne Cluster: zeigt Cluster-/Quorum-Status und die HA-Dienste.

- **Disable HA Services** – stoppt und deaktiviert `pve-ha-crm` und `pve-ha-lrm` (spart Ressourcen, keine
  unnötigen Schreibzugriffe).
- **Enable HA Services** – macht das rückgängig.

### 2.4 Simple Firewall

Übersicht über den Firewall-Status von Host und Gästen, dazu Vorlagen (Presets) per Klick:
Web Server, SSH, Mail Server, DNS, Database, Monitoring, PVE Access, Lockdown.

- Ein Preset fügt die passenden ACCEPT-Regeln in `/etc/pve/firewall/cluster.fw` ein (gilt für **alle** Knoten).
  Schon vorhandene Regeln werden nicht doppelt angelegt.
- Entfernen geht derzeit nur unter *Datacenter → Firewall*.
- **Achtung:** „Lockdown“ sperrt noch nichts, es fügt nur den Zugriff auf Port 8006 hinzu.

### 2.5 Reverse Proxy (NPMplus)

Steuert **NPMplus · Hotte** (github.com/Hotte512/NPMplus) in einem eigenen LXC-Container.

**Einrichtung (einmalig)**

1. *Setup → Create NPMplus LXC*: freie CT-ID, Speicher, Bridge und IP (DHCP oder fest) wählen. Das Plugin startet
   den NPMplus-Installer als PVE-Task. Das Task-Fenster zeigt den Fortschritt, das dauert einige Minuten.
   Alternativ *Setup → Use existing NPMplus LXC*, wenn NPMplus schon in einem Container läuft.
2. *Open NPMplus* öffnet `https://<CT-IP>:81`. Dort einmal das Admin-Konto anlegen.
3. *Setup → NPMplus Login*: E-Mail und Passwort eines NPMplus-Kontos eintragen. Das Plugin prüft den Login
   sofort. Das Konto darf **keine 2FA** haben, sonst kann das Plugin die API nicht nutzen.

Der Login wird nur für root lesbar auf dem Host gespeichert und nie an den Browser geschickt.

**Statuskarten** oben im Tab: Container läuft? NPMplus läuft? Admin angelegt? Plugin-Login gespeichert?
Hinweise darunter sagen, was als Nächstes zu tun ist.

**Proxy-Hosts**

- **Add Host** – Domain(s), Ziel (`http`/`https`, Host/IP, Port), optional:
  - *SSL*: holt ein Let's-Encrypt-Zertifikat. Die Domain muss per DNS schon auf den Proxy zeigen, Port 80 muss
    erreichbar sein. Für Wildcard-Domains nicht möglich.
  - *Force HTTPS*: leitet HTTP auf HTTPS um.
  - *Access List*: eine in NPMplus angelegte Zugriffsliste.
- **Delete** – löscht den gewählten Host (das Zertifikat bleibt in NPMplus).
- **Open NPMplus** – für alles Weitere (Zertifikate, Streams, Weiterleitungen, Einstellungen).

---

## 3. Betrieb im Cluster (z. B. 2 Knoten)

- **Auf jedem Knoten installieren.** Die Patches liegen in lokalen Dateien jedes Knotens. Fehlt das Plugin auf
  einem Knoten, sind die Tabs zwar sichtbar, aber die Aufrufe für diesen Knoten schlagen fehl.
  Ablauf: Ordner auf jeden Knoten kopieren und dort `bash install.sh install` ausführen.
- **Tabs gelten pro Knoten.** *Network Storage*, *Backup Tasks* und *Single Node* zeigen und ändern nur den Knoten,
  den du links ausgewählt hast.
- **Firewall-Presets gelten für den ganzen Cluster.** Sie landen in `cluster.fw` und wirken auf allen Knoten mit
  aktivierter Firewall. Gleichzeitige Änderungen werden clusterweit gesperrt (Lock).
- **Reverse Proxy:** CT-ID und NPMplus-Login liegen in `/etc/pve` und sind auf allen Knoten gleich. Der NPMplus-CT
  läuft aber auf genau einem Knoten, und das Plugin erreicht ihn nur von dort. Den Tab *Reverse Proxy* also auf
  dem Knoten öffnen, auf dem der CT läuft. Nach einer Migration des CT einfach dort weiterarbeiten.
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
| `/etc/pve/homelab-tools/npmplus.json` | CT-ID und Port des NPMplus-Containers |
| `/etc/pve/priv/homelab-tools/npmplus-credentials.json` | NPMplus-Login (nur root) |
| `/etc/pve/firewall/cluster.fw` | Regeln aus den Firewall-Presets |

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
