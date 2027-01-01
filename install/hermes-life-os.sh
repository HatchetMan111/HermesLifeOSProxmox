#!/usr/bin/env bash
# =============================================================================
#  Hermes Life OS – One-Click-Installer (Proxmox VE)
#  https://github.com/HatchetMan111/HermesLifeOSProxmox
#
#  Erstellt einen unprivilegierten LXC-Container (Debian 12, Fallback 13) und
#  installiert darin Hermes Life OS (https://github.com/Lethe044/hermes-life-os,
#  MIT): ein local-first Self-Tracking-/Life-OS mit 456 Tools, Chat-Agent und
#  modernem Web-Dashboard mit direktem Check-in. Daten liegen ausschließlich im Container unter
#  /var/lib/hermes-life-os/.hermes/life-os (JSON).
#
#  Architektur im Container: Python-venv unter /opt/hermes-life-os/.venv mit
#  dem PyPI-Paket hermes-life-os[web,encryption], Systemuser hermes-life-os,
#  modernes React/Vite-Dashboard (eigenes Frontend + Flask-Proxy) als
#  systemd-Service hermes-life-os-dashboard auf 0.0.0.0:8080 (kein Login);
#  das Upstream-Dashboard hermes-life-os-web lauscht nur intern auf
#  127.0.0.1:18090. CLI-Symlinks + Env-Wrapper hermes-life-os-shell in
#  /usr/local/bin.
#  LLM-Provider (optional): Ollama / OpenAI / Anthropic / OpenRouter über
#  /etc/hermes-life-os/hermes-life-os.env (0600) oder --provider/--api-key.
#  Ohne LLM funktionieren Tool-CLI und Dashboard vollständig.
#
#  Installation (auf dem Proxmox-Host als root):
#    bash -c "$(wget -qLO - https://raw.githubusercontent.com/HatchetMan111/HermesLifeOSProxmox/main/install/hermes-life-os.sh)"
#
#  Mit Optionen (direkt hinter dem schließenden Anführungszeichen):
#    ... " --id 215 --provider openrouter --api-key sk-or-...
#
#  Update / Deinstall / Status / Debug:
#    ... " --update        |  ... " --uninstall  |  ... " --status  |  ... " --debug
# =============================================================================

# shellcheck disable=SC1111  # deutsche Anführungszeichen („…“) sind Absicht
set -Eeuo pipefail

# ── Defaults ────────────────────────────────────────────────────────────────
INSTALLER_VERSION="1.2.0"   # wird in --status/-Logs ausgegeben – hilft bei Fehlersuche
APP_NAME="Hermes Life OS"
APP_SLUG="hermes-life-os"
APP_PORT="${PORT:-8080}"
PORT_SET=false
[[ -n "${PORT:-}" ]] && PORT_SET=true
HEALTH_PATH="/"

UPSTREAM_OWNER="Lethe044"
UPSTREAM_REPO="hermes-life-os"
UPSTREAM_URL="https://github.com/${UPSTREAM_OWNER}/${UPSTREAM_REPO}"
PYPI_PACKAGE="hermes-life-os"
VERSION_FALLBACK="1.64.0"    # Fallback, wenn die PyPI-Abfrage scheitert
APP_VERSION="${VERSION:-}"   # optionaler Pin, z. B. 1.64.0

ONE_LINER='bash -c "$(wget -qLO - https://raw.githubusercontent.com/HatchetMan111/HermesLifeOSProxmox/main/install/hermes-life-os.sh)"'
REPO_URL="https://github.com/HatchetMan111/HermesLifeOSProxmox"
REPO_BRANCH="main"
UPSTREAM_PORT="18090"   # reserviert für das interne Upstream-Dashboard (nur 127.0.0.1)

# Container
CT_ID="${CTID:-}"             # leer = automatisch (nächste freie ID)
CT_HOSTNAME="${APP_SLUG}"
CT_STORAGE="${STORAGE:-}"     # leer = automatisch (Thin-Pool bevorzugt, mit Reserve)
CT_ROOTFS="${DISK:-4}"        # GB – Debian-Basis + venv + Paket + JSON-Daten
CT_CORES="${CPU:-1}"          # vCPU – Flask-Dashboard + CLI, LLM läuft extern
CT_MEMORY="${RAM:-1024}"      # MB  – Python/Flask braucht wenig RAM
CT_SWAP="${SWAP:-512}"        # MB
CT_BRIDGE="${BRIDGE:-vmbr0}"
CT_IP="${STATIC_IP:-}"        # z. B. 192.168.1.50/24, leer = DHCP
CT_GATEWAY="${GATEWAY:-}"     # z. B. 192.168.1.1 (nur bei statischer IP)
CT_PASSWORD="${CT_PASSWORD:-}" # leer = automatisch generieren
UNPRIV="${UNPRIV:-1}"         # 1 = unprivileged (empfohlen)
UNPRIV_SET=false
CORES_SET=false
MEMORY_SET=false
DISK_SET=false
IP_SET=false
PASSWORD_SET=false

# App / LLM-Provider
PROVIDER="${PROVIDER:-}"          # ollama|openai|anthropic|openrouter (optional)
API_KEY="${API_KEY:-}"            # Key zum Provider (optional)
OLLAMA_HOST_OPT="${OLLAMA_HOST:-}" # z. B. http://10.120.1.50:11434 (optional)
PROVIDER_SET=false
API_KEY_SET=false
OLLAMA_HOST_SET=false
[[ -n "${PROVIDER:-}" ]] && PROVIDER_SET=true
[[ -n "${API_KEY:-}" ]] && API_KEY_SET=true
[[ -n "${OLLAMA_HOST:-}" ]] && OLLAMA_HOST_SET=true

# Aktionen
UPDATE=false
UNINSTALL=false
STATUS_CHECK=false
NON_INTERACTIVE=0

# Laufzeit-Zustand
TMP_DIR=""
CT_IP_ADDR=""
TEMPLATE_VOLID=""
RESOLVED_VERSION=""
EFFECTIVE_PORT=""
EFFECTIVE_PROVIDER_NOTE=""
SUMMARY_MODE=""
ERROR_REPORTED=0
CURRENT_STAGE="Initialisierung"

# ── Farben & Logging ────────────────────────────────────────────────────────
if [[ -t 1 ]]; then
  GN=$'\033[1;32m'; YW=$'\033[1;33m'; RD=$'\033[1;31m'
  BL=$'\033[1;34m'; CY=$'\033[1;36m'; CL=$'\033[0m'
else
  GN=""; YW=""; RD=""; BL=""; CY=""; CL=""
fi
info()  { printf '%s[INFO]%s %s\n' "$BL" "$CL" "$*"; }
ok()    { printf '%s[ OK ]%s %s\n' "$GN" "$CL" "$*"; }
warn()  { printf '%s[WARN]%s %s\n' "$YW" "$CL" "$*" >&2; }
err()   { printf '%s[FAIL]%s %s\n' "$RD" "$CL" "$*" >&2; }
die() {
  local line="${BASH_LINENO[0]:-$LINENO}"
  err "$*"
  if [[ "${ERROR_REPORTED:-0}" != "1" ]]; then
    on_error 1 "$line" "die: $*"
  fi
  exit 1
}
header(){ printf '\n%s━━━ %s ━━━%s\n' "$CY" "$*" "$CL"; }

# ── Aufräumen & vollständige Fehlerkette ────────────────────────────────────
cleanup() {
  if [[ -n "${TMP_DIR:-}" && -d "${TMP_DIR:-}" ]]; then
    rm -rf "$TMP_DIR"
  fi
}

on_exit() {
  local ec=$?
  if ((ec != 0)) && [[ "${ERROR_REPORTED:-0}" != "1" ]]; then
    on_error "$ec" "${BASH_LINENO[0]:-$LINENO}" "(Exit ohne ERR-Trap)"
  fi
  cleanup
}
trap on_exit EXIT

on_error() {
  local exit_code=$1 line=$2 cmd=$3
  ERROR_REPORTED=1
  trap - ERR
  {
    printf '\n==================== FEHLER ====================\n'
    printf 'Exit-Code : %s\n' "$exit_code"
    printf 'Zeile     : %s\n' "$line"
    printf 'Befehl    : %s\n' "$cmd"
    printf 'Phase     : %s\n' "$CURRENT_STAGE"
    printf 'CTID      : %s\n' "${CT_ID:-<noch nicht gesetzt>}"
    printf '================================================\n'
    if [[ -n "${CT_ID:-}" ]] && command -v pct >/dev/null 2>&1; then
      if pct status "$CT_ID" &>/dev/null; then
        printf '\n--- Container-Diagnose (%s) ---\n' "$CT_ID"
        pct status "$CT_ID" 2>&1 || true
        if pct status "$CT_ID" 2>/dev/null | grep -q running; then
          pct exec "$CT_ID" -- systemctl status hermes-life-os-web.service --no-pager -l 2>&1 || true
          pct exec "$CT_ID" -- journalctl -u hermes-life-os-web.service -n 30 --no-pager 2>&1 || true
          pct exec "$CT_ID" -- systemctl status hermes-life-os-dashboard.service --no-pager -l 2>&1 || true
          pct exec "$CT_ID" -- journalctl -u hermes-life-os-dashboard.service -n 30 --no-pager 2>&1 || true
        fi
      fi
    fi
    printf 'Komplette Ausgabe steht oben. Für den vollen Trace erneut mit --debug starten.\n'
  } >&2
}
trap 'on_error "$?" "$LINENO" "$BASH_COMMAND"' ERR

