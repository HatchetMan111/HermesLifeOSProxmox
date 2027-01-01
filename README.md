# HermesLifeOSProxmox

One-Click-Installer für [Hermes Life OS](https://github.com/Lethe044/hermes-life-os) (`Lethe044/hermes-life-os`, MIT): ein local-first Self-Tracking-System (Stimmung, Energie, Stress, Schlaf, Wasser, Gewohnheiten, Ernährung, Aufgaben, Finanzen, Projekte …) mit 456 Tools, optionalem Chat-Agenten und einem modernen Weboberflächen-Dashboard mit direktem Check-in – als unprivilegierter LXC-Container auf Proxmox VE.

![Vorschaubild der Web-UI von Hermes Life OS](docs/preview.png)

<details>
<summary>Mobile Ansicht (390×844)</summary>

![Mobile Ansicht des Dashboards](docs/preview-mobile.png)

</details>

Upstream-Paket: [`hermes-life-os` auf PyPI](https://pypi.org/project/hermes-life-os/) (Python ≥ 3.10) · Installer **v1.2.0**

Kein Docker, kein Cloud-Konto, keine externen Requests: Der Installer legt einen Debian-Container an, installiert das PyPI-Paket `hermes-life-os[web,encryption]` in ein venv, baut aus diesem Repository das React/Vite-Dashboard und richtet zwei systemd-Services ein: das öffentliche Dashboard `hermes-life-os-dashboard` auf Port 8080 (Check-in, Auswertung, PWA) und das interne Upstream-Dashboard `hermes-life-os-web` nur auf `127.0.0.1:18090`. Daten liegen ausschließlich im Container unter `/var/lib/hermes-life-os/.hermes/life-os` (JSON).

> Hermes Life OS ist nicht mit [Hermes Agent](https://hermesagent.com) (NousResearch) zu verwechseln. Es entstand für dessen Hackathon, ist aber eine eigenständige Python-App – kein Plugin für den Hermes-Agent-Container.

## Installation

Auf dem Proxmox-Host als root:

```bash
bash -c "$(wget -qLO - https://raw.githubusercontent.com/HatchetMan111/HermesLifeOSProxmox/main/install/hermes-life-os.sh)"
```

Mit Optionen (direkt hinter dem schließenden Anführungszeichen):

```bash
bash -c "$(wget -qLO - https://raw.githubusercontent.com/HatchetMan111/HermesLifeOSProxmox/main/install/hermes-life-os.sh)" --id 215 --provider openrouter --api-key sk-or-...
```

Komplett ohne Rückfragen (Defaults + Umgebungsvariablen):

```bash
CTID=215 CPU=1 RAM=1024 DISK=4 \
PROVIDER=openrouter API_KEY=sk-or-... \
bash -c "$(wget -qLO - https://raw.githubusercontent.com/HatchetMan111/HermesLifeOSProxmox/main/install/hermes-life-os.sh)" --non-interactive
```

Der Installer fragt interaktiv nach Container-ID, CPU, RAM, Disk, Unprivileged, optionaler statischer IP und Root-Passwort (Defaults in eckigen Klammern). LLM-Provider und API-Key sind optional und können später in der Env-Datei ergänzt werden.

## Was das Script tut

1. Prüft Templates (`pveam update`/`available`/`download`) und lädt **Debian 12** (Python 3.11; Fallback Debian 13), passend zur Host-Architektur (`amd64`/`arm64`).
2. Wählt den Storage automatisch: Thin-Pools (`lvmthin`/`zfs`/`btrfs`) nur, wenn nach der Disk **mindestens 25 % (min. 5 GB) Reserve** frei bleiben; sonst `dir`/`lvm` mit genug Platz. Reicht nirgends genug, bricht es **vor** `pct create` ab.
3. Ermittelt die aktuelle Version von PyPI (`pypi.org/pypi/hermes-life-os/json`, Fallback `1.64.0`) – oder nutzt `--version`.
4. Erstellt unprivilegierten LXC (`--unprivileged 1`, `nesting=1,keyctl=1`, `onboot=1`, `start=1`, Hostname `hermes-life-os`, ASCII-Beschreibung).
5. Installiert im CT `ca-certificates curl git nodejs npm python3 python3-venv` mit apt-Lock-Retry, `--no-install-recommends` (spart hunderte nicht benötigte Pakete), 3× Netz-Retries für `pip` und `npm ci` sowie `apt-get check`, legt Systemuser `hermes-life-os` mit Gruppe und `/var/lib/hermes-life-os` (0700) an.
6. Erstellt `/opt/hermes-life-os/.venv` und installiert `hermes-life-os[web,encryption]` (optional gepinnt via `==X.Y.Z`).
7. Wendet einen **idempotenten Mobile-CSS-Patch** auf das interne Upstream-Dashboard an (Fallback; der öffentliche Port wird vom modernen Dashboard bedient).
8. Klont dieses Installer-Repo nach `/opt/hermes-life-os/ui-src` (bei Update: `git fetch` + `reset --hard`), baut das React/Vite-Frontend mit `npm ci --no-audit --no-fund && npm run build` (mit Retry und Cache-Cleanup bei transienten Registry-Timeouts) und kopiert `dashboard/*.py` (Server + Service-Modul) sowie `dashboard/dist` inklusive PWA-Assets nach `/opt/hermes-life-os/dashboard`. Kein CDN, keine Webfonts, keine externen Requests.
9. Schreibt `/etc/hermes-life-os/hermes-life-os.env` (0600, `hermes-life-os:hermes-life-os`) mit `HOME=/var/lib/hermes-life-os`, `HERMES_LIFE_OS_PORT` und optional `LIFE_OS_PROVIDER` / `OPENROUTER_API_KEY` / `OPENAI_API_KEY` / `ANTHROPIC_API_KEY` / `OLLAMA_HOST`.
10. Schreibt zwei gehärtete systemd-Units (`ProtectSystem=strict`, `ProtectHome=true`, `NoNewPrivileges`, `PrivateTmp`, `ReadWritePaths=/var/lib/hermes-life-os`, `Restart=always`):
    - `hermes-life-os-web.service` (Upstream-Flask-Dashboard, nur `127.0.0.1:18090`)
    - `hermes-life-os-dashboard.service` (modernes React-UI + API inkl. Check-in, öffentlich `0.0.0.0:8080`)
11. Verlinkt alle `hermes-life-os*`-CLIs nach `/usr/local/bin` und legt den Env-Wrapper `/usr/local/bin/hermes-life-os-shell` an.
12. Verifiziert: beide Services `active`, `onboot=1`, `GET /` = 200, `GET /api/dashboard-data` liefert JSON (`entry_count`), `GET /api/healthz` meldet `status: ok`, `manifest.webmanifest` und `sw.js` antworten; bei Fehlern gibt es die vollständige Fehlerkette inklusive `systemctl status` und `journalctl` beider Dienste.

## Ressourcen

| Lastprofil | vCPU | RAM | Disk |
|---|---|---|---|
| Standard (Dashboard + Check-in + Tool-CLI) | 1 | 1024 MB | 4 GB |
| Viele Profile / große Datenmengen | 1–2 | 1024–2048 MB | 8 GB |
| Zusätzlich lokales Ollama im selben CT | 2–4 | 4096 MB+ | 16 GB+ (Modell ~5 GB) |

Defaults: **1 vCPU, 1024 MB RAM, 512 MB Swap, 4 GB Disk, DHCP (`vmbr0`)**. Der Build installiert Node.js/npm nur im Container und entfernt `node_modules` nach dem Build wieder; das fertige Dashboard braucht im Betrieb nur wenige MB RAM.

## Produktiv nutzen – Schritt für Schritt

1. **Vorbereiten und absichern:** Vor der Installation ein Backup/Snapshot der bestehenden CTs/VMs bzw. der Proxmox-Konfiguration anlegen. Auf dem Host prüfen, dass genug Storage frei ist und keine fremden `pct create`-Läufe aktiv sind.
2. **Installieren:** Den One-Liner oben auf dem Proxmox-Host als root ausführen. Interaktiv ID, CPU, RAM, Disk, Unprivileged, optional statische IP und Root-Passwort bestätigen (oder `--non-interactive` mit Env-Variablen). Das Root-Passwort wird einmal am Ende angezeigt und sollte danach geändert werden (`pct exec <CTID> -- passwd`).
3. **Dashboard öffnen:** Nach Abschluss zeigt die Zusammenfassung `URL: http://<CT-IP>:8080`. Die Oberfläche ist sofort nutzbar, auch ohne LLM-Provider. **Es gibt kein Login** – das Dashboard ist für das Heimnetz gedacht (siehe Sicherheit).
4. **Erste Schritte im Dashboard:**
   - **Heute festhalten:** Stimmung und Stress per Regler, Energie über drei Stufen, Schlafdauer und Erholung, Wasser über „1 Glas“/„2 Gläser“. Jeder Tipp speichert sofort und bestätigt mit Toast.
   - **Nachtrag:** Über „Gestern“ oder „Anderer Tag“ Werte für einen vergangenen Tag (bis 365 Tage zurück) nachtragen.
   - **Gewohnheiten:** Karte „Gewohnheiten“ – neue Gewohnheit eintragen und anlegen; sie wird für heute gleich abgehakt. Täglich „Heute erledigt“ antippen; der Streak wächst. Entfernen mit Bestätigung.
   - **Letzte Einträge:** Zeigt die letzten Check-ins; über das Papierkorb-Symbol mit Bestätigung löschen, wenn du dich vertippt hast.
   - **Auswertung:** Kennzahlen-Karten, Verlauf (Zeitraum 7–90 Tage), Wochenvergleich, Muster/Korrelationen und Gewohnheiten erscheinen, sobald Daten für den Zeitraum vorliegen.
   - **Design:** Dark/Light-Umschalter oben rechts; die Einstellung bleibt lokal im Browser gespeichert.
5. **LLM-Provider (optional) für Chat/Agent:** In `/etc/hermes-life-os/hermes-life-os.env` `LIFE_OS_PROVIDER` und den passenden Key setzen (oder bei Installation/Update `--provider … --api-key …`). Danach beide Dienste neu starten:
   ```bash
   pct exec <CTID> -- nano /etc/hermes-life-os/hermes-life-os.env
   pct exec <CTID> -- systemctl restart hermes-life-os-web hermes-life-os-dashboard
   ```
   Chat-Beispiel: `pct exec <CTID> -- /usr/local/bin/hermes-life-os-shell -c 'hermes-life-os --mode chat'`. Tool-CLI ohne LLM: `… -c 'hermes-life-os-tool list'`. Die Env-Datei bleibt bei `--update` erhalten (0600).
6. **Netzwerk, Firewall, HTTPS:** Port 8080 nur im LAN erreichbar lassen. Für Zugriff von außen einen Reverse-Proxy mit Authentifizierung (Caddy/nginx) oder Tailscale davorsetzen. **PWA-Installation und Offline-Funktion** brauchen einen Secure Context (HTTPS oder `localhost`): Über `http://<CT-IP>:8080` funktionieren Manifest, Icons und iOS-Web-Clip, aber kein Service Worker. Test über `localhost` per SSH-Tunnel:
   ```bash
   ssh -L 8080:<CT-IP>:8080 root@10.120.1.11
   # dann http://localhost:8080 im Browser öffnen
   ```
7. **Backup und Restore:** Daten liegen in `/var/lib/hermes-life-os/.hermes/life-os/`. Beispiel-Backup vom Host:
   ```bash
   pct exec <CTID> -- tar -czf /root/life-os-backup.tgz -C /var/lib/hermes-life-os/.hermes life-os
   pct pull <CTID> /root/life-os-backup.tgz ./life-os-backup.tgz
   ```
   Restore: Container stoppen, Datenverzeichnis sichern/ersetzen, Container starten, Dashboard prüfen. Ein Restore-Test gehört zu jeder Sicherung. `LIFE_OS_ENCRYPTION_KEY` sicher aufbewahren – ohne Key sind verschlüsselte Daten nicht wiederherstellbar.
8. **Updates:** Derselbe veröffentlichte One-Liner mit `--update` (optional `--provider/--api-key/--version`). Er erhält Env/Keys/Port/Daten, baut das Frontend neu und startet beide Dienste. Status: `… --status`. Logs: `pct exec <CTID> -- journalctl -u hermes-life-os-dashboard -f` bzw. `-u hermes-life-os-web`.
9. **Monitoring und Reboot:** `onboot: 1` ist gesetzt; nach `pct reboot <CTID>` prüft der Installer bei Bedarf erneut per `--status` oder `curl http://<CT-IP>:8080/api/healthz`. Auf dem Host laufen keine eigenen Dienste.
10. **Sicherheit:** Root-Passwort des Containers ändern; Env-Datei bleibt 0600; kein Internet-Expose ohne Auth-Proxy; keine Secrets in Tickets/Logs; vor Updates Backup. Die schreibenden API-Endpunkte akzeptieren nur JSON (kein Cross-Site-Form-Post) und sind ausschließlich im Heimnetz gedacht.
11. **Deinstallieren:** `… --uninstall --id <CTID>` stoppt und löscht den Container samt Daten (`pct destroy --purge`). Heruntergeladene Templates im Storage bleiben erhalten. Vorher Backup prüfen.

## Verwaltung

```bash
# Status (Container, Dienste, Version, Provider, URL)
bash -c "$(wget -qLO - https://raw.githubusercontent.com/HatchetMan111/HermesLifeOSProxmox/main/install/hermes-life-os.sh)" --status

# Update (PyPI-Paket + Dashboard-Build + Dienste; Env/Keys/Port/Daten bleiben erhalten)
bash -c "$(wget -qLO - https://raw.githubusercontent.com/HatchetMan111/HermesLifeOSProxmox/main/install/hermes-life-os.sh)" --update

# Update mit neuem Provider/Key oder gepinnter Version
bash -c "$(wget -qLO - https://raw.githubusercontent.com/HatchetMan111/HermesLifeOSProxmox/main/install/hermes-life-os.sh)" --update --provider openai --api-key sk-...
bash -c "$(wget -qLO - https://raw.githubusercontent.com/HatchetMan111/HermesLifeOSProxmox/main/install/hermes-life-os.sh)" --update --version 1.64.0

# Deinstallation (löscht Container inkl. aller Hermes-Life-OS-Daten!)
bash -c "$(wget -qLO - https://raw.githubusercontent.com/HatchetMan111/HermesLifeOSProxmox/main/install/hermes-life-os.sh)" --uninstall --id 215

# Debug (bash -x)
bash -c "$(wget -qLO - https://raw.githubusercontent.com/HatchetMan111/HermesLifeOSProxmox/main/install/hermes-life-os.sh)" --debug --status
```

`--status`/`--update`/`--uninstall` finden den Container über Hostname `hermes-life-os`; bei abweichender ID `--id <CTID>` angeben. `--yes`/`-y` ist ein Alias für `--non-interactive`. Ein Port-Wechsel per `--update --port` wird abgelehnt (vorhandener Port aus Env/Unit).

## Optionen

```
--id ID            Container-ID (Default: pvesh nextid / nächste freie)
--storage NAME     Storage fürs rootfs (Default: automatisch, Thin-Pool mit Reserve bevorzugt)
--rootfs GB        Disk-Größe (Default: 4)
--cores N          vCPUs (Default: 1)
--memory MB        RAM in MB (Default: 1024)
--swap MB          Swap in MB (Default: 512)
--bridge BR        Netzwerk-Bridge (Default: vmbr0)
--ip CIDR          Statische IP, z. B. 192.168.1.50/24 (+ --gateway)
--gateway GW       Gateway für statische IP
--password PW      Root-Passwort des CTs (Default: automatisch generiert)
--privileged       Privileged Container (nicht empfohlen)
--port PORT        Port des öffentlichen Dashboards (Default: 8080; 18090 intern reserviert)
--version X.Y.Z    PyPI-Version pinnen (Default: aktuelle Version von PyPI)
--provider NAME    ollama | openai | anthropic | openrouter
--api-key KEY      Key für openai | anthropic | openrouter (erfordert --provider)
--ollama-host URL  OLLAMA_HOST setzen, z. B. http://10.120.1.50:11434

--update | --uninstall | --status | --debug | --non-interactive | --yes | --help
```

Umgebungsvariablen für `--non-interactive`: `CTID CPU RAM DISK SWAP UNPRIV BRIDGE STATIC_IP GATEWAY STORAGE CT_PASSWORD PORT VERSION PROVIDER API_KEY OLLAMA_HOST`.

## Bekannte Stolpersteine

- **Kein Login, aber schreibbar:** Das Dashboard kann lokale Daten lesen und Check-ins schreiben. Deshalb gilt: nur im LAN betreiben, niemals direkt ins Internet stellen. Für Fernzugriff Tailscale oder einen Reverse-Proxy mit Auth davor. Die API verlangt `Content-Type: application/json`; CSP erlaubt nur eigene Quellen.
- **Plain HTTP im LAN:** `http://<CT-IP>:8080` ist kein Secure Context. Manifest/Icons/Web-Clip funktionieren; Service Worker, Chrome-Installationsdialog und Offline-Neuladen brauchen HTTPS oder `localhost` (SSH-Tunnel). Im laufenden Tab werden Offline-Einträge auch über LAN-HTTP in der Browser-Outbox vorgemerkt und beim nächsten Online-Signal gesendet.
- **Build beim Install/Update:** Der Installer klont dieses Repo (GitHub) und führt `npm ci && npm run build` aus (GitHub + npm-Registry müssen im CT erreichbar sein; ca. 264 Pakete inkl. Lint-Werkzeuge für den Build, danach wird `node_modules` gelöscht). Bei transienten Netzwerkfehlern versucht der Installer `pip` und `npm ci` jeweils bis zu 3× mit Cache-Cleanup; die apt-Installation nutzt `--no-install-recommends`. Das gebaute Frontend läuft komplett offline, lädt keine externen Ressourcen und hat keine Tracker.
- **Port 18090 intern:** Das Upstream-Dashboard lauscht nur auf `127.0.0.1:18090`; dieser Port ist für `--port` gesperrt. Die Port-Erkennung liest Env → Dashboard-Unit → alte Web-Unit und ignoriert 18090.
- **Mobile-Patch (Fallback):** Zusätzlich wird die installierte Upstream-`web_dashboard.py` idempotent um CSS-Regeln ergänzt (`16 px`-Controls, `overflow-x: clip`); öffentlich läuft das responsive React-Dashboard.
- **Ausgerichtete Serien:** Das Upstream-Feld `per_metric` lässt Lücken weg; das Backend berechnet aus denselben lokalen Daten zusätzlich eine exakt an die Tage ausgerichtete Serie (`aligned`).
- **Speicher/Storage:** Auf dicht belegten Hosts greift die Thin-Pool-Reserve-Regel (25 %/min. 5 GB) – dann landet der CT auf `dir`/`lvm` oder der Installer bricht vor `pct create` ab.
- **Kein Scheduler-/Bot-Service standardmäßig:** `hermes-life-os-scheduler`, `-telegram`, `-api` usw. sind im venv verfügbar, werden aber nicht als systemd-Service eingerichtet.
- **Datenhygiene:** Das Löschen einer Gewohnheit entfernt die Gewohnheit; bereits protokollierte Abschlüsse im Memory-Journal bleiben (Upstream-Verhalten). Vor Updates/Experimenten Backup nutzen.

## Offline- und PWA-Verhalten

- **Manifest & Icons:** `/manifest.webmanifest` (`display: standalone`, Name, Theme-/Background-Color), Icons 192×192, 512×512, maskable 512×512 und `apple-touch-icon` 180×180 (aus einem 1024er-Master unter `dashboard/public/icons/`), Favicon SVG. Keine externen Fonts oder Requests.
- **Service Worker (`/sw.js`):** Wird nur im Produktions-Build und nur in Secure Contexts registriert. Precacht App-Shell, gebündelte Assets und Icons; navigiert offline auf die gecachte `index.html`; cached `/api/dashboard-data`, `/api/day`, `/api/recent` network-first für den letzten Stand. `/api/*`-POSTs werden nie gecacht; alte Cache-Versionen werden beim Aktivieren gelöscht. HTML, Manifest und `sw.js` werden mit `no-cache` ausgeliefert.
- **Outbox:** Ist der Server vorübergehend nicht erreichbar, legt das Dashboard Check-ins in `localStorage` (`hermes-outbox-v1`) ab, zeigt einen Offline-Banner mit Anzahl und sendet sie bei `online` automatisch nach (Toast + aktualisierte Werte). Ungültige Einträge werden verworfen und gemeldet statt endlos wiederholt.
- **Grenze:** Vollständiges Offline-Neuladen und „Zum Home-Bildschirm hinzufügen“ mit Service Worker funktionieren erst über HTTPS bzw. `localhost`; im LAN-HTTP-Modus bleibt das Dashboard online nutzbar und Offline-Vormerkung funktioniert im geöffneten Tab.

## Rechtliches

- **Lizenz:** Der Installer und das Dashboard stehen unter MIT (siehe [LICENSE](LICENSE)). Das Upstream-Paket `Lethe044/hermes-life-os` steht ebenfalls unter MIT; React, React DOM, Vite, ESLint und die Lint-Plugins sind MIT/ISC-lizenziert und werden als Build-Werkzeuge verwendet. Icons sind eigene Inline-SVG-Zeichnungen (kein Icon-Font, kein externes Set). Es werden keine fremden Marken oder Assets verwendet; der Name „Hermes Life OS“ beschreibt nur das installierte Upstream-Projekt.
- **Datenschutz:** Alle Einträge werden lokal im LXC unter `/var/lib/hermes-life-os/.hermes/life-os` als JSON gespeichert. Es gibt keine Telemetrie, keine Analytics, keine Tracker, keine externen Schriften/CDNs. Der Chat-Agent sendet nur dann Daten an einen LLM-Provider, wenn du selbst einen Provider/Key konfigurierst und den Chat nutzt. Screenshots und Demo-Daten in diesem Repository sind synthetisch.
- **Betrieb/Haftung:** Das Dashboard hat bewusst keine Authentifizierung und gehört nicht ins offene Internet. Für öffentlichen oder gewerblichen Betrieb sind Impressum, Datenschutzerklärung und ggf. AV-Verträge eigenverantwortlich zu prüfen; diese README ist keine Rechtsberatung. Nutzung auf eigene Verantwortung, Backups sind deine Aufgabe.
- **Drittkomponenten:** `hermes-life-os` (MIT, Lethe044), React (MIT, Meta), Vite (MIT, VoidZero/Evan You), ESLint (MIT) sowie die in `dashboard/package-lock.json` gepinnten Transitiven. Keine Copyleft-Abhängigkeiten im ausgelieferten Container.

## Aufbau & Erweiterung

```
HermesLifeOSProxmox/
├── install/hermes-life-os.sh            # Host-Installer = Ziel des One-Liners
├── dashboard/
│   ├── server.py                        # Flask: Static/PWA, API-Routen, Proxy
│   ├── lifeos_service.py                # Fachlogik: Lesen, Validierung, Schreiben, Löschen
│   ├── src/                             # React 18: App, QuickCheckin, RecentEntries, Habits, Charts …
│   ├── public/                          # manifest.webmanifest, sw.js, icons/, favicon.svg
│   ├── eslint.config.js, vite.config.js, package.json, package-lock.json
│   └── dist/ (Build-Artefakt, nicht eingecheckt)
├── deploy/hermes-life-os-web.service      # Referenz-Unit Upstream (intern, 127.0.0.1:18090)
├── deploy/hermes-life-os-dashboard.service # Referenz-Unit Modernes UI (Port 8080)
├── harness/
│   ├── run.sh                           # Mock-Harness (unshare-Mock-PVE, 355 Checks)
│   ├── backend_test.py                  # Flask/Service-Integrationstests
│   ├── ui_check.py                      # Playwright: Mobile, Desktop, PWA
│   └── ui_flow.py                       # Playwright: Check-in, Gewohnheit, Löschen, Offline/Outbox
├── docs/preview.png, docs/preview-mobile.png
├── README.md
└── LICENSE
```

**Datenfluss:** Browser → `server.py` (`/api/log`, `/api/delete`, `/api/day`, `/api/recent`) → `lifeos_service.py` validiert und ruft Upstream-Tools (`storage`, `tools`, `clock`) im selben venv auf. `/api/dashboard-data` reicht das interne Upstream-Dashboard durch und ergänzt `aligned` aus `storage` + `analytics`. Es gibt keine Datenbank; alles bleibt JSON unter `HOME=/var/lib/hermes-life-os`.

**Entwicklung:**

```bash
cd dashboard
npm ci --no-audit --no-fund
npm run lint        # ESLint (React/JSX, Hooks, ungenutzte Variablen)
npm run build       # Vite → dist/ inkl. PWA-Assets
npm run preview     # optional lokaler Vite-Preview (API-Proxy in vite.config.js anpassen)
```

Backend-Tests brauchen das Upstream-Paket in einer Python-Umgebung mit Flask:

```bash
python -m venv .venv && .venv/bin/pip install "hermes-life-os[web,encryption]"
HOME=/tmp/x .venv/bin/python harness/backend_test.py
```

**Erweiterungen:** Neue Check-in-Felder zuerst in `lifeos_service.py` (Validierung + Tool-Aufruf) und `/api/day` ergänzen, dann UI in `QuickCheckin.jsx`/`format.js`; neue API-Routen nur mit JSON-Pflicht und deutscher Fehlermeldung. Neue Seiten/Ansichten als Komponente unter `src/components/` einhängen, Design-Tokens in `src/styles.css` nutzen, Berührungsziele ≥ 40 px und Inputs ≥ 16 px beibehalten. Bei Änderungen an ausgelieferten Assets `CACHE_VERSION` in `public/sw.js` erhöhen. Upstream-Datenmodell (Memory-Typen, Tool-Namen) vor Anpassungen mit `hermes-life-os-tool show <tool>` prüfen.

## Tests / Verifikation

- `bash -n install/hermes-life-os.sh` ✔, `shellcheck -S warning` für Host- und Inner-Script ✔ (0 Warnungen)
- Frontend: `npm run lint` ✔ (0 Fehler/Warnungen), `npm ci && npm run build` ✔ (Vite 5.4.21, 44 Module, ~201 KB JS / 34,5 KB CSS, gzip 63/7,1 KB; PWA-Assets im `dist/`)
- Mock-Harness `bash harness/run.sh`: **355/355 bestanden** (u. a. reservierter Port 18090, ASCII-Beschreibung, beide Units, Backend-Kopie, PWA-Verifikation, Onboot-Check, Port-Erkennung ohne Env, Update/Re-Update, Fehlerketten, `--yes`)
- Backend-Integration `harness/backend_test.py`: **48/48 bestanden** (Check-ins, Backdating, Validierung, CSRF-Schutz, Löschen inkl. Hydration-Verknüpfung, Gewohnheiten, PWA-/Static-Auslieferung, CSP)
- UI `harness/ui_check.py`: Mobile 320/360/375/390/414/430 px, Desktop 768/1024/1280/1440/1920 px, PWA-Check (Manifest, Icons, SW, keine externen Requests) → `MOBILE_ALL_OK=true`, `DESKTOP_ALL_OK=true`, `PWA_ALL_OK=true` (Datenansicht, Empty State; zusätzlich live auf CT 109 vor und nach dem Reboot)
- UI-Flows `harness/ui_flow.py` (390×844, Touch): Energie/Stimmung/Schlaf/Wasser eintragen, Gewohnheit anlegen/abhaken/entfernen, Gestern/Heute, Eintrag löschen mit Bestätigung, Theme, Service Worker + Offline-Banner + Outbox + automatisches Nachsenden → `FLOW_ALL_OK=true` (Datenansicht, frischer Empty State und live auf CT 109; Testdaten werden aufgeräumt)

**Live-Test-Nachweis v1.2.0 (2027-01-01, ProxSmartHome 10.120.1.11, finaler Commit `d3a79c1`, Upstream 1.64.0):** Frisch-Install über den veröffentlichten One-Liner `--id 109 --non-interactive` (Storage automatisch `local`, 4 GB Disk; Installer-Exit 0) → CT 109 `hermes-life-os` @ **http://10.120.1.63:8080** (1 vCPU, 1024 MB RAM, DHCP, `onboot=1`). Verifikation grün: beide systemd-Services `active`, Ports `127.0.0.1:18090` und `0.0.0.0:8080`, `/api/healthz` (`writes:true, aligned:true`), `/api/day`, `/api/recent`, `/api/dashboard-data`, Manifest/`sw.js`/Icons mit Cache-/Security-Headern (CSP `default-src 'self'`), PWA-Checks und `onboot=1`. Live-UI-Check (320–430 px mobil, 768–1920 px Desktop, PWA): `MOBILE_ALL_OK=true`, `DESKTOP_ALL_OK=true`, `PWA_ALL_OK=true` (Service Worker im LAN-HTTP erwartungsgemäß `skipped-insecure-context`). Live-Kernablauf `harness/ui_flow.py`: `FLOW_ALL_OK=true` (17 Prüfungen OK, Offline-Schritt im LAN-HTTP erwartungsgemäß `SKIP`, 3 Testeinträge aufgeräumt, Datenstand danach wieder 0 Einträge). **Update** per veröffentlichtem One-Liner `--update --id 109 --non-interactive`: Exit 0 (Rebuild 264 npm-Pakete in 18 s, Vite-Build 5,4 s, beide Services aktiv, Env-Hash `d8f2a5ad…` unverändert, IP/Port unverändert, Datenstand 0). **Status** per `--status --id 109`: Exit 0 (Installer v1.2.0, `active (web + dashboard)`, Version 1.64.0). **Reboot** per `pct reboot 109`: Exit 0, IP 10.120.1.63 unverändert, beide Services `active`, 0 failed Units, Env-Hash unverändert, `/api/healthz` + `/api/day` 200, Post-Reboot-UI-Check erneut `MOBILE_ALL_OK=true`, `DESKTOP_ALL_OK=true`, `PWA_ALL_OK=true`. CT 109 läuft mit leerem Datenstand weiter; das Root-Passwort wurde nur bei der Installation einmal ausgegeben. Hinweis: Auf dem stark belasteten Host kam es beim ersten `npm ci` zu transienten Socket-Timeouts; dafür sind die Retries in `pip`/`npm ci` sowie `--no-install-recommends` in `d6153b1`/`d3a79c1` eingeflossen, mit denen Frisch-Install, Update und Reboot oben komplett grün liefen.

**Live-Test-Nachweis v1.1.0 (2026-12-22, ProxSmartHome 10.120.1.11, Commit `4c2c5a6`):** CT 121 `hermes-life-os` @ 10.120.1.163:8080; Frisch-Install, Update, Reboot und Mobile-Check (320–430 px) grün (damals noch ohne direkten Check-in).

## Lizenz

MIT – siehe [LICENSE](LICENSE). Upstream Hermes Life OS: `Lethe044/hermes-life-os`, ebenfalls MIT.
