# 🧠 HermesLifeOSProxmox

One-Click-Installer für [Hermes Life OS](https://github.com/Lethe044/hermes-life-os) (`Lethe044/hermes-life-os`, MIT): ein local-first Self-Tracking- und Lebensorganisations-System (Stimmung, Schlaf, Essen, Gewohnheiten, Aufgaben, Finanzen, Projekte …) mit 456 Tools, Chat-Agent und optionalem read-only Web-Dashboard – als unprivilegierter LXC-Container auf Proxmox VE.

Upstream-Paket: [`hermes-life-os` auf PyPI](https://pypi.org/project/hermes-life-os/) (Python ≥ 3.10) · Installer **v1.1.0** mit modernem React-Dashboard

Kein Docker, kein Cloud-Konto: Der Installer legt einen Debian-Container an, installiert das PyPI-Paket `hermes-life-os[web,encryption]` in ein venv, baut aus diesem Repo ein **modernes React/Vite-Dashboard** (ohne CDN, ohne externe Fonts) und richtet den Systemuser `hermes-life-os` sowie zwei systemd-Services ein: das öffentliche Dashboard `hermes-life-os-dashboard` auf Port 8080 und das interne Upstream-Dashboard `hermes-life-os-web` nur auf `127.0.0.1:18090`. Daten liegen ausschließlich im Container unter `/var/lib/hermes-life-os/.hermes/life-os` (JSON).

> **Nicht zu verwechseln mit [Hermes Agent](https://hermesagent.com)** (NousResearch). Hermes Life OS entstand für dessen Hackathon, ist aber eine eigenständige Python-App – kein Plugin und keine Erweiterung für den Hermes-Agent-Container.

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

Der Installer fragt interaktiv nach Container-ID, CPU, RAM, Disk, Unprivileged, optionaler statischer IP und Root-Passwort (Defaults in eckigen Klammern). LLM-Provider/API-Key sind optional und können auch später in der Env-Datei gesetzt werden.

## Was das Script tut

1. Prüft Templates (`pveam update`/`available`/`download`) und lädt **Debian 12** (Python 3.11; Fallback Debian 13), passend zur Host-Architektur (`amd64`/`arm64`).
2. Wählt den Storage automatisch: Thin-Pools (`lvmthin`/`zfs`/`btrfs`) nur, wenn nach der Disk **mindestens 25 % (min. 5 GB) Reserve** frei bleiben; sonst `dir`/`lvm` mit genug Platz. Reicht nirgends genug, bricht es **vor** `pct create` ab. (Auf ProxSmartHome 2026-12-21 griff die Reserve-Regel → `local`.)
3. Ermittelt die aktuelle Version von PyPI (`pypi.org/pypi/hermes-life-os/json`, Fallback `1.64.0`) – oder nutzt `--version`.
4. Erstellt unprivilegierten LXC (`--unprivileged 1`, `nesting=1,keyctl=1`, `onboot=1`, `start=1`, Hostname `hermes-life-os`).
5. Installiert im CT `ca-certificates curl git nodejs npm python3 python3-venv`, legt Systemuser `hermes-life-os` mit Gruppe und `/var/lib/hermes-life-os` (0700) an.
6. Erstellt `/opt/hermes-life-os/.venv` und installiert `hermes-life-os[web,encryption]` (optional gepinnt via `==X.Y.Z`), `pip --upgrade`.
7. Wendet einen **idempotenten Mobile-CSS-Patch** auf das interne Upstream-Dashboard an (Fallback; der öffentliche Port wird vom modernen Dashboard bedient).
8. Klont dieses Installer-Repo nach `/opt/hermes-life-os/ui-src` (bei Update: `git fetch` + `reset --hard`), baut das React/Vite-Frontend mit `npm ci --no-audit --no-fund && npm run build` und kopiert `dashboard/server.py` + `dashboard/dist` nach `/opt/hermes-life-os/dashboard`. Kein CDN, keine Webfonts, keine externen Requests.
9. Schreibt `/etc/hermes-life-os/hermes-life-os.env` (0600, `hermes-life-os:hermes-life-os`) mit `HOME=/var/lib/hermes-life-os`, `HERMES_LIFE_OS_PORT` und optional `LIFE_OS_PROVIDER` / `OPENROUTER_API_KEY` / `OPENAI_API_KEY` / `ANTHROPIC_API_KEY` / `OLLAMA_HOST`.
10. Schreibt zwei gehärtete systemd-Units (`ProtectSystem=strict`, `ProtectHome=true`, `NoNewPrivileges`, `PrivateTmp`, `ReadWritePaths=/var/lib/hermes-life-os`, `Restart=always`):
    - `hermes-life-os-web.service` (Upstream-Flask-Dashboard, nur `127.0.0.1:18090`)
    - `hermes-life-os-dashboard.service` (modernes React-UI + API-Proxy, öffentlich `0.0.0.0:8080`)
11. Verlinkt alle `hermes-life-os*`-CLIs nach `/usr/local/bin` und legt den Env-Wrapper `/usr/local/bin/hermes-life-os-shell` an.
12. Verifiziert: beide Services `active`, `GET /` = 200, `GET /api/dashboard-data` liefert JSON (`entry_count`) und `GET /api/healthz` meldet `status: ok`; bei Fehlern gibt es die volle Fehlerkette inkl. `systemctl status` + `journalctl` beider Dienste und einen klaren Exit-Code.

## Ressourcen

| Lastprofil | vCPU | RAM | Disk |
|---|---|---|---|
| Standard (empfohlen, Dashboard + CLI) | 1 | 1024 MB | 4 GB |
| Viele Profile / große Datenmengen | 1–2 | 1024–2048 MB | 8 GB |
| Zusätzlich lokales Ollama im selben CT | 2–4 | 4096 MB+ | 16 GB+ (Modell ~5 GB) |

Defaults des Installers: **1 vCPU, 1024 MB RAM, 512 MB Swap, 4 GB Disk, DHCP (`vmbr0`)**. Das LLM läuft standardmäßig extern (API) oder auf einem anderen Host (Ollama); das Dashboard/Flask selbst braucht nur wenige MB RAM.

## Nach der Installation

Die Summary am Ende zeigt URL, CTID, IP, Version, Provider-Status, Root-Passwort (einmalig) und alle Befehle.

- **Web-Dashboard:** `http://<CT-IP>:8080` – das moderne React-Dashboard (read-only): Kennzahlen-Karten für Stimmung, Energie, Stress, Schlaf, Hydration mit Sparklines und Wochenvergleich, interaktives SVG-Liniendiagramm mit Hover-Tooltip (ohne Chart.js/CDN), Zeitraum-Filter 7/14/30/60/90 Tage, Gewohnheiten mit Streak/Fortschritt, Muster-Trends und Korrelationen (inkl. verzögerter Zusammenhänge) in klaren Karten, Dark/Light-Umschalter, Empty State mit kopierbaren Befehlen zum Befüllen. Voll responsive (320–430 px geprüft), Tastatur-/Aria-freundlich, CSP ohne externe Quellen. **Kein Login!** Nur im LAN betreiben (ggf. PVE-Firewall oder Tailscale davor). Das alte Upstream-Dashboard läuft weiterhin intern auf `127.0.0.1:18090` als Datenquelle.
- **Chat / Agent (CLI):** braucht ein LLM-Backend (Ollama, OpenAI, Anthropic oder OpenRouter). Im Container:
  ```bash
  pct exec <CTID> -- /usr/local/bin/hermes-life-os-shell -c 'hermes-life-os --mode chat'
  pct exec <CTID> -- /usr/local/bin/hermes-life-os-shell -c 'hermes-life-os --mode onboard'
  pct exec <CTID> -- /usr/local/bin/hermes-life-os-shell -c 'hermes-life-os --mode morning'
  ```
  `hermes-life-os-shell` lädt zuvor `/etc/hermes-life-os/hermes-life-os.env` (inkl. `HOME` und Provider-Keys). Alternativ interaktiv: `pct enter <CTID>`, dann `/usr/local/bin/hermes-life-os-shell` und darin `hermes-life-os --mode chat`.
- **Ohne LLM nutzbar:** Tool-CLI und Dashboard funktionieren sofort:
  ```bash
  pct exec <CTID> -- /usr/local/bin/hermes-life-os-shell -c 'hermes-life-os-tool list'
  pct exec <CTID> -- /usr/local/bin/hermes-life-os-shell -c 'hermes-life-os-tool run add_task text="Test" due=friday priority=high'
  pct exec <CTID> -- /usr/local/bin/hermes-life-os-shell -c 'hermes-life-os-tool run plan_my_day'
  ```
- **Provider/Key setzen** (jederzeit, auch nachträglich):
  ```bash
  pct exec <CTID> -- nano /etc/hermes-life-os/hermes-life-os.env
  # LIFE_OS_PROVIDER=openrouter
  # OPENROUTER_API_KEY=sk-or-...
  pct exec <CTID> -- systemctl restart hermes-life-os-web hermes-life-os-dashboard
  ```
  Oder direkt bei Installation/Update per `--provider openai --api-key …` (der Key wird nie ausgegeben/geloggt). `--provider ollama --ollama-host http://<host>:11434` nutzt ein bestehendes Ollama; `LIFE_OS_ENCRYPTION_KEY=...` in der Env-Datei aktiviert optionale Verschlüsselung (vorher Backup!).
- **Daten:** `/var/lib/hermes-life-os/.hermes/life-os/` (JSON-Dateien, Profile unter `profiles/<name>/`), Backups über `hermes-life-os-backup`, Export über `hermes-life-os-export`.
- **Logs:** `pct exec <CTID> -- journalctl -u hermes-life-os-dashboard -f` (modernes UI) bzw. `-u hermes-life-os-web` (Upstream-API)

> **Hinweis zu LLM-Kosten/Modellen:** Der Chat-Agent sendet bei jeder Anfrage alle 456 Tool-Schemata mit (~199 KB JSON ≈ 50 000 Tokens). Kleine lokale Modelle (z. B. `llama3.2:3b`) sind damit überfordert; Cloud-Provider mit großem Kontext sind schneller/zuverlässiger, aber pro Request nicht billig. Dashboard und `hermes-life-os-tool` brauchen kein LLM.

## Verwaltung

```bash
# Status (Container, Service, Version, Provider, URL)
bash -c "$(wget -qLO - https://raw.githubusercontent.com/HatchetMan111/HermesLifeOSProxmox/main/install/hermes-life-os.sh)" --status

# Update (PyPI-Paket + Service; Env/Keys/Port/Daten bleiben erhalten)
bash -c "$(wget -qLO - https://raw.githubusercontent.com/HatchetMan111/HermesLifeOSProxmox/main/install/hermes-life-os.sh)" --update

# Update mit neuem Provider/Key oder gepinnter Version
bash -c "$(wget -qLO - https://raw.githubusercontent.com/HatchetMan111/HermesLifeOSProxmox/main/install/hermes-life-os.sh)" --update --provider openai --api-key sk-...
bash -c "$(wget -qLO - https://raw.githubusercontent.com/HatchetMan111/HermesLifeOSProxmox/main/install/hermes-life-os.sh)" --update --version 1.64.0

# Deinstallation (löscht den Container inkl. aller Hermes-Life-OS-Daten!)
bash -c "$(wget -qLO - https://raw.githubusercontent.com/HatchetMan111/HermesLifeOSProxmox/main/install/hermes-life-os.sh)" --uninstall --id 215

# Debug (bash -x)
bash -c "$(wget -qLO - https://raw.githubusercontent.com/HatchetMan111/HermesLifeOSProxmox/main/install/hermes-life-os.sh)" --debug --status
```

`--status`/`--update`/`--uninstall` finden den Container über den Hostnamen `hermes-life-os`; bei abweichender ID `--id <CTID>` angeben. Ein Port-Wechsel per `--update --port` wird bewusst abgelehnt (vorhandenen Port aus der Env-Datei).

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

--port PORT        Port des öffentlichen Dashboards (Default: 8080; 18090 ist intern reserviert)
--version X.Y.Z    PyPI-Version pinnen (Default: aktuelle Version von PyPI)
--provider NAME    ollama | openai | anthropic | openrouter
--api-key KEY      Key für openai | anthropic | openrouter (erfordert --provider)
--ollama-host URL  OLLAMA_HOST setzen, z. B. http://10.120.1.50:11434

--update | --uninstall | --status | --debug | --non-interactive | --help
```

Umgebungsvariablen für `--non-interactive`: `CTID CPU RAM DISK SWAP UNPRIV BRIDGE STATIC_IP GATEWAY STORAGE CT_PASSWORD PORT VERSION PROVIDER API_KEY OLLAMA_HOST`.

## Bekannte Stolpersteine

- **Dashboard ohne Login:** Das Dashboard ist read-only, hat aber keine Authentifizierung. LXC nur im LAN erreichbar lassen; für Zugriff von außen Tailscale/Reverse-Proxy mit Auth davor.
- **Plain HTTP:** Der Dienst spricht HTTP auf Port 8080. Keine Secrets über ungesicherte Netze; Admin-Zugriff läuft ohnehin über SSH/PVE.
- **Build beim Install/Update:** Der Installer klont dieses Repo (GitHub) und führt `npm ci && npm run build` aus (npm-Registry, ca. 63 Pakete, ~40 MB `node_modules`, danach entfernt). Der CT braucht dafür Internet; das gebaute Frontend selbst läuft komplett offline und lädt keine externen Ressourcen. Der 18090 ist intern für das Upstream-Dashboard reserviert und kann nicht als `--port` gewählt werden.
- **Mobile-Patch (Fallback):** Der Installer modifiziert zusätzlich idempotent die installierte Upstream-`web_dashboard.py` (`16 px`-Controls, `overflow-x: clip`), obwohl öffentlich das responsive React-Dashboard läuft. Nach `pip`-Updates wird der Patch automatisch neu gesetzt.
- **Korrekt ausgerichtete Metrik-Serien:** Das Upstream-Feld `per_metric` lässt Lücken weg; das Dashboard-Backend berechnet aus denselben lokalen Daten zusätzlich eine exakt an die Tage ausgerichtete Serie (`aligned`).
- **Speicher/Storage:** Auf dicht belegten Hosts greift die Thin-Pool-Reserve-Regel (25 %/min. 5 GB) – dann landet der CT auf `dir`/`lvm` oder der Installer bricht vor `pct create` ab. Kein `local-lvm`-Zwang.
- **Kein Scheduler-/Bot-Service by default:** `hermes-life-os-scheduler`, `-telegram`, `-api` usw. sind im venv verfügbar, werden aber nicht als systemd-Service eingerichtet (brauchen LLM-Konfiguration bzw. Tokens). Bei Bedarf im Container nachziehen.
- **Daten-Backup:** Vor Updates/Experimenten `hermes-life-os-backup` bzw. `pct snapshot`/PVE-Backup nutzen. Verschlüsselung (`LIFE_OS_ENCRYPTION_KEY`) hat keinen Passwort-Recovery.
- **Upstream-Name:** Hermes Life OS ≠ Hermes Agent (NousResearch). Siehe Einleitung.

## Repo-Layout

```
HermesLifeOSProxmox/
├── install/hermes-life-os.sh            # Host-Installer = Ziel des One-Liners
├── dashboard/                           # Modernes Dashboard (React 18 + Vite 5)
│   ├── server.py                        # Flask: dist/ + API-Proxy + aligned-Serien + /api/healthz
│   ├── src/                             # App, LineChart, StatCards, Habits, Correlations, EmptyState …
│   ├── package.json / package-lock.json
│   └── dist/ (Build-Artefakt, nicht eingecheckt)
├── deploy/hermes-life-os-web.service      # Referenz-Unit Upstream (intern, 127.0.0.1:18090)
├── deploy/hermes-life-os-dashboard.service # Referenz-Unit Modernes UI (Port 8080)
├── harness/run.sh                       # Mock-Harness (unshare-Mock-PVE, 341 Checks)
├── harness/ui_check.py                  # Playwright-Mobile-Check (320–430 px)
├── README.md
└── LICENSE
```

## Tests / Verifikation

- `bash -n install/hermes-life-os.sh` ✔
- `shellcheck -S warning install/hermes-life-os.sh` ✔ (0 Warnungen)
- Mock-Harness `bash harness/run.sh`: **341/341 bestanden** (Argument-/Wert-Validierung inkl. reserviertem Port 18090, Install happy path mit zwei Services/Env/beiden Units/React-Build/Symlinks, Storage-Reserve-Regeln, Template/Arch, PyPI-Version/Fallback/Pin, Provider/Key ohne Key-Leak, Interaktion, Status inkl. Teilausfall, Update inkl. Port-Erhalt/Env-Erhalt/Re-Build, Uninstall, Fehlerketten/Diagnose für Web- und Dashboard-Service, Health-Endpunkt, `--debug`).
- Frontend-Build lokal: `npm ci && npm run build` ✔ (Vite 5.4.21, 41 Module, ~177 KB JS / 23 KB CSS, gzip 57/5 KB; keine externen Assets).
- Mobile-Check `python3 harness/ui_check.py <URL>` (Playwright/Chromium, 320/360/375/390/414/430 px, `is_mobile`, `has_touch`, DPR 3) gegen Datenansicht und Empty State: **0 Probleme** (`MOBILE_ALL_OK=true`).

**Real auf Proxmox VE 9.1.1 getestet (2026-12-22, ProxSmartHome 10.120.1.11, Installer-Commit `4c2c5a6`):**
- Frischer Install über den veröffentlichten One-Liner (`https://raw.githubusercontent.com/HatchetMan111/HermesLifeOSProxmox/main/install/hermes-life-os.sh`, Raw HTTP 200; SHA256 von Installer, `dashboard/server.py` und `package-lock.json` identisch mit dem Commit) mit `--id 121 --non-interactive` → **Exit 0**; Debian-12-Template, Storage-Auto `local` (Thin-Pool `local-lvm` mit 77,4 % Belegung → 25 %-Reserve-Regel), PyPI-Version `1.64.0`. Im CT wurden `git`, `nodejs`/`npm` (Debian 12) installiert, `npm ci` zog 63 Pakete, Vite 5.4.21 baute 41 Module offline (JS 176,7 KB / CSS 22,7 KB, gzip 57/5 KB); danach `node_modules` entfernt.
- CT **121** `hermes-life-os` @ **10.120.1.163:8080**, `unprivileged: 1`, `onboot: 1`, `features: nesting=1,keyctl=1`, `rootfs: local:121/vm-121-disk-0.raw,size=4G`, 1 vCPU / 1024 MB RAM / 512 MB Swap.
- Beide Services `active` **und** `enabled`: `hermes-life-os-web` lauscht nur auf `127.0.0.1:18090`, `hermes-life-os-dashboard` auf `0.0.0.0:8080` (`ss -tlnp` geprüft); `systemctl --failed` = 0.
- HTTP: `GET /` = **200** (767-Byte-React-Shell, `/assets/index-*.js` 176 814 B und `index-*.css` 22 672 B je **200**, Assets `immutable`), `GET /api/healthz` = **200** mit `{"status":"ok","aligned":true,...}`, `Cache-Control: no-store` für `/api/*`, CSP `default-src 'self'` gesetzt; keine externen URLs im HTML.
- CLI/Daten-Kopplung: `hermes-life-os-tool list` = **456 Tools** (457 Zeilen inkl. Kopf), `hermes-life-os --version` = `1.64.0`. 23 Testeinträge über 2026-12-16…22 (Hydration, Schlaf, Stress, Mood, Energie) → API `entry_count` 0 → **23**, `aligned.dates` = 7 Tage, alle 5 Serien längenkonform; danach Backup zurückgespielt (`entry_count` wieder **0**).
- UI-Mobile-Check live `python3 harness/ui_check.py http://10.120.1.163:8080/` (Playwright/Chromium, `is_mobile`, `has_touch`, DPR 3) gegen **Empty State** und **Datenansicht**: **0 Probleme** bei 320/360/375/390/414/430 px (`MOBILE_ALL_OK=true`; `scrollWidth == innerWidth`, `scrollX == 0`, 0 Überläufer, keine Konsolenfehler); Screenshots 320/390 px gesichtet.
- Status-Test (`--status` über denselben One-Liner): **Exit 0**, `Installer v1.1.0`, `Service : active (web + dashboard)`.
- Update-Test (derselbe veröffentlichte One-Liner mit `--update --non-interactive`): **Exit 0**, `mobile patch already present`, erneuter `npm ci` + Vite-Build, beide Units neu geschrieben (Upstream intern 18090, Dashboard 8080), beide Services `active`; Env-Datei-SHA256 vorher/nachher identisch (`d8f2a5ad…`).
- Reboot-Test (`pct reboot 121`): CT wieder `running`, IP unverändert `10.120.1.163`, beide Services `active`/`enabled`, 0 failed Units, `onboot: 1`, `GET /` und `/api/healthz` **200**, API `entry_count` 0 / `aligned` 0; anschließender Mobile-Check `MOBILE_ALL_OK=true`.
- Hinweis: Der vorherige CT 121 war zum Testbeginn nicht mehr vorhanden (Update-Lauf meldete „Kein Container mit Hostname hermes-life-os gefunden“) → Frisch-Install mit `--id 121` und danach Update- und Reboot-Test. CT 121 läuft mit dem modernen Dashboard auf `http://10.120.1.163:8080` weiter.

## Lizenz

MIT – siehe [LICENSE](LICENSE). Upstream Hermes Life OS: `Lethe044/hermes-life-os`, ebenfalls MIT.