usage() {
  cat <<EOF
${APP_NAME}-Installer für Proxmox VE (Installer v${INSTALLER_VERSION})

  bash hermes-life-os.sh [Optionen]

Aktion (ohne Angabe = Installation):
  --update           Vorhandene Installation aktualisieren (PyPI-Paket, Dashboard-Build + Dienste)
  --uninstall        Container samt Hermes-Life-OS-Daten löschen (pct destroy --purge)
  --status           Status der Installation anzeigen
  --debug            Bash-Trace (set -x) für vollständige Fehlersuche
  --non-interactive  Keine Rückfragen, Defaults + Umgebungsvariablen verwenden
  --yes, -y          Alias für --non-interactive (z. B. bei --uninstall)
  -h, --help         Diese Hilfe

Container:
  --id ID            Container-ID (Default: pvesh nextid / nächste freie)
  --storage NAME     Storage fürs rootfs (Default: automatisch, Thin-Pool bevorzugt)
  --rootfs GB        Disk-Größe in GB (Default: ${CT_ROOTFS})
  --cores N          vCPUs (Default: ${CT_CORES})
  --memory MB        RAM in MB (Default: ${CT_MEMORY})
  --swap MB          Swap in MB (Default: ${CT_SWAP})
  --bridge BR        Netzwerk-Bridge (Default: ${CT_BRIDGE})
  --ip CIDR          Statt DHCP, z. B. 192.168.1.50/24 (+ --gateway 192.168.1.1)
  --gateway GW       Gateway für statische IP
  --password PW      Root-Passwort des CTs (Default: automatisch generiert)
  --privileged       Privileged Container (nicht empfohlen)

Hermes Life OS:
  --port PORT        Port des öffentlichen Dashboards (Default: ${APP_PORT}; 18090 intern reserviert)
  --version X.Y.Z    PyPI-Version pinnen (Default: aktuelle Version von PyPI)
  --provider NAME    LLM-Provider: ollama | openai | anthropic | openrouter
  --api-key KEY      API-Key für openai | anthropic | openrouter (mit --provider)
  --ollama-host URL  OLLAMA_HOST setzen, z. B. http://10.120.1.50:11434

Umgebungsvariablen: CTID CPU RAM DISK SWAP UNPRIV BRIDGE STATIC_IP GATEWAY
                    STORAGE CT_PASSWORD PORT VERSION PROVIDER API_KEY OLLAMA_HOST
EOF
}

# ── Argumente ───────────────────────────────────────────────────────────────
need_val() {
  if (($2 < 2)); then
    err "Option $1 braucht einen Wert."
    usage >&2
    exit 1
  fi
}

parse_args() {
  # ECHTES bash -c-Muster: Optionen hinter dem schließenden Anführungszeichen
  # landen als $0/$1… beim Script. `--` als $0 ist nur der Trenner und wird
  # verworfen; eine Option wie `--status` als $0 wird wieder einsortiert.
  if [[ "${0:-}" == "--" ]]; then
    :
  elif [[ "${0:-}" == --* ]]; then
    set -- "$0" "$@"
  fi

  local -a norm=()
  local a
  for a in "$@"; do
    if [[ "$a" == --*=* ]]; then
      norm+=("${a%%=*}" "${a#*=}")
    else
      norm+=("$a")
    fi
  done
  set -- ${norm[@]+"${norm[@]}"}

  while (($#)); do
    case "$1" in
      --id|--ctid)       need_val "$1" "$#"; CT_ID="$2"; shift 2 ;;
      --storage)         need_val "$1" "$#"; CT_STORAGE="$2"; shift 2 ;;
      --rootfs)          need_val "$1" "$#"; CT_ROOTFS="$2"; DISK_SET=true; shift 2 ;;
      --cores)           need_val "$1" "$#"; CT_CORES="$2"; CORES_SET=true; shift 2 ;;
      --memory)          need_val "$1" "$#"; CT_MEMORY="$2"; MEMORY_SET=true; shift 2 ;;
      --swap)            need_val "$1" "$#"; CT_SWAP="$2"; shift 2 ;;
      --bridge)          need_val "$1" "$#"; CT_BRIDGE="$2"; shift 2 ;;
      --ip)              need_val "$1" "$#"; CT_IP="$2"; IP_SET=true; shift 2 ;;
      --gateway)         need_val "$1" "$#"; CT_GATEWAY="$2"; shift 2 ;;
      --password)        need_val "$1" "$#"; CT_PASSWORD="$2"; PASSWORD_SET=true; shift 2 ;;
      --port)            need_val "$1" "$#"; APP_PORT="$2"; PORT_SET=true; shift 2 ;;
      --version)         need_val "$1" "$#"; APP_VERSION="$2"; shift 2 ;;
      --provider)        need_val "$1" "$#"; PROVIDER="$2"; PROVIDER_SET=true; shift 2 ;;
      --api-key)         need_val "$1" "$#"; API_KEY="$2"; API_KEY_SET=true; shift 2 ;;
      --ollama-host)     need_val "$1" "$#"; OLLAMA_HOST_OPT="$2"; OLLAMA_HOST_SET=true; shift 2 ;;
      --privileged)      UNPRIV=0; UNPRIV_SET=true; shift ;;
      --unprivileged)    UNPRIV=1; UNPRIV_SET=true; shift ;;
      --update)          UPDATE=true; shift ;;
      --uninstall)       UNINSTALL=true; shift ;;
      --status)          STATUS_CHECK=true; shift ;;
      --non-interactive|--yes|-y) NON_INTERACTIVE=1; shift ;;
      --debug|-x)        set -x; shift ;;
      -h|--help)         usage; exit 0 ;;
      -*)                err "Unbekannte Option: $1"; usage >&2; exit 1 ;;
      *)                 err "Unerwartetes Argument: $1"; usage >&2; exit 1 ;;
    esac
  done

  local actions=0
  [[ "$UPDATE" == true ]] && actions=$((actions + 1))
  [[ "$UNINSTALL" == true ]] && actions=$((actions + 1))
  [[ "$STATUS_CHECK" == true ]] && actions=$((actions + 1))
  if ((actions > 1)); then
    die "Bitte nur eine Aktion angeben (--update, --uninstall ODER --status)."
  fi
}

# ── Root & Hilfsfunktionen ──────────────────────────────────────────────────
require_root() {
  [[ ${EUID:-$(id -u)} -eq 0 ]] || die "Bitte als root ausführen (Proxmox-Shell oder sudo -i)."
  command -v pct >/dev/null 2>&1 || die "pct nicht gefunden – läuft das auf einem Proxmox-VE-Host?"
}

ask() { # <prompt> <default> <zielvariable>
  local prompt=$1 default=$2 __var=$3 answer=""
  if [[ -n "$default" ]]; then
    read -r -p "${prompt} [${default}]: " answer || true
  else
    read -r -p "${prompt}: " answer || true
  fi
  printf -v "$__var" '%s' "${answer:-$default}"
}

ask_yes_no() { # <prompt> <default: y|n>
  local prompt=$1 default=${2:-n} answer=""
  read -r -p "${prompt} [j/N]: " answer || true
  answer=${answer:-$default}
  [[ "$answer" =~ ^[jJyY]$ ]]
}

is_uint() { [[ "$1" =~ ^[0-9]+$ ]]; }

validate_ipv4() {
  local ip=$1 o
  [[ "$ip" =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$ ]] || return 1
  for o in "${BASH_REMATCH[@]:1}"; do
    ((10#$o <= 255)) || return 1
  done
  return 0
}

validate_cidr() {
  local cidr=$1
  [[ "$cidr" == */* ]] || return 1
  local ip=${cidr%/*} prefix=${cidr#*/}
  validate_ipv4 "$ip" || return 1
  [[ "$prefix" =~ ^[0-9]{1,2}$ ]] || return 1
  ((10#$prefix <= 32)) || return 1
  return 0
}

validate_flag_values() {
  [[ "$CT_HOSTNAME" =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]] \
    || die "--hostname '${CT_HOSTNAME}': nur Kleinbuchstaben, Ziffern und Bindestriche erlaubt."

  is_uint "$CT_CORES" && ((CT_CORES >= 1 && CT_CORES <= 64)) \
    || die "--cores muss eine Zahl zwischen 1 und 64 sein (ist '${CT_CORES}')."
  is_uint "$CT_MEMORY" && ((CT_MEMORY >= 128 && CT_MEMORY <= 65536)) \
    || die "--memory muss zwischen 128 und 65536 MB liegen (ist '${CT_MEMORY}')."
  is_uint "$CT_SWAP" && ((CT_SWAP <= 65536)) \
    || die "--swap muss zwischen 0 und 65536 MB liegen (ist '${CT_SWAP}')."
  is_uint "$CT_ROOTFS" && ((CT_ROOTFS >= 1 && CT_ROOTFS <= 1024)) \
    || die "--rootfs muss zwischen 1 und 1024 GB liegen (ist '${CT_ROOTFS}')."
  is_uint "$APP_PORT" && ((APP_PORT >= 1 && APP_PORT <= 65535)) \
    || die "--port muss zwischen 1 und 65535 liegen (ist '${APP_PORT}')."
  if [[ "$APP_PORT" == "$UPSTREAM_PORT" ]]; then
    die "--port ${APP_PORT} ist für das interne Upstream-Dashboard reserviert – bitte einen anderen Port wählen."
  fi
  [[ "$UNPRIV" == "1" || "$UNPRIV" == "0" ]] || die "UNPRIV muss 0 oder 1 sein."

  if [[ -n "$CT_IP" ]]; then
    validate_cidr "$CT_IP" || die "--ip '${CT_IP}' ist keine gültige IPv4-CIDR (z. B. 192.168.1.50/24)."
    [[ -n "$CT_GATEWAY" ]] || die "--ip erfordert auch --gateway (z. B. 192.168.1.1)."
    validate_ipv4 "$CT_GATEWAY" || die "--gateway '${CT_GATEWAY}' ist keine gültige IPv4-Adresse."
  elif [[ -n "$CT_GATEWAY" ]]; then
    die "--gateway wurde ohne --ip angegeben."
  fi

  if [[ -n "$CT_PASSWORD" && "$CT_PASSWORD" == *$'\n'* ]]; then
    die "--password darf keinen Zeilenumbruch enthalten."
  fi

  if [[ -n "$APP_VERSION" ]]; then
    APP_VERSION="${APP_VERSION#v}"
    if [[ ! "$APP_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+([-.+][A-Za-z0-9.]+)?$ ]]; then
      die "--version '${APP_VERSION}' ungültig (Beispiel: 1.64.0)."
    fi
  fi

  PROVIDER="${PROVIDER,,}"
  if [[ -n "$PROVIDER" ]]; then
    case "$PROVIDER" in
      ollama|openai|anthropic|openrouter) ;;
      *) die "--provider '${PROVIDER}' ungültig (ollama, openai, anthropic oder openrouter)." ;;
    esac
  fi
  if [[ -n "$API_KEY" ]]; then
    [[ "$PROVIDER" == "openai" || "$PROVIDER" == "anthropic" || "$PROVIDER" == "openrouter" ]] \
      || die "--api-key erfordert --provider openai|anthropic|openrouter (nicht ollama/nichts)."
    [[ "$API_KEY" =~ ^[^[:space:]]+$ ]] || die "--api-key darf keine Leerzeichen/Zeilenumbrüche enthalten."
  fi
  if [[ -n "$OLLAMA_HOST_OPT" ]]; then
    [[ "$OLLAMA_HOST_OPT" =~ ^https?://[^[:space:]]+$ ]] \
      || die "--ollama-host '${OLLAMA_HOST_OPT}' muss mit http:// oder https:// beginnen."
  fi

  if [[ -n "$CT_STORAGE" && ! "$CT_STORAGE" =~ ^[A-Za-z0-9._-]+$ ]]; then
    die "--storage '${CT_STORAGE}' enthält ungültige Zeichen."
  fi
  if [[ ! "$CT_BRIDGE" =~ ^[A-Za-z0-9._-]+$ ]]; then
    die "--bridge '${CT_BRIDGE}' enthält ungültige Zeichen."
  fi
  return 0
}

# ── IDs & Container-Auflösung ───────────────────────────────────────────────
next_free_id() {
  local id
  id=$(pvesh get /cluster/nextid --output-format json 2>/dev/null | tr -d '"' || true)
  [[ "$id" =~ ^[0-9]+$ ]] || id=100
  while pct status "$id" &>/dev/null || qm status "$id" &>/dev/null; do
    id=$((id + 1))
  done
  printf '%s\n' "$id"
}

validate_ctid() {
  local id=$1
  [[ "$id" =~ ^[0-9]+$ ]] || { err "CTID muss numerisch sein."; return 1; }
  ((id >= 100 && id <= 999999999)) || { err "CTID muss zwischen 100 und 999999999 liegen."; return 1; }
  if pct status "$id" &>/dev/null || qm status "$id" &>/dev/null; then
    err "ID ${id} ist bereits belegt (CT oder VM)."
    return 1
  fi
  return 0
}

find_ct_by_hostname() {
  pct list 2>/dev/null | awk -v h="$1" 'NR>1 && $NF == h {print $1}'
}

resolve_existing_ct() {
  if [[ -z "$CT_ID" ]]; then
    local found
    found=$(find_ct_by_hostname "$CT_HOSTNAME")
    if [[ -z "$found" ]]; then
      die "Kein Container mit Hostname '${CT_HOSTNAME}' gefunden – bitte --id angeben."
    fi
    if [[ "$found" == *$'\n'* ]]; then
      die "Mehrere Container mit Hostname '${CT_HOSTNAME}' gefunden – bitte --id angeben."
    fi
    CT_ID="$found"
  fi
  pct status "$CT_ID" &>/dev/null || die "Container ${CT_ID} existiert nicht."
}

host_arch() {
  local m
  m=$(uname -m 2>/dev/null || echo x86_64)
  case "$m" in
    x86_64|amd64)   printf 'amd64\n' ;;
    aarch64|arm64)  printf 'arm64\n' ;;
    *) die "Nicht unterstützte Architektur: ${m} (Debian-Templates gibt es für amd64/arm64)." ;;
  esac
}

# ── Storage (Thin-Pools nur mit Reserve) & Template ─────────────────────────
select_storage() {
  CURRENT_STAGE="Storage-Auswahl"
  if [[ -n "$CT_STORAGE" ]]; then
    pvesm status --content rootdir 2>/dev/null | awk 'NR>1 {print $1}' | grep -qx "$CT_STORAGE" || {
      die "Storage '${CT_STORAGE}' existiert nicht oder unterstützt kein rootdir."
    }
    warn "Storage '${CT_STORAGE}' explizit vorgegeben – Platz/Reserve selbst geprüft?"
    return 0
  fi

  # pvesm status: Name Type Status Total Used Available %. PVE 9 druckt KiB
  # (Header enthält "KiB"), ältere Versionen Bytes – der Header verrät die Einheit.
  local -a rows=()
  mapfile -t rows < <(pvesm status --content rootdir 2>/dev/null | LC_ALL=C awk '
    NR==1 { kib = ($0 ~ /KiB/) ? 1 : 0; next }
    $3 != "active" { next }
    {
      total = $4
      avail = $(NF-1)
      div = kib ? 1048576 : 1073741824
      printf "%s %s %.1f %.1f\n", $1, $2, total / div, avail / div
    }')

  local thin_pick="" thin_pick_avail="" other_pick="" other_pick_avail=""
  local row name type total_gb avail_gb reserve_gb fits
  for row in ${rows[@]+"${rows[@]}"}; do
    read -r name type total_gb avail_gb <<< "$row"
    case "$type" in
      lvmthin|zfspool|btrfs)
        # Thin-Pool nur wählen, wenn nach der Disk mind. 25 % (min. 5 GB) frei bleiben.
        reserve_gb=$(LC_ALL=C awk -v t="$total_gb" 'BEGIN { r = t + 0; r = r * 0.25; if (r < 5) r = 5; printf "%.1f", r }')
        fits=$(LC_ALL=C awk -v a="$avail_gb" -v d="$CT_ROOTFS" -v r="$reserve_gb" \
          'BEGIN { a += 0; d += 0; r += 0; print (a - d >= r) ? "1" : "0" }')
        ((fits)) && [[ -z "$thin_pick" ]] && { thin_pick="$name"; thin_pick_avail="$avail_gb"; }
        ;;
      dir|lvm)
        # Andere Storages brauchen mindestens die Disk-Größe frei.
        fits=$(LC_ALL=C awk -v a="$avail_gb" -v d="$CT_ROOTFS" 'BEGIN { a += 0; d += 0; print (a >= d) ? "1" : "0" }')
        ((fits)) && [[ -z "$other_pick" ]] && { other_pick="$name"; other_pick_avail="$avail_gb"; }
        ;;
    esac
  done

  if [[ -n "$thin_pick" ]]; then
    CT_STORAGE="$thin_pick"
    info "Storage automatisch gewählt: ${CT_STORAGE} (Thin-Pool, ${thin_pick_avail} GB frei)"
  elif [[ -n "$other_pick" ]]; then
    CT_STORAGE="$other_pick"
    info "Storage automatisch gewählt: ${CT_STORAGE} (${other_pick_avail} GB frei)"
    info "Hinweis: Thin-Pool hatte nicht genug Platz/Reserve – daher ${CT_STORAGE}."
  else
    die "Kein Storage hat genug freien Platz für ${CT_ROOTFS} GB (Thin-Pool zusätzlich mit 25 %/min. 5 GB Reserve). pvesm status prüfen, aufräumen, kleineres --rootfs wählen oder STORAGE explizit setzen."
  fi
}

select_template() {
  CURRENT_STAGE="Template"
  info "Aktualisiere Template-Liste (pveam update)"
  pveam update >/dev/null 2>&1 || warn "pveam update fehlgeschlagen – nutze vorhandene Liste."

  local arch tpl="" ver
  arch=$(host_arch)
  # Debian 12 (Python 3.11) bevorzugt, Fallback Debian 13.
  for ver in 12 13; do
    tpl=$(pveam available --section system 2>/dev/null \
      | awk -v re="^debian-${ver}-standard_.*_${arch}[.]tar[.]" '$2 ~ re {print $2}' \
      | sort -V | tail -n1)
    [[ -n "$tpl" ]] && break
  done
  [[ -n "$tpl" ]] || die "Kein Debian-Template (12/13) für Architektur ${arch} verfügbar (pveam available)."

  info "Lade Template ${tpl}"
  pveam download local "$tpl" >/dev/null 2>&1 || true

  TEMPLATE_VOLID=$(pveam list local 2>/dev/null | awk '{print $1}' | grep -F "$tpl" | head -n1 || true)
  [[ -n "$TEMPLATE_VOLID" ]] || die "Template ${tpl} wurde nicht in 'local' gefunden (pveam download fehlgeschlagen?)."
  ok "Template: ${TEMPLATE_VOLID}"
}

# ── Version von der offiziellen Quelle (PyPI) ───────────────────────────────
resolve_version() {
  CURRENT_STAGE="Versions-Ermittlung"
  if [[ -n "$APP_VERSION" ]]; then
    RESOLVED_VERSION="$APP_VERSION"
    info "Version (gepinnt): ${RESOLVED_VERSION}"
    return 0
  fi

  local json="" ver="" api="https://pypi.org/pypi/${PYPI_PACKAGE}/json"
  if command -v curl >/dev/null 2>&1; then
    json=$(curl -fsSL --max-time 20 "$api" 2>/dev/null || true)
  elif command -v wget >/dev/null 2>&1; then
    json=$(wget -qO- --timeout=20 "$api" 2>/dev/null || true)
  fi
  if [[ -n "$json" ]]; then
    if command -v python3 >/dev/null 2>&1; then
      ver=$(printf '%s' "$json" | python3 -c 'import sys,json; print(json.load(sys.stdin)["info"]["version"])' 2>/dev/null || true)
    fi
    if [[ -z "$ver" ]]; then
      ver=$(printf '%s' "$json" \
        | grep -oE '"version"[[:space:]]*:[[:space:]]*"[^"]+"' \
        | head -n1 \
        | sed -E 's/.*"([^"]+)"$/\1/' || true)
    fi
  fi
  if [[ "$ver" =~ ^[0-9]+\.[0-9]+\.[0-9]+([-.+][A-Za-z0-9.]+)?$ ]]; then
    RESOLVED_VERSION="$ver"
    info "Aktuelle PyPI-Version: ${RESOLVED_VERSION}"
  else
    RESOLVED_VERSION="$VERSION_FALLBACK"
    warn "PyPI-Abfrage fehlgeschlagen – nutze Fallback ${VERSION_FALLBACK}"
  fi
}

gen_password() {
  local pw=""
  pw=$(openssl rand -base64 12 2>/dev/null | tr -d '/+=' | cut -c1-16 || true)
  ((${#pw} >= 12)) || pw=$(head -c 12 /dev/urandom | od -An -tx1 | tr -d ' \n')
  printf '%s' "$pw"
}

# ── Container erstellen & starten ───────────────────────────────────────────
create_container() {
  CURRENT_STAGE="Container-Erstellung"
  local net="name=eth0,bridge=${CT_BRIDGE}"
  if [[ -n "$CT_IP" ]]; then
    net+=",ip=${CT_IP},gw=${CT_GATEWAY}"
  else
    net+=",ip=dhcp"
  fi

  local -a args=(
    "$CT_ID" "$TEMPLATE_VOLID"
    --hostname "$CT_HOSTNAME"
    --cores "$CT_CORES"
    --memory "$CT_MEMORY"
    --swap "$CT_SWAP"
    --rootfs "${CT_STORAGE}:${CT_ROOTFS}"
    --net0 "$net"
    --unprivileged "$UNPRIV"
    --features "nesting=1,keyctl=1"
    --onboot 1
    --start 1
    --description "${APP_NAME} - ${UPSTREAM_URL} | Installer ${REPO_URL}"
  )

  if [[ -n "$CT_IP" ]]; then
    local dns
    dns=$(awk '/^nameserver/ {print $2}' /etc/resolv.conf 2>/dev/null \
      | grep -vE '^(127\.|::1$)' | head -n1 || true)
    args+=(--nameserver "${dns:-1.1.1.1}")
  fi
  [[ -n "$CT_PASSWORD" ]] && args+=(--password "$CT_PASSWORD")

  info "Erstelle Container ${CT_ID}: ${CT_CORES} vCPU, ${CT_MEMORY} MB RAM, ${CT_ROOTFS} GB Disk (${CT_STORAGE})"
  pct create "${args[@]}"
  ok "Container ${CT_ID} erstellt und gestartet"
}

wait_for_container() {
  CURRENT_STAGE="Container-Start"
  local i
  for ((i = 1; i <= 60; i++)); do
    pct status "$CT_ID" 2>/dev/null | grep -q running && break
    sleep 1
  done
  pct status "$CT_ID" 2>/dev/null | grep -q running || die "Container ${CT_ID} läuft nach 60 s nicht."

  CT_IP_ADDR=""
  for ((i = 1; i <= 90; i++)); do
    CT_IP_ADDR=$(pct exec "$CT_ID" -- ip -4 -o addr show dev eth0 2>/dev/null \
      | awk '{print $4}' | cut -d/ -f1 | head -n1 || true)
    [[ -n "$CT_IP_ADDR" ]] && break
    sleep 1
  done
  if [[ -z "$CT_IP_ADDR" ]]; then
    pct exec "$CT_ID" -- ip addr 2>&1 || true
    die "Container ${CT_ID} hat keine IPv4-Adresse erhalten (DHCP/Netz prüfen)."
  fi
  ok "Container-IP: ${CT_IP_ADDR}"

  local dns_ok=0
  for ((i = 1; i <= 30; i++)); do
    if pct exec "$CT_ID" -- getent hosts pypi.org >/dev/null 2>&1 \
      && pct exec "$CT_ID" -- getent hosts registry.npmjs.org >/dev/null 2>&1; then
      dns_ok=1
      break
    fi
    sleep 1
  done
  if ((dns_ok == 0)); then
    pct exec "$CT_ID" -- cat /etc/resolv.conf >&2 || true
    die "Kein DNS im Container (pypi.org/registry.npmjs.org nicht auflösbar) – /etc/resolv.conf prüfen."
  fi
  ok "DNS im Container funktioniert"
}

# ── In-Container-Setup-Script (idempotent) ──────────────────────────────────
# ACHTUNG: QUOTIERTER Heredoc ('INNEREOF') – nichts wird vom Host expandiert.
# Alle Werte kommen als Umgebungsvariablen via `pct exec -- env …` in den CT.
write_inner_script() {
  cat > "${TMP_DIR}/setup-inner.sh" <<'INNEREOF'
#!/usr/bin/env bash
# =============================================================================
# Hermes Life OS – In-Container-Setup (idempotent – sicher für Update & Re-Run)
# Variablen via env: HLO_MODE=install|update, HLO_VERSION, HLO_PORT,
#   HLO_PROVIDER, HLO_API_KEY, HLO_OLLAMA_HOST,
#   HLO_PROVIDER_SET, HLO_API_KEY_SET, HLO_OLLAMA_SET (jeweils 0|1),
#   HLO_REPO_URL, HLO_REPO_BRANCH, HLO_UPSTREAM_PORT
# =============================================================================
set -Eeuo pipefail

MODE="${HLO_MODE:-install}"
VERSION="${HLO_VERSION:-}"
PORT="${HLO_PORT:-8080}"
PROVIDER="${HLO_PROVIDER:-}"
API_KEY="${HLO_API_KEY:-}"
OLLAMA_HOST_OPT="${HLO_OLLAMA_HOST:-}"
PROVIDER_SET="${HLO_PROVIDER_SET:-0}"
API_KEY_SET="${HLO_API_KEY_SET:-0}"
OLLAMA_SET="${HLO_OLLAMA_SET:-0}"
REPO_URL="${HLO_REPO_URL:-https://github.com/HatchetMan111/HermesLifeOSProxmox}"
REPO_BRANCH="${HLO_REPO_BRANCH:-main}"
UPSTREAM_PORT="${HLO_UPSTREAM_PORT:-18090}"

APP_DIR="/opt/hermes-life-os"
VENV_DIR="${APP_DIR}/.venv"
UI_SRC_DIR="${APP_DIR}/ui-src"
UI_DIR="${APP_DIR}/dashboard"
ENV_DIR="/etc/hermes-life-os"
ENV_FILE="${ENV_DIR}/hermes-life-os.env"
DATA_HOME="/var/lib/hermes-life-os"
SERVICE_USER="hermes-life-os"
SERVICE_NAME="hermes-life-os-web"
DASHBOARD_SERVICE="hermes-life-os-dashboard"
UNIT_FILE="/etc/systemd/system/${SERVICE_NAME}.service"
DASHBOARD_UNIT="/etc/systemd/system/${DASHBOARD_SERVICE}.service"
SPEC="hermes-life-os[web,encryption]"

export DEBIAN_FRONTEND=noninteractive
export PIP_NO_CACHE_DIR=1
msg() { printf '[setup] %s\n' "$*"; }
fail() { printf '[setup] FEHLER: %s\n' "$*" >&2; exit 1; }
trap 'printf "[setup] FEHLER in Zeile %s: %s\n" "$LINENO" "$BASH_COMMAND" >&2' ERR

msg "Installiere Basis-Pakete (python3, venv, curl, git, nodejs, npm) ..."
run_apt() { # apt-Lock-Retry: apt-daily kann den Lock kurz halten
  local attempt
  for attempt in 1 2 3 4 5; do
    if "$@"; then return 0; fi
    msg "apt-Versuch ${attempt}/5 fehlgeschlagen – warte 10 s ..."
    sleep 10
  done
  return 1
}
run_apt apt-get update -qq || fail "apt-get update ist fehlgeschlagen (Netzwerk/Repository prüfen)."
run_apt apt-get install -y -qq --no-install-recommends ca-certificates curl git nodejs npm python3 python3-venv \
  || fail "Basis-Pakete konnten nicht installiert werden (apt-get install)."
apt-get check >/dev/null 2>&1 || fail "Paketabhängigkeiten sind nach der Installation beschädigt (apt-get check)."

msg "Lege Systemuser ${SERVICE_USER} und Verzeichnisse an ..."
if ! id -u "$SERVICE_USER" >/dev/null 2>&1; then
  useradd --system --user-group --home-dir "$DATA_HOME" --create-home --shell /usr/sbin/nologin "$SERVICE_USER"
fi
mkdir -p "$DATA_HOME" "$APP_DIR" "$ENV_DIR"
chown "$SERVICE_USER:$SERVICE_USER" "$DATA_HOME"
chmod 0700 "$DATA_HOME"
chown root:root "$APP_DIR"
chmod 0755 "$APP_DIR"
chown root:"$SERVICE_USER" "$ENV_DIR"
chmod 0750 "$ENV_DIR"

msg "Erstelle venv und installiere ${SPEC}${VERSION:+ ==${VERSION}} ..."
if [[ ! -x "${VENV_DIR}/bin/python" ]]; then
  python3 -m venv "$VENV_DIR"
fi
run_pip() { # Netzwerk-Retry für PyPI
  local attempt
  for attempt in 1 2 3; do
    if "${VENV_DIR}/bin/pip" install --quiet --disable-pip-version-check "$@"; then return 0; fi
    msg "pip-Versuch ${attempt}/3 fehlgeschlagen – warte 10 s ..."
    sleep 10
  done
  return 1
}
run_pip --upgrade pip || fail "pip-Upgrade ist fehlgeschlagen (Netzwerk/PyPI prüfen)."
if [[ -n "$VERSION" ]]; then
  run_pip --upgrade "${SPEC}==${VERSION}" || fail "Installation von ${SPEC}==${VERSION} ist fehlgeschlagen (Netzwerk/PyPI prüfen)."
else
  run_pip --upgrade "$SPEC" || fail "Installation von ${SPEC} ist fehlgeschlagen (Netzwerk/PyPI prüfen)."
fi
chmod -R a+rX "$APP_DIR"

msg "Wende Mobile-/Overflow-Patch auf das Dashboard an ..."
python3 - "$VENV_DIR" <<'PYEOF'
import glob, pathlib, sys
venv = sys.argv[1]
cands = sorted(glob.glob(venv + "/lib/python*/site-packages/hermes_life_os/web_dashboard.py"))
if not cands:
    raise SystemExit("web_dashboard.py nicht im venv gefunden")
p = pathlib.Path(cands[0])
s = p.read_text(encoding="utf-8")
marker = "/* hermes-life-os-proxmox: mobile + overflow patch */"
if marker not in s:
    if "</style>" not in s:
        raise SystemExit("</style> nicht in web_dashboard.py gefunden")
    css = (
        "\n  " + marker + "\n"
        "  html, body { overflow-x: clip; overscroll-behavior-x: none; }\n"
        "  .controls select, .controls button { font-size: 16px; min-height: 40px; }\n"
        "  @media (max-width: 600px) { body { padding: 16px; } .card { padding: 16px; } }\n"
    )
    p.write_text(s.replace("</style>", css + "</style>", 1), encoding="utf-8")
    print("mobile patch applied")
else:
    print("mobile patch already present")
PYEOF

msg "Baue modernes Dashboard (React/Vite) aus ${REPO_URL} ..."
if [[ -d "${UI_SRC_DIR}/.git" ]]; then
  git -C "$UI_SRC_DIR" fetch --depth 1 origin "$REPO_BRANCH"
  git -C "$UI_SRC_DIR" reset --hard "origin/${REPO_BRANCH}"
else
  rm -rf "$UI_SRC_DIR"
  git clone --depth 1 --branch "$REPO_BRANCH" "$REPO_URL" "$UI_SRC_DIR"
fi
[[ -f "${UI_SRC_DIR}/dashboard/server.py" ]] || fail "dashboard/server.py fehlt im Installer-Repo (${REPO_URL})."
[[ -f "${UI_SRC_DIR}/dashboard/lifeos_service.py" ]] || fail "dashboard/lifeos_service.py fehlt im Installer-Repo (${REPO_URL})."
run_npm_ci() { # Netzwerk-Retry für npm-Registry
  local attempt
  for attempt in 1 2 3; do
    if ( cd "${UI_SRC_DIR}/dashboard" && npm_config_cache=/tmp/hlo-npm-cache npm ci --no-audit --no-fund ); then
      return 0
    fi
    msg "npm-ci-Versuch ${attempt}/3 fehlgeschlagen – räume Cache auf und warte 10 s ..."
    rm -rf /tmp/hlo-npm-cache "${UI_SRC_DIR}/dashboard/node_modules"
    sleep 10
  done
  return 1
}
run_npm_ci || fail "npm ci ist fehlgeschlagen (Netzwerk/Registry prüfen)."
( cd "${UI_SRC_DIR}/dashboard" && npm_config_cache=/tmp/hlo-npm-cache npm run build ) \
  || fail "Dashboard-Build (npm run build) ist fehlgeschlagen."
[[ -f "${UI_SRC_DIR}/dashboard/dist/index.html" ]] || fail "Frontend-Build hat kein dist/index.html erzeugt."
rm -rf "$UI_DIR"
mkdir -p "$UI_DIR"
cp "${UI_SRC_DIR}/dashboard/"*.py "${UI_DIR}/"
cp -r "${UI_SRC_DIR}/dashboard/dist" "${UI_DIR}/dist"
chown -R root:root "$UI_DIR"
chmod -R a+rX "$UI_DIR"
rm -rf "${UI_SRC_DIR}/dashboard/node_modules" /tmp/hlo-npm-cache
# Build-Caches entfernen – hält den Container auch auf engen Hosts klein.
rm -rf /root/.cache /var/lib/apt/lists/* /var/cache/apt/archives/*.deb 2>/dev/null || true
msg "Dashboard gebaut (${UI_DIR}/dist)."

env_set() { # <key> <value> – ersetzt/ergänzt KEY=… in ENV_FILE
  local k=$1 v=$2 tmp
  tmp=$(mktemp)
  awk -v k="$k" -v v="$v" '
    BEGIN { done = 0 }
    {
      if (index($0, k "=") == 1) { if (!done) { print k "=" v; done = 1 }; next }
      print
    }
    END { if (!done) print k "=" v }
  ' "$ENV_FILE" > "$tmp"
  mv "$tmp" "$ENV_FILE"
}

if [[ ! -f "$ENV_FILE" ]]; then
  msg "Schreibe ${ENV_FILE} ..."
  cat > "$ENV_FILE" <<ENVEOF
# Hermes Life OS – Konfiguration (vom Proxmox-Installer angelegt)
# Rechte: 0600. Enthält ggf. API-Keys – nicht kopieren/veröffentlichen.
#
# LLM-Provider: ollama | openai | anthropic | openrouter (leer = Automatik)
# LIFE_OS_PROVIDER=openrouter
# OPENROUTER_API_KEY=
# OPENAI_API_KEY=
# ANTHROPIC_API_KEY=
# OLLAMA_HOST=http://localhost:11434
#
# Optional: Datenverschlüsselung (vorhandene Klartext-Daten werden migriert)
# LIFE_OS_ENCRYPTION_KEY=
#
# HOME zeigt CLI und Dienst auf denselben Datenordner (~/.hermes/life-os):
HOME=${DATA_HOME}
# Vom Installer verwaltet (Port des Web-Dashboards):
HERMES_LIFE_OS_PORT=${PORT}
ENVEOF
fi

if [[ "$PROVIDER_SET" == "1" && -n "$PROVIDER" ]]; then
  env_set LIFE_OS_PROVIDER "$PROVIDER"
  msg "Provider gesetzt: ${PROVIDER}"
fi
if [[ "$API_KEY_SET" == "1" && -n "$API_KEY" ]]; then
  case "$PROVIDER" in
    openai)     env_set OPENAI_API_KEY "$API_KEY" ;;
    anthropic)  env_set ANTHROPIC_API_KEY "$API_KEY" ;;
    openrouter) env_set OPENROUTER_API_KEY "$API_KEY" ;;
    *) fail "API-Key ohne passenden Provider (openai|anthropic|openrouter)." ;;
  esac
  msg "API-Key gesetzt (${PROVIDER})."
fi
if [[ "$OLLAMA_SET" == "1" && -n "$OLLAMA_HOST_OPT" ]]; then
  env_set OLLAMA_HOST "$OLLAMA_HOST_OPT"
  msg "OLLAMA_HOST gesetzt."
fi
env_set HERMES_LIFE_OS_PORT "$PORT"
chown "$SERVICE_USER:$SERVICE_USER" "$ENV_FILE"
chmod 0600 "$ENV_FILE"

msg "Schreibe systemd-Unit ${SERVICE_NAME}.service (nur intern, 127.0.0.1:${UPSTREAM_PORT}) ..."
cat > "$UNIT_FILE" <<UNITEOF
[Unit]
Description=Hermes Life OS Upstream Dashboard (intern)
Documentation=https://github.com/Lethe044/hermes-life-os
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=${SERVICE_USER}
Group=${SERVICE_USER}
WorkingDirectory=${APP_DIR}
Environment=HOME=${DATA_HOME}
Environment=PYTHONUNBUFFERED=1
Environment=PYTHONDONTWRITEBYTECODE=1
EnvironmentFile=-${ENV_FILE}
ExecStart=${VENV_DIR}/bin/hermes-life-os-web --host 127.0.0.1 --port ${UPSTREAM_PORT}
Restart=always
RestartSec=3
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=strict
ProtectHome=true
ReadWritePaths=${DATA_HOME}

[Install]
WantedBy=multi-user.target
UNITEOF

msg "Schreibe systemd-Unit ${DASHBOARD_SERVICE}.service (modernes UI, 0.0.0.0:${PORT}) ..."
cat > "$DASHBOARD_UNIT" <<DASHUNITEOF
[Unit]
Description=Hermes Life OS Modern Dashboard (React UI + API-Proxy)
Documentation=${REPO_URL}
After=network-online.target hermes-life-os-web.service
Wants=network-online.target hermes-life-os-web.service

[Service]
Type=simple
User=${SERVICE_USER}
Group=${SERVICE_USER}
WorkingDirectory=${UI_DIR}
Environment=HOME=${DATA_HOME}
Environment=PYTHONUNBUFFERED=1
Environment=PYTHONDONTWRITEBYTECODE=1
EnvironmentFile=-${ENV_FILE}
ExecStart=${VENV_DIR}/bin/python ${UI_DIR}/server.py --host 0.0.0.0 --port ${PORT} --upstream http://127.0.0.1:${UPSTREAM_PORT}
Restart=always
RestartSec=3
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=strict
ProtectHome=true
ReadWritePaths=${DATA_HOME}

[Install]
WantedBy=multi-user.target
DASHUNITEOF

msg "Lege CLI-Symlinks und Env-Wrapper an ..."
for b in "${VENV_DIR}"/bin/hermes-life-os*; do
  [[ -e "$b" ]] || continue
  ln -sfn "$b" "/usr/local/bin/$(basename "$b")"
done
cat > /usr/local/bin/hermes-life-os-shell <<'SHELLEOF'
#!/usr/bin/env bash
# Öffnet eine Shell mit geladener Hermes-Life-OS-Konfiguration (HOME, Provider-Keys).
# Beispiel: /usr/local/bin/hermes-life-os-shell -c 'hermes-life-os --mode chat'
set -euo pipefail
# pct exec setzt einen minimalen PATH ohne /usr/local/bin – hier ergänzen.
export PATH="/usr/local/bin:$PATH"
ENV_FILE=/etc/hermes-life-os/hermes-life-os.env
if [[ -r "$ENV_FILE" ]]; then
  set -a
  # shellcheck disable=SC1090
  . "$ENV_FILE"
  set +a
fi
exec /bin/bash "$@"
SHELLEOF
chmod 0755 /usr/local/bin/hermes-life-os-shell

msg "Aktiviere und starte Dienste ..."
systemctl daemon-reload
systemctl enable "${SERVICE_NAME}.service" >/dev/null
systemctl enable "${DASHBOARD_SERVICE}.service" >/dev/null
systemctl restart "${SERVICE_NAME}.service"
systemctl restart "${DASHBOARD_SERVICE}.service"
msg "Setup abgeschlossen (Modus: ${MODE})."
INNEREOF
}

run_inner() { # <mode>
  local mode=$1
  CURRENT_STAGE="Setup im Container"
  local p=0 a=0 o=0
  [[ "$PROVIDER_SET" == true ]] && p=1
  [[ "$API_KEY_SET" == true ]] && a=1
  [[ "$OLLAMA_HOST_SET" == true ]] && o=1
  pct push "$CT_ID" "${TMP_DIR}/setup-inner.sh" /root/setup-inner.sh
  pct exec "$CT_ID" -- env \
    HLO_MODE="$mode" \
    HLO_VERSION="$RESOLVED_VERSION" \
    HLO_PORT="$APP_PORT" \
    HLO_PROVIDER="$PROVIDER" \
    HLO_API_KEY="$API_KEY" \
    HLO_OLLAMA_HOST="$OLLAMA_HOST_OPT" \
    HLO_PROVIDER_SET="$p" \
    HLO_API_KEY_SET="$a" \
    HLO_OLLAMA_SET="$o" \
    HLO_REPO_URL="$REPO_URL" \
    HLO_REPO_BRANCH="$REPO_BRANCH" \
    HLO_UPSTREAM_PORT="$UPSTREAM_PORT" \
    bash /root/setup-inner.sh
}

# ── Zustand aus dem Container lesen ─────────────────────────────────────────
env_file_value() { # <key>
  { pct exec "$CT_ID" -- cat /etc/hermes-life-os/hermes-life-os.env 2>/dev/null || true; } \
    | awk -F= -v k="$1" '$1 == k { sub(/^[^=]*=/, ""); print; exit }' || true
}

detect_effective_port() {
  EFFECTIVE_PORT="$APP_PORT"
  local p=""
  p=$(env_file_value HERMES_LIFE_OS_PORT)
  # Öffentlicher Port steht in der Dashboard-Unit (Fallback Alt-Installation:
  # Web-Unit). Die interne 18090-Unit darf nie als öffentlicher Port gelten.
  if [[ ! "$p" =~ ^[0-9]+$ || "$p" == "$UPSTREAM_PORT" ]]; then
    p=$( { pct exec "$CT_ID" -- cat /etc/systemd/system/hermes-life-os-dashboard.service 2>/dev/null || true; } \
      | grep -oE -- '--port[ =][0-9]+' | head -n1 | grep -oE '[0-9]+' || true)
  fi
  if [[ ! "$p" =~ ^[0-9]+$ || "$p" == "$UPSTREAM_PORT" ]]; then
    p=$( { pct exec "$CT_ID" -- cat /etc/systemd/system/hermes-life-os-web.service 2>/dev/null || true; } \
      | grep -oE -- '--port[ =][0-9]+' | head -n1 | grep -oE '[0-9]+' || true)
  fi
  if [[ "$p" =~ ^[0-9]+$ && "$p" != "$UPSTREAM_PORT" ]]; then
    EFFECTIVE_PORT="$p"
  fi
}

detect_provider_state() {
  local p key_name="" key_val=""
  p=$(env_file_value LIFE_OS_PROVIDER)
  if [[ -z "$p" ]]; then
    if [[ -n "$(env_file_value OPENROUTER_API_KEY)" ]]; then p="openrouter"
    elif [[ -n "$(env_file_value OPENAI_API_KEY)" ]]; then p="openai"
    elif [[ -n "$(env_file_value ANTHROPIC_API_KEY)" ]]; then p="anthropic"
    fi
  fi
  if [[ -z "$p" ]]; then
    EFFECTIVE_PROVIDER_NOTE="nicht konfiguriert – Tool-CLI + Dashboard gehen ohne; Chat braucht LLM-Backend"
    return 0
  fi
  case "$p" in
    ollama)
      local oh=""
      oh=$(env_file_value OLLAMA_HOST)
      EFFECTIVE_PROVIDER_NOTE="lokal via Ollama${oh:+ (${oh})}"
      ;;
    openai)     key_name=OPENAI_API_KEY ;;
    anthropic)  key_name=ANTHROPIC_API_KEY ;;
    openrouter) key_name=OPENROUTER_API_KEY ;;
  esac
  if [[ -n "$key_name" ]]; then
    key_val=$(env_file_value "$key_name")
    if [[ -n "$key_val" ]]; then
      EFFECTIVE_PROVIDER_NOTE="${p} (API-Key gesetzt)"
    else
      EFFECTIVE_PROVIDER_NOTE="${p} (kein API-Key gesetzt)"
    fi
  fi
}

# ── Verifikation ────────────────────────────────────────────────────────────
verify_install() {
  CURRENT_STAGE="Verifikation"
  detect_effective_port

  local web_ok=0 dash_ok=0 http_ok=0 api_ok=0 health_ok=0 pwa_ok=0 boot_ok=0 i base url onboot
  for ((i = 1; i <= 15; i++)); do
    web_ok=0; dash_ok=0
    if pct exec "$CT_ID" -- systemctl is-active --quiet hermes-life-os-web.service; then web_ok=1; fi
    if pct exec "$CT_ID" -- systemctl is-active --quiet hermes-life-os-dashboard.service; then dash_ok=1; fi
    ((web_ok && dash_ok)) && break
    sleep 1
  done
  if ((web_ok)); then
    ok "Service hermes-life-os-web (intern) ist aktiv"
  else
    err "Service hermes-life-os-web ist NICHT aktiv"
  fi
  if ((dash_ok)); then
    ok "Service hermes-life-os-dashboard ist aktiv"
  else
    err "Service hermes-life-os-dashboard ist NICHT aktiv"
  fi

  base="http://${CT_IP_ADDR}:${EFFECTIVE_PORT}"
  url="${base}${HEALTH_PATH}"
  for ((i = 1; i <= 15; i++)); do
    if curl -fsS --max-time 5 "$url" >/dev/null 2>&1; then
      http_ok=1
      break
    fi
    sleep 1
  done
  if ((http_ok)); then
    ok "Dashboard antwortet (${url})"
  else
    err "Dashboard antwortet nicht (${url})"
  fi

  for ((i = 1; i <= 5; i++)); do
    if curl -fsS --max-time 5 "${base}/api/dashboard-data?days=7" 2>/dev/null | grep -q '"entry_count"'; then
      api_ok=1
      break
    fi
    sleep 1
  done
  if ((api_ok)); then
    ok "Dashboard-API liefert Daten (${base}/api/dashboard-data)"
  else
    err "Dashboard-API antwortet nicht wie erwartet (${base}/api/dashboard-data)"
  fi

  for ((i = 1; i <= 5; i++)); do
    if curl -fsS --max-time 5 "${base}/api/healthz" 2>/dev/null | grep -qE '"status"[[:space:]]*:[[:space:]]*"ok"'; then
      health_ok=1
      break
    fi
    sleep 1
  done
  if ((health_ok)); then
    ok "Health-Endpunkt antwortet (${base}/api/healthz)"
  else
    err "Health-Endpunkt antwortet nicht wie erwartet (${base}/api/healthz)"
  fi

  for ((i = 1; i <= 5; i++)); do
    if curl -fsS --max-time 5 "${base}/manifest.webmanifest" 2>/dev/null | grep -q '"start_url"' \
      && curl -fsS --max-time 5 "${base}/sw.js" 2>/dev/null | grep -q 'addEventListener'; then
      pwa_ok=1
      break
    fi
    sleep 1
  done
  if ((pwa_ok)); then
    ok "PWA-Bausteine antworten (manifest.webmanifest + sw.js)"
  else
    err "PWA-Bausteine antworten nicht wie erwartet (${base}/manifest.webmanifest, ${base}/sw.js)"
  fi

  onboot=$(pct config "$CT_ID" 2>/dev/null | awk -F': ' '/^onboot:/ {print $2; exit}')
  if [[ "$onboot" == "1" ]]; then
    boot_ok=1
    ok "Container startet automatisch mit (onboot=1)"
  else
    err "Container hat onboot=${onboot:-0} – bitte 'pct set ${CT_ID} --onboot 1' setzen."
  fi

  if ((web_ok && dash_ok && http_ok && api_ok && health_ok && pwa_ok && boot_ok)); then
    return 0
  fi

  info "---- Diagnose ----"
  pct exec "$CT_ID" -- systemctl status hermes-life-os-web.service --no-pager -l 2>&1 || true
  pct exec "$CT_ID" -- journalctl -u hermes-life-os-web.service -n 50 --no-pager 2>&1 || true
  pct exec "$CT_ID" -- systemctl status hermes-life-os-dashboard.service --no-pager -l 2>&1 || true
  pct exec "$CT_ID" -- journalctl -u hermes-life-os-dashboard.service -n 50 --no-pager 2>&1 || true
  die "Installation unvollständig – siehe Ausgabe oben."
}

# ── Zusammenfassung ─────────────────────────────────────────────────────────
summary() {
  detect_effective_port
  detect_provider_state
  local url cfg hn cores mem disk rootfs
  url="http://${CT_IP_ADDR}:${EFFECTIVE_PORT}"

  cfg=$(pct config "$CT_ID" 2>/dev/null || true)
  hn=$(printf '%s\n' "$cfg" | awk -F': ' '/^hostname:/ {print $2; exit}')
  [[ -n "$hn" ]] || hn="$CT_HOSTNAME"
  cores=$(printf '%s\n' "$cfg" | awk -F': ' '/^cores:/ {print $2; exit}')
  mem=$(printf '%s\n' "$cfg" | awk -F': ' '/^memory:/ {print $2; exit}')
  rootfs=$(printf '%s\n' "$cfg" | awk -F': ' '/^rootfs:/ {print $2; exit}')
  disk=$(printf '%s' "$rootfs" | sed -nE 's/.*size=([0-9.]+)G.*/\1/p')
  [[ -n "$cores" ]] || cores="$CT_CORES"
  [[ -n "$mem" ]] || mem="$CT_MEMORY"
  [[ -n "$disk" ]] || disk="$CT_ROOTFS"

  printf '\n'
  ok "${APP_NAME} ${RESOLVED_VERSION} ist bereit!"
  printf '  URL          : %s%s%s\n' "$GN" "$url" "$CL"
  printf '  Dashboard    : modernes React-Dashboard mit direktem Check-in, KEIN Login – nur im LAN betreiben\n'
  printf '  Version      : %s\n' "${RESOLVED_VERSION:-unbekannt}"
  printf '  Container    : %s (%s) – %s\n' "$CT_ID" "$hn" "$(pct status "$CT_ID" 2>/dev/null | awk '{print $2}' || true)"
  printf '  IP           : %s\n' "$CT_IP_ADDR"
  printf '  Ressourcen   : %s vCPU, %s MB RAM, %s GB Disk\n' "$cores" "$mem" "$disk"
  printf '  Daten        : /var/lib/hermes-life-os/.hermes/life-os (JSON, im Container)\n'
  printf '  Konfig       : /etc/hermes-life-os/hermes-life-os.env (0600)\n'
  printf '  Provider     : %s\n' "${EFFECTIVE_PROVIDER_NOTE:-nicht konfiguriert}"
  printf '  CLI/Chat     : pct exec %s -- /usr/local/bin/hermes-life-os-shell -c '\''hermes-life-os --mode chat'\''\n' "$CT_ID"
  printf '  Tool-CLI     : pct exec %s -- /usr/local/bin/hermes-life-os-shell -c '\''hermes-life-os-tool list'\''\n' "$CT_ID"
  if [[ "$SUMMARY_MODE" == "install" && -n "$CT_PASSWORD" ]]; then
    printf '  Root-PW      : %s (wird im Klartext angezeigt – danach ändern!)\n' "$CT_PASSWORD"
  fi
  printf '  Update       : %s --update\n' "$ONE_LINER"
  printf '  Status       : %s --status\n' "$ONE_LINER"
  printf '  Logs         : pct exec %s -- journalctl -u hermes-life-os-dashboard -f\n' "$CT_ID"
  printf '  Konsole      : pct enter %s\n' "$CT_ID"
}

# ── Installation ────────────────────────────────────────────────────────────
do_install() {
  CURRENT_STAGE="Installation"
  header "${APP_NAME} – Proxmox-Installer v${INSTALLER_VERSION}"
  validate_flag_values

  if [[ -n "$CT_ID" ]]; then
    if pct status "$CT_ID" &>/dev/null || qm status "$CT_ID" &>/dev/null; then
      if ((!NON_INTERACTIVE)) && ask_yes_no "Container ${CT_ID} existiert bereits. Update von ${APP_NAME} durchführen?" y; then
        do_update
        return 0
      fi
      die "Container ${CT_ID} existiert bereits – nutze --update (oder eine andere --id)."
    fi
  else
    if ((!NON_INTERACTIVE)); then
      local default_id input
      default_id=$(next_free_id)
      input="$default_id"
      while true; do
        ask "Container-ID" "$input" CT_ID
        if validate_ctid "$CT_ID"; then
          break
        fi
        input="$default_id"
      done
    else
      CT_ID=$(next_free_id)
    fi
  fi

  if ((!NON_INTERACTIVE)); then
    [[ "$CORES_SET" == true ]] || ask "CPU-Kerne" "$CT_CORES" CT_CORES
    [[ "$MEMORY_SET" == true ]] || ask "RAM in MB" "$CT_MEMORY" CT_MEMORY
    [[ "$DISK_SET" == true ]] || ask "Disk in GB" "$CT_ROOTFS" CT_ROOTFS
    if [[ "$UNPRIV_SET" != true ]]; then
      if ask_yes_no "Unprivileged Container (empfohlen)?" y; then
        UNPRIV=1
      else
        UNPRIV=0
        warn "Privileged Container: mehr Rechte im Host-Kernel. Nur wenn die App es zwingend braucht."
      fi
    fi
    [[ "$IP_SET" == true ]] || ask "Statische IP (CIDR, leer = DHCP)" "$CT_IP" CT_IP
    if [[ -n "$CT_IP" && -z "$CT_GATEWAY" ]]; then
      ask "Gateway" "$CT_GATEWAY" CT_GATEWAY
    fi
    [[ "$PASSWORD_SET" == true ]] || ask "Root-Passwort für den Container (leer = generieren)" "$CT_PASSWORD" CT_PASSWORD
  fi

  validate_ctid "$CT_ID" || exit 1
  validate_flag_values

  if [[ -z "$CT_PASSWORD" ]]; then
    CT_PASSWORD=$(gen_password)
  fi

  select_storage
  select_template
  resolve_version

  create_container
  wait_for_container
  write_inner_script
  run_inner "install"

  verify_install
  SUMMARY_MODE="install"
  summary
}

# ── Update ──────────────────────────────────────────────────────────────────
do_update() {
  CURRENT_STAGE="Update"
  header "${APP_NAME} – Update"
  validate_flag_values
  resolve_existing_ct

  if pct status "$CT_ID" 2>/dev/null | grep -q running; then
    :
  else
    info "Starte Container ${CT_ID} ..."
    pct start "$CT_ID"
  fi
  wait_for_container
  resolve_version

  local existing_port
  existing_port=$(env_file_value HERMES_LIFE_OS_PORT)
  if [[ ! "$existing_port" =~ ^[0-9]+$ || "$existing_port" == "$UPSTREAM_PORT" ]]; then
    existing_port=$( { pct exec "$CT_ID" -- cat /etc/systemd/system/hermes-life-os-dashboard.service 2>/dev/null || true; } \
      | grep -oE -- '--port[ =][0-9]+' | head -n1 | grep -oE '[0-9]+' || true)
  fi
  if [[ ! "$existing_port" =~ ^[0-9]+$ || "$existing_port" == "$UPSTREAM_PORT" ]]; then
    existing_port=$( { pct exec "$CT_ID" -- cat /etc/systemd/system/hermes-life-os-web.service 2>/dev/null || true; } \
      | grep -oE -- '--port[ =][0-9]+' | head -n1 | grep -oE '[0-9]+' || true)
  fi
  if [[ ! "$existing_port" =~ ^[0-9]+$ || "$existing_port" == "$UPSTREAM_PORT" ]]; then
    existing_port=8080
  fi
  if [[ "$PORT_SET" == true && "$APP_PORT" != "$existing_port" ]]; then
    die "--port ${APP_PORT} weicht von der bestehenden Installation (${existing_port}) ab – Port-Änderung wird von --update nicht unterstützt."
  fi
  APP_PORT="$existing_port"

  write_inner_script
  run_inner "update"

  verify_install
  SUMMARY_MODE="update"
  summary
  ok "Update abgeschlossen."
}

# ── Deinstall ───────────────────────────────────────────────────────────────
do_uninstall() {
  CURRENT_STAGE="Deinstall"
  header "${APP_NAME} – Deinstall"
  resolve_existing_ct

  if ((!NON_INTERACTIVE)); then
    local hn
    hn=$(pct config "$CT_ID" 2>/dev/null | awk -F': ' '/^hostname:/ {print $2; exit}' || true)
    if ! ask_yes_no "Container ${CT_ID} (${hn:-$CT_HOSTNAME}) mit allen Hermes-Life-OS-Daten wirklich löschen?" n; then
      info "Abgebrochen – nichts gelöscht."
      return 0
    fi
  fi

  if pct status "$CT_ID" 2>/dev/null | grep -q running; then
    info "Stoppe Container ${CT_ID} ..."
    pct stop "$CT_ID" >/dev/null 2>&1 || true
    local i
    for ((i = 1; i <= 30; i++)); do
      pct status "$CT_ID" 2>/dev/null | grep -q stopped && break
      sleep 1
    done
  fi
  pct destroy "$CT_ID" --purge
  ok "Container ${CT_ID} wurde gelöscht (inkl. Hermes-Life-OS-Daten unter /var/lib/hermes-life-os)."
  info "Hinweis: Heruntergeladene Templates im Storage bleiben erhalten."
}

# ── Status ──────────────────────────────────────────────────────────────────
do_status() {
  CURRENT_STAGE="Status"
  resolve_existing_ct

  local st cfg hn cores mem rootfs disk ip svc svc_web svc_dash ver port url
  st=$(pct status "$CT_ID" 2>/dev/null | awk '{print $2}' || true)
  cfg=$(pct config "$CT_ID" 2>/dev/null || true)
  hn=$(printf '%s\n' "$cfg" | awk -F': ' '/^hostname:/ {print $2; exit}')
  cores=$(printf '%s\n' "$cfg" | awk -F': ' '/^cores:/ {print $2; exit}')
  mem=$(printf '%s\n' "$cfg" | awk -F': ' '/^memory:/ {print $2; exit}')
  rootfs=$(printf '%s\n' "$cfg" | awk -F': ' '/^rootfs:/ {print $2; exit}')
  disk=$(printf '%s' "$rootfs" | sed -nE 's/.*size=([0-9.]+)G.*/\1/p')
  [[ -n "$hn" ]] || hn="$CT_HOSTNAME"

  printf 'Status %s – Installer v%s\n' "$APP_NAME" "$INSTALLER_VERSION"
  printf '  Container : %s (%s) – %s\n' "$CT_ID" "${hn}" "${st:-unbekannt}"
  printf '  Ressourcen : %s vCPU, %s MB RAM, %s GB Disk\n' "${cores:-?}" "${mem:-?}" "${disk:-?}"

  if [[ "$st" != "running" ]]; then
    printf '  Service   : (Container gestoppt)\n'
    printf '  Start     : pct start %s\n' "$CT_ID"
    return 0
  fi

  ip=$(pct exec "$CT_ID" -- ip -4 -o addr show dev eth0 2>/dev/null \
    | awk '{print $4}' | cut -d/ -f1 | head -n1 || true)
  CT_IP_ADDR="$ip"
  detect_effective_port
  detect_provider_state
  svc_web=$(pct exec "$CT_ID" -- systemctl is-active hermes-life-os-web.service 2>/dev/null | head -n1 || true)
  svc_dash=$(pct exec "$CT_ID" -- systemctl is-active hermes-life-os-dashboard.service 2>/dev/null | head -n1 || true)
  if [[ "$svc_web" == "active" && "$svc_dash" == "active" ]]; then
    svc="active (web + dashboard)"
  else
    svc="web=${svc_web:-unbekannt}, dashboard=${svc_dash:-unbekannt}"
  fi
  ver=$(pct exec "$CT_ID" -- /usr/local/bin/hermes-life-os --version 2>/dev/null | head -n1 || true)
  port="$EFFECTIVE_PORT"
  url="http://${ip}:${port}"

  printf '  IP        : %s\n' "${ip:-unbekannt}"
  printf '  Service   : %s\n' "${svc:-unbekannt}"
  printf '  Version   : %s\n' "${ver:-unbekannt}"
  printf '  Provider  : %s\n' "${EFFECTIVE_PROVIDER_NOTE:-nicht konfiguriert}"
  printf '  URL       : %s\n' "$url"
  printf '  Daten     : /var/lib/hermes-life-os/.hermes/life-os\n'
  printf '  Konfig    : /etc/hermes-life-os/hermes-life-os.env\n'
  printf '  Update    : %s --update --id %s\n' "$ONE_LINER" "$CT_ID"
  printf '  Logs      : pct exec %s -- journalctl -u hermes-life-os-dashboard -f\n' "$CT_ID"
  return 0
}

# ── Hauptablauf ─────────────────────────────────────────────────────────────
main() {
  parse_args "$@"
  require_root
  TMP_DIR=$(mktemp -d)

  if [[ "$UPDATE" == true ]]; then
    do_update
  elif [[ "$UNINSTALL" == true ]]; then
    do_uninstall
  elif [[ "$STATUS_CHECK" == true ]]; then
    do_status
  else
    do_install
  fi
}

main "$@"
