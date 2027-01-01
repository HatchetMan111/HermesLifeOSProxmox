#!/usr/bin/env bash
# =============================================================================
#  🧪 HermesLifeOS-Proxmox – Mock-Harness
#  Testet install/hermes-life-os.sh End-to-End gegen gemockte Proxmox-Umgebung:
#   - `unshare -rm` mappt den Harness-User auf root (EUID-Prüfung des Scripts)
#   - pct/pveam/pvesm/pvesh/qm/curl/... als Mocks
#   - Inner-Script läuft im Mock-Root: apt/pip/venv/systemctl sind Mocks,
#     Python-Patch, env-Datei, systemd-Unit, Wrapper und Symlinks entstehen ECHT
#     (nur Pfade /opt, /etc, /var/lib, /usr/local/bin, /root sind umgeschrieben)
#  Usage: bash harness/run.sh [-v]   (Exit 0 = alle Cases grün)
# =============================================================================
set -u
SCRIPT="/home/phil/Proxmox-Scripts/HermesLifeOS-Proxmox/install/hermes-life-os.sh"
[[ -f "$SCRIPT" ]] || { echo "✘ Installer nicht gefunden: $SCRIPT"; exit 1; }
REPO="$(cd "$(dirname "$SCRIPT")/.." && pwd)"
[[ -f "$REPO/dashboard/server.py" ]] || { echo "✘ Dashboard-Backend fehlt: $REPO/dashboard/server.py"; exit 1; }

MK=$(mktemp -d /tmp/hlo-harness.XXXXXX)
KEEP="${HARNESS_KEEP:-0}"
trap 'if [[ "$KEEP" == "1" ]]; then echo "(Behalten: $MK)"; else rm -rf "$MK"; fi' EXIT
HS="$MK/state"
HOSTBIN="$MK/bin-host"
INNERBIN="$MK/bin-inner"
CASES="$MK/cases"
mkdir -p "$HS" "$HOSTBIN" "$INNERBIN" "$CASES" "$MK/etc" "$MK/var/log" "$MK/root" "$MK/tmp" \
         "$MK/usr/local/bin" "$MK/var/lib" "$MK/opt"
FIXTURE="$MK/fixture"
mkdir -p "$FIXTURE/dashboard"
cp "$REPO"/dashboard/*.py "$FIXTURE/dashboard/"
cp -r "$REPO/dashboard/public" "$FIXTURE/dashboard/public"

CT_IP="10.120.5.42"
MOCK_VERSION="1.64.0"

PASSED=0; FAILED=0; CUR_NAME=""; CUR_DIR=""

pass() { PASSED=$((PASSED+1)); echo "  ✔ $CUR_NAME – $1"; }
fail() { FAILED=$((FAILED+1)); echo "  ✘ $CUR_NAME – $1"; [[ -n "${2:-}" ]] && echo "      ↳ $2"; }
t()    { CUR_NAME="$1"; CUR_DIR=$(mktemp -d "$CASES/case.XXXXXX"); }

assert_exit() {
    local want="$1" got="$2"
    if [[ "$got" == "$want" ]]; then pass "exit=$got (erwartet $want)"
    else fail "exit=$got, erwartet $want"; fi
}
assert_out() {
    if /bin/grep -qF -- "$1" "$CUR_DIR/out.log" 2>/dev/null; then pass "Ausgabe enthält: $1"
    else fail "Ausgabe enthält NICHT: $1"; fi
}
assert_oregex() {
    if /bin/grep -qE -- "$1" "$CUR_DIR/out.log" 2>/dev/null; then pass "Ausgabe matcht: $1"
    else fail "Ausgabe matcht NICHT: $1"; fi
}
assert_no_out() {
    if /bin/grep -qF -- "$1" "$CUR_DIR/out.log" 2>/dev/null; then fail "Ausgabe enthält (sollte nicht): $1"
    else pass "Ausgabe enthält nicht: $1"; fi
}
assert_file() {
    if [[ -f "$1" ]]; then pass "Datei: ${1#"$MK"}"
    else fail "Datei fehlt: ${1#"$MK"}"; fi
}
assert_no_file() {
    if [[ -e "$1" || -L "$1" ]]; then fail "Datei existiert (sollte nicht): ${1#"$MK"}"
    else pass "Datei existiert nicht: ${1#"$MK"}"; fi
}
assert_link() {
    if [[ -L "$1" ]]; then pass "Symlink: ${1#"$MK"}"
    else fail "Symlink fehlt: ${1#"$MK"}"; fi
}
assert_perm() {
    local got
    got=$(stat -c '%a' "$1" 2>/dev/null || true)
    if [[ "$got" == "$2" ]]; then pass "Rechte ${2}: ${1#"$MK"}"
    else fail "Rechte ${got:-?}, erwartet ${2}: ${1#"$MK"}"; fi
}
assert_fcontains() {
    if [[ -f "$1" ]] && /bin/grep -qF -- "$2" "$1"; then pass "$(basename "$1") enthält: $2"
    else fail "$(basename "$1") enthält NICHT: $2"; fi
}
assert_fregex() {
    if [[ -f "$1" ]] && /bin/grep -qE -- "$2" "$1"; then pass "$(basename "$1") matcht: $2"
    else fail "$(basename "$1") matcht NICHT: $2"; fi
}
assert_no_fcontains() {
    if [[ -f "$1" ]] && /bin/grep -qF -- "$2" "$1"; then fail "$(basename "$1") enthält (sollte nicht): $2"
    else pass "$(basename "$1") enthält nicht: $2"; fi
}
assert_fcount() { # file needle count
    local got
    got=$(/bin/grep -cF -- "$2" "$1" 2>/dev/null || true)
    if [[ "$got" == "$3" ]]; then pass "$(basename "$1"): '$2' × $got"
    else fail "$(basename "$1"): '$2' × ${got:-0}, erwartet $3"; fi
}
assert_calls() { # COUNT needle in $HS/calls.log
    local want="$1" needle="$2" got
    got=$(/bin/grep -cF -- "$needle" "$HS/calls.log" 2>/dev/null || true)
    if [[ "$got" -ge "$want" ]]; then pass "Calls ≥$want: $needle (ist $got)"
    else fail "Calls <$want: $needle (ist $got)"; fi
}
assert_no_calls() {
    local needle="$1" got
    got=$(/bin/grep -cF -- "$needle" "$HS/calls.log" 2>/dev/null || true)
    if [[ "$got" -eq 0 ]]; then pass "Keine Calls: $needle"
    else fail "Calls vorhanden (sollte 0): $needle (ist $got)"; fi
}

# ── Echte Binaries in die Fakebins verlinken ────────────────────────────────
realbin() { env -i /bin/sh -c "command -v $1" || { echo "✘ real binary fehlt: $1"; exit 1; }; }
link_real() {
    local dest="$1"; shift
    local b
    for b in "$@"; do ln -sf "$(realbin "$b")" "$dest/$b"; done
}
link_real "$HOSTBIN" bash sh env awk sed grep cut head tail tr od mktemp tee openssl \
    seq cat mv cp rm mkdir chmod dirname basename sort uniq readlink date printf ls touch \
    stat id hostname sha256sum install wc python3
link_real "$INNERBIN" bash sh env awk sed grep cut head tail tr od seq cat mv cp rm \
    mkdir chmod dirname basename sort uniq printf ls touch readlink stat openssl wc ln \
    base64 sha256sum install mktemp

# Host-Mocks
ln -sf "$MK/mock-pct"    "$HOSTBIN/pct"
ln -sf "$MK/mock-pveam"  "$HOSTBIN/pveam"
ln -sf "$MK/mock-pvesm"  "$HOSTBIN/pvesm"
ln -sf "$MK/mock-pvesh"  "$HOSTBIN/pvesh"
ln -sf "$MK/mock-qm"     "$HOSTBIN/qm"
ln -sf "$MK/mock-curl"   "$HOSTBIN/curl"
ln -sf "$MK/mock-uname"  "$HOSTBIN/uname"
ln -sf "$MK/mock-sleep"  "$HOSTBIN/sleep"

# Inner-Mocks
ln -sf "$MK/mock-aptget"     "$INNERBIN/apt-get"
ln -sf "$MK/mock-systemctl"  "$INNERBIN/systemctl"
ln -sf "$MK/mock-journalctl" "$INNERBIN/journalctl"
ln -sf "$MK/mock-ip"         "$INNERBIN/ip"
ln -sf "$MK/mock-getent"     "$INNERBIN/getent"
ln -sf "$MK/mock-uname"      "$INNERBIN/uname"
ln -sf "$MK/mock-sleep"      "$INNERBIN/sleep"
ln -sf "$MK/mock-id"         "$INNERBIN/id"
ln -sf "$MK/mock-useradd"    "$INNERBIN/useradd"
ln -sf "$MK/mock-chown"      "$INNERBIN/chown"
ln -sf "$MK/mock-python3"    "$INNERBIN/python3"
ln -sf "$MK/mock-git"        "$INNERBIN/git"
ln -sf "$MK/mock-npm"        "$INNERBIN/npm"

# ══════════════════════════ Mock-Binaries ══════════════════════════════════
cat > "$MK/mock-sleep" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF

cat > "$MK/mock-uname" <<'EOF'
#!/usr/bin/env bash
set -u
HS="${HARNESS_STATE:?}"
arch=$(/bin/cat "$HS/host_arch" 2>/dev/null || echo "x86_64")
if [[ "${1:-}" == "-m" ]]; then echo "$arch"; else echo "Linux"; fi
exit 0
EOF

cat > "$MK/mock-pct" <<'EOF'
#!/usr/bin/env bash
set -u
HS="${HARNESS_STATE:?HARNESS_STATE fehlt}"
MK="$(dirname "$HS")"
echo "pct $*" >> "$HS/calls.log"
cmd="${1:-}"; id="${2:-}"
if [[ $# -gt 0 ]]; then shift; fi
if [[ $# -gt 0 ]]; then shift; fi

rewrite_path() {
    local a="$1"
    a="${a//\/tmp\//$MK/tmp/}"
    a="${a//\/opt\//$MK/opt/}"
    a="${a//\/etc\//$MK/etc/}"
    a="${a//\/var\/lib\//$MK/var/lib/}"
    a="${a//\/var\/log\//$MK/var/log/}"
    a="${a//\/usr\/local\/bin\//$MK/usr/local/bin/}"
    a="${a//\/root\//$MK/root/}"
    printf '%s' "$a"
}

case "$cmd" in
    list)
        printf 'VMID       Status     Lock Name\n'
        [[ -s "$HS/ct_list" ]] && cat "$HS/ct_list"
        exit 0 ;;
    status)
        f="$HS/ct_${id}.status"
        [[ -f "$f" ]] || exit 2
        echo "status: $(cat "$f")"; exit 0 ;;
    create)
        if [[ -f "$HS/create_fail" ]]; then echo "mock: create fehlgeschlagen" >&2; exit 255; fi
        tmpl="$1"; shift
        tmpl_base="${tmpl##*/}"
        if [[ ! -f "$HS/templates/$tmpl_base" ]]; then
            echo "mock: Template $tmpl nicht vorhanden" >&2; exit 2
        fi
        { echo "TEMPLATE=$tmpl"; echo "ARGS=$*"; } > "$HS/ct_${id}.create"
        hostname="ct-$id"
        prev=""
        for a in "$@"; do
            if [[ "$prev" == "--hostname" ]]; then hostname="$a"; fi
            prev="$a"
        done
        echo "$id running $hostname" >> "$HS/ct_list"
        echo "running" > "$HS/ct_${id}.status"
        echo "$hostname" > "$HS/ct_${id}.hostname"
        exit 0 ;;
    start)
        [[ -f "$HS/ct_${id}.status" ]] || { echo "mock: CT $id unbekannt" >&2; exit 2; }
        echo "running" > "$HS/ct_${id}.status"
        /bin/sed -i "s|^$id .*|$id running $(cat "$HS/ct_${id}.hostname" 2>/dev/null || echo ct-$id)|" "$HS/ct_list"
        exit 0 ;;
    stop)
        [[ -f "$HS/ct_${id}.status" ]] || { echo "mock: CT $id unbekannt" >&2; exit 2; }
        echo "stopped" > "$HS/ct_${id}.status"
        /bin/sed -i "s|^$id .*|$id stopped $(cat "$HS/ct_${id}.hostname" 2>/dev/null || echo ct-$id)|" "$HS/ct_list"
        exit 0 ;;
    destroy)
        /bin/sed -i "/^$id /d" "$HS/ct_list"
        rm -f "$HS/ct_${id}".status "$HS/ct_${id}".create "$HS/ct_${id}".hostname
        exit 0 ;;
    config)
        [[ -f "$HS/ct_${id}.create" ]] || exit 2
        args=$(/bin/sed -n 's/^ARGS=//p' "$HS/ct_${id}.create")
        hn=$(cat "$HS/ct_${id}.hostname" 2>/dev/null || echo ct-$id)
        get_opt() {
            local key=$1 prev=""
            for a in $args; do
                if [[ "$prev" == "$key" ]]; then printf '%s' "$a"; return; fi
                prev="$a"
            done
        }
        cores=$(get_opt --cores); mem=$(get_opt --memory); swap=$(get_opt --swap)
        rootfs_arg=$(get_opt --rootfs); onboot=$(get_opt --onboot)
        unpriv=$(get_opt --unprivileged); features=$(get_opt --features)
        net0=$(get_opt --net0)
        echo "hostname: $hn"
        echo "cores: ${cores:-1}"
        echo "memory: ${mem:-1024}"
        echo "swap: ${swap:-0}"
        echo "rootfs: ${rootfs_arg%%:*}:vm-${id}-disk-0,size=${rootfs_arg##*:}G"
        echo "net0: ${net0:-}"
        echo "unprivileged: ${unpriv:-1}"
        echo "features: ${features:-}"
        echo "onboot: ${onboot:-0}"
        exit 0 ;;
    push)
        src="$1"; dst="$2"
        dst2=$(rewrite_path "$dst")
        mkdir -p "$(dirname "$dst2")"
        /bin/sed -e "s|/tmp/|$MK/tmp/|g" \
                 -e "s|/opt/|$MK/opt/|g" \
                 -e "s|/etc/|$MK/etc/|g" \
                 -e "s|/var/lib/|$MK/var/lib/|g" \
                 -e "s|/var/log/|$MK/var/log/|g" \
                 -e "s|/usr/local/bin/|$MK/usr/local/bin/|g" \
                 -e "s|/root/|$MK/root/|g" "$src" > "$dst2"
        exit 0 ;;
    exec)
        [[ "${1:-}" == "--" ]] && shift
        envs=()
        if [[ "${1:-}" == "env" ]]; then
            shift
            while [[ "${1:-}" == *=* && "${1:-}" != -* ]]; do envs+=("$1"); shift; done
        fi
        if [[ "$(cat "$HS/ct_${id}.status" 2>/dev/null)" != "running" ]]; then
            echo "mock: CT $id läuft nicht" >&2
            echo "pct exec $id (ABGELEHNT – CT gestoppt)" >> "$HS/calls.log"
            exit 255
        fi
        if [[ -f "$HS/exec_fail" ]]; then
            echo "mock: exec erzwingt Fehler" >&2
            exit 255
        fi
        INNERBIN="$MK/bin-inner"
        newargs=()
        for a in "$@"; do newargs+=("$(rewrite_path "$a")"); done
        newenvs=()
        for a in ${envs[@]+"${envs[@]}"}; do newenvs+=("$a"); done
        exec env -i PATH="$INNERBIN" HARNESS_STATE="$HS" MKROOT="$MK" \
            HOME=/root TERM=dumb LANG=C.UTF-8 \
            ${newenvs[@]+"${newenvs[@]}"} "${newargs[@]}"
        ;;
    enter|rollback|clone|resume|suspend|reboot|snapshot|delvolume|mount|resize|move|reindex|set)
        exit 0 ;;
    *)
        echo "mock-pct: unbekannter Befehl $cmd" >&2; exit 1 ;;
esac
EOF

cat > "$MK/mock-pveam" <<'EOF'
#!/usr/bin/env bash
set -u
HS="${HARNESS_STATE:?}"
echo "pveam $*" >> "$HS/calls.log"
sub="${1:-}"; shift || true
case "$sub" in
    available)
        if [[ -f "$HS/no_template" ]]; then exit 0; fi
        echo "system          debian-12-standard_12.12-1_amd64.tar.zst  123456789"
        echo "system          debian-13-standard_13.6-1_amd64.tar.zst  123456789"
        echo "system          debian-13-standard_13.6-1_arm64.tar.zst  123456789"
        exit 0 ;;
    download)
        tpl="${2:-}"
        mkdir -p "$HS/templates"
        touch "$HS/templates/$(basename "$tpl")"
        exit 0 ;;
    list)
        for f in "$HS"/templates/*; do
            [[ -e "$f" ]] && echo "local:vztmpl/$(basename "$f") 100.00MB"
        done
        exit 0 ;;
    update) exit 0 ;;
esac
exit 0
EOF

cat > "$MK/mock-pvesm" <<'EOF'
#!/usr/bin/env bash
set -u
HS="${HARNESS_STATE:?}"
echo "pvesm $*" >> "$HS/calls.log"
if [[ "$*" == *"rootdir"* ]]; then
    printf 'Name Type Status Total (KiB) Used (KiB) Available (KiB) %%\n'
    mode=$(cat "$HS/pvesm_mode" 2>/dev/null || echo default)
    case "$mode" in
        default)
            echo "local-lvm lvmthin active 524288000 104857600 419430400 20.00"
            echo "local dir active 104857600 20971520 83886080 20.00"
            ;;
        tight)
            # wie ProxSmartHome 2026-12-21: Thin-Pool 79 % belegt (Reserve-Regel greift), local mit 13,4 GB frei
            echo "local-lvm lvmthin active 165195776 131033289 34162486 79.32"
            echo "local dir active 71126168 57065448 14059720 19.77"
            ;;
        nothin)
            echo "local dir active 104857600 20971520 83886080 20.00"
            ;;
        none)
            echo "local-lvm lvmthin active 165195776 131033289 34162486 79.32"
            echo "local dir active 71126168 69120000 2097152 97.00"
            ;;
        empty)
            : ;;
    esac
fi
exit 0
EOF

cat > "$MK/mock-pvesh" <<'EOF'
#!/usr/bin/env bash
set -u
HS="${HARNESS_STATE:?}"
echo "pvesh $*" >> "$HS/calls.log"
if [[ "$*" == *"/cluster/nextid"* ]]; then
    cat "$HS/nextid" 2>/dev/null || echo "200"
    exit 0
fi
exit 0
EOF

cat > "$MK/mock-qm" <<'EOF'
#!/usr/bin/env bash
exit 2
EOF

cat > "$MK/mock-curl" <<'EOF'
#!/usr/bin/env bash
set -u
HS="${HARNESS_STATE:?}"
url=""; outfile=""; prev=""
for a in "$@"; do
    if [[ "$prev" == "-o" ]]; then outfile="$a"; fi
    case "$a" in http://*|https://*) url="$a" ;; esac
    prev="$a"
done
echo "curl $*" >> "$HS/calls.log" 2>/dev/null || true

if [[ -n "${MKROOT:-}" ]]; then
    echo "mock"; exit 0
fi

case "$url" in
    https://pypi.org/pypi/hermes-life-os/json)
        [[ -f "$HS/pypi_fail" ]] && exit 22
        echo "{\"info\":{\"version\":\"$(cat "$HS/pypi_version" 2>/dev/null || echo "$MOCK_VERSION")\"}}"
        exit 0 ;;
    *"/api/dashboard-data"*)
        [[ -f "$HS/host_curl_fail" || -f "$HS/host_api_fail" ]] && exit 7
        echo '{"entry_count":0}'
        exit 0 ;;
    *"/api/healthz"*)
        [[ -f "$HS/host_curl_fail" || -f "$HS/host_health_fail" ]] && exit 7
        echo '{"status":"ok"}'
        exit 0 ;;
    *"/manifest.webmanifest"*)
        [[ -f "$HS/host_curl_fail" || -f "$HS/host_pwa_fail" ]] && exit 7
        echo '{"start_url":"/","display":"standalone","name":"Hermes Life OS"}'
        exit 0 ;;
    *"/sw.js"*)
        [[ -f "$HS/host_curl_fail" || -f "$HS/host_pwa_fail" ]] && exit 7
        echo "self.addEventListener('fetch', () => {});"
        exit 0 ;;
    http://*|https://*)
        [[ -f "$HS/host_curl_fail" ]] && exit 7
        echo "200"; exit 0 ;;
    *)
        echo "mock"; exit 0 ;;
esac
EOF

cat > "$MK/mock-aptget" <<'EOF'
#!/usr/bin/env bash
set -u
HS="${HARNESS_STATE:?}"
echo "apt-get $*" >> "$HS/calls.log"
exit 0
EOF

cat > "$MK/mock-systemctl" <<'EOF'
#!/usr/bin/env bash
set -u
HS="${HARNESS_STATE:?}"
MK="$(dirname "$HS")"
echo "systemctl $*" >> "$HS/calls.log"
sub="${1:-}"; shift || true
svc=""; quiet=0
for a in "$@"; do
    case "$a" in
        hermes-life-os-web.service|hermes-life-os-web) svc="hermes-life-os-web" ;;
        hermes-life-os-dashboard.service|hermes-life-os-dashboard) svc="hermes-life-os-dashboard" ;;
        --quiet|-q) quiet=1 ;;
    esac
done
case "$sub" in
    daemon-reload) exit 0 ;;
    enable) exit 0 ;;
    restart|start)
        if [[ -n "$svc" ]]; then
            [[ -f "$MK/etc/systemd/system/${svc}.service" ]] || { echo "mock: ${svc}.service fehlt" >&2; exit 1; }
            if [[ "$svc" == "hermes-life-os-web" && -f "$HS/fail_service" ]]; then
                echo "mock: Start fehlgeschlagen" >&2; exit 1
            fi
            if [[ "$svc" == "hermes-life-os-dashboard" && -f "$HS/fail_dashboard" ]]; then
                echo "mock: Dashboard-Start fehlgeschlagen" >&2; exit 1
            fi
            touch "$HS/svc_${svc}_active"
        fi
        exit 0 ;;
    stop)
        [[ -n "$svc" ]] && rm -f "$HS/svc_${svc}_active"
        exit 0 ;;
    is-active)
        if [[ -n "$svc" && -f "$HS/svc_${svc}_active" ]]; then
            if [[ "$svc" == "hermes-life-os-dashboard" && -f "$HS/inactive_dashboard" ]]; then
                [[ $quiet -eq 0 ]] && echo inactive
                exit 3
            fi
            [[ $quiet -eq 0 ]] && echo active
            exit 0
        fi
        [[ $quiet -eq 0 ]] && echo inactive
        exit 3 ;;
    status) echo "● ${svc:-hermes-life-os-web}.service - Hermes Life OS (mock)"; exit 0 ;;
    *) exit 0 ;;
esac
EOF

cat > "$MK/mock-journalctl" <<'EOF'
#!/usr/bin/env bash
set -u
HS="${HARNESS_STATE:?}"
echo "journalctl $*" >> "$HS/calls.log"
echo "-- mock journal: keine Fehler --"
exit 0
EOF

cat > "$MK/mock-ip" <<'EOF'
#!/usr/bin/env bash
set -u
HS="${HARNESS_STATE:?}"
if [[ -f "$HS/no_ip" ]]; then exit 0; fi
IP=$(cat "$HS/ct_ip" 2>/dev/null || echo "10.120.5.42")
if [[ "$*" == *"-o"* ]]; then
    printf '2: eth0    inet %s/24 scope global eth0\\       valid_lft forever preferred_lft forever\n' "$IP"
else
    printf '2: eth0: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc fq state UP group default qlen 1000\n'
    printf '    inet %s/24 scope global eth0\n' "$IP"
    printf '       valid_lft forever preferred_lft forever\n'
fi
exit 0
EOF

cat > "$MK/mock-getent" <<'EOF'
#!/usr/bin/env bash
set -u
HS="${HARNESS_STATE:?}"
[[ -f "$HS/dns_fail" ]] && exit 2
exit 0
EOF

cat > "$MK/mock-id" <<'EOF'
#!/usr/bin/env bash
set -u
HS="${HARNESS_STATE:?}"
if [[ "${1:-}" == "-u" ]]; then
    if [[ -f "$HS/user_created" ]]; then echo 999; exit 0; fi
    exit 1
fi
/usr/bin/id "$@"
EOF

cat > "$MK/mock-useradd" <<'EOF'
#!/usr/bin/env bash
set -u
HS="${HARNESS_STATE:?}"
echo "useradd $*" >> "$HS/calls.log"
touch "$HS/user_created"
exit 0
EOF

cat > "$MK/mock-chown" <<'EOF'
#!/usr/bin/env bash
set -u
HS="${HARNESS_STATE:?}"
echo "chown $*" >> "$HS/calls.log"
exit 0
EOF

cat > "$MK/mock-python3" <<'EOF'
#!/usr/bin/env bash
set -u
HS="${HARNESS_STATE:?}"
if [[ "${1:-}" == "-m" && "${2:-}" == "venv" ]]; then
    target="${3:?}"
    mkdir -p "$target/bin"
    cat > "$target/bin/python" <<'PY'
#!/usr/bin/env bash
exit 0
PY
    chmod +x "$target/bin/python"
    cat > "$target/bin/pip" <<'PIP'
#!/usr/bin/env bash
set -u
HS="${HARNESS_STATE:?}"
echo "pip $*" >> "$HS/calls.log"
printf '%s\n' "$*" >> "$HS/pip_calls.log"
bindir="$(cd "$(dirname "$0")" && pwd)"
venv="$(dirname "$bindir")"
sp="$venv/lib/python3.11/site-packages/hermes_life_os"
mkdir -p "$sp"
cat > "$sp/web_dashboard.py" <<'PYEOF'
_INDEX_HTML = """<!DOCTYPE html>
<html><head><style>
  body { color: #fff; }
</style></head><body><select id="days"></select></body></html>"""
PYEOF
for name in hermes-life-os hermes-life-os-web hermes-life-os-tool hermes-life-os-scheduler; do
  cat > "$bindir/$name" <<STUB
#!/usr/bin/env bash
if [[ "\${1:-}" == "--version" ]]; then echo "hermes-life-os 1.64.0"; else echo "$name stub"; fi
STUB
  chmod +x "$bindir/$name"
done
exit 0
PIP
    chmod +x "$target/bin/pip"
    echo "python3 -m venv $target" >> "$HS/calls.log"
    exit 0
fi
exec /usr/bin/python3 "$@"
EOF

cat > "$MK/mock-git" <<'EOF'
#!/usr/bin/env bash
set -u
HS="${HARNESS_STATE:?}"
MK="$(dirname "$HS")"
echo "git $*" >> "$HS/calls.log"
dir=""; prev=""
for a in "$@"; do
    if [[ "$prev" == "-C" ]]; then dir="$a"; fi
    prev="$a"
done
if [[ -n "$dir" ]]; then
    # fetch/reset im vorhandenen Checkout: Fixture-Inhalt aktualisieren
    mkdir -p "$dir/.git" "$dir/dashboard"
    cp -r "$MK/fixture/dashboard/." "$dir/dashboard/"
    exit 0
fi
case " $* " in
    *" clone "*)
        target="${@: -1}"
        rm -rf "$target"
        mkdir -p "$target/.git" "$target/dashboard"
        cp -r "$MK/fixture/dashboard/." "$target/dashboard/"
        exit 0 ;;
esac
exit 0
EOF

cat > "$MK/mock-npm" <<'EOF'
#!/usr/bin/env bash
set -u
HS="${HARNESS_STATE:?}"
echo "npm $*" >> "$HS/calls.log"
case "${1:-}" in
    ci)
        mkdir -p node_modules
        exit 0 ;;
    run)
        if [[ "${2:-}" == "build" ]]; then
            mkdir -p dist/assets
            printf '<!DOCTYPE html><html lang="de"><head><title>Hermes Life OS</title></head><body><div id="root"></div><script type="module" src="/assets/index-mock.js"></script></body></html>\n' > dist/index.html
            printf 'console.log("mock");\n' > dist/assets/index-mock.js
            printf '<svg xmlns="http://www.w3.org/2000/svg"></svg>\n' > dist/favicon.svg
            cp -r public/. dist/ 2>/dev/null || true
        fi
        exit 0 ;;
esac
exit 0
EOF

chmod +x "$MK"/mock-* 2>/dev/null

# ── Zustands-Helfer ─────────────────────────────────────────────────────────
reset_state() {
    rm -rf "$HS" "${MK:?}/etc" "${MK:?}/var" "${MK:?}/usr" "${MK:?}/root" "${MK:?}/tmp" "${MK:?}/opt"
    mkdir -p "$HS" "$HS/templates" "$MK/etc/systemd/system" "$MK/var/log" \
             "$MK/root" "$MK/tmp" "$MK/usr/local/bin" "$MK/var/lib" "$MK/opt"
    echo "$CT_IP" > "$HS/ct_ip"
    : > "$HS/ct_list"
    echo "x86_64" > "$HS/host_arch"
    echo "$MOCK_VERSION" > "$HS/pypi_version"
    echo "200" > "$HS/nextid"
    echo "default" > "$HS/pvesm_mode"
    rm -f "$HS/user_created" "$HS/pip_calls.log"
    rm -f "$HS"/svc_*_active
}

ENV_PATH="$MK/etc/hermes-life-os/hermes-life-os.env"
UNIT_PATH="$MK/etc/systemd/system/hermes-life-os-web.service"
DASHBOARD_UNIT_PATH="$MK/etc/systemd/system/hermes-life-os-dashboard.service"
DATA_PATH="$MK/var/lib/hermes-life-os"
APP_PATH="$MK/opt/hermes-life-os"
DASHBOARD_DIR_PATH="$APP_PATH/dashboard"
VENV_PATH="$APP_PATH/.venv"
SHELL_PATH="$MK/usr/local/bin/hermes-life-os-shell"
CLI_PATH="$MK/usr/local/bin/hermes-life-os"
DASH_PATH="$VENV_PATH/lib/python3.11/site-packages/hermes_life_os/web_dashboard.py"

seed_ct() { # laufender CT mit bestehender Hermes-Life-OS-Installation
    reset_state
    echo "200 running hermes-life-os" > "$HS/ct_list"
    echo "running" > "$HS/ct_200.status"
    echo "hermes-life-os" > "$HS/ct_200.hostname"
    cat > "$HS/ct_200.create" <<'EOF'
TEMPLATE=local:vztmpl/debian-12-standard_12.12-1_amd64.tar.zst
ARGS=--hostname hermes-life-os --cores 1 --memory 1024 --swap 512 --rootfs local-lvm:4 --net0 name=eth0,bridge=vmbr0,ip=dhcp --unprivileged 1 --features nesting=1,keyctl=1 --onboot 1 --start 1 --description Hermes
EOF
    mkdir -p "$MK/etc/hermes-life-os" "$MK/etc/systemd/system" "$DATA_PATH/.hermes/life-os" \
             "$MK/usr/local/bin" "$VENV_PATH/bin" "$(dirname "$DASH_PATH")" "$MK/root" \
             "$DASHBOARD_DIR_PATH/dist" "$APP_PATH/ui-src/.git" "$APP_PATH/ui-src/dashboard"
    touch "$HS/user_created" "$HS/svc_hermes-life-os-web_active" "$HS/svc_hermes-life-os-dashboard_active" \
          "$HS/templates/debian-12-standard_12.12-1_amd64.tar.zst"
    cp "$FIXTURE/dashboard/server.py" "$DASHBOARD_DIR_PATH/server.py"
    printf '<!DOCTYPE html><html><body>seed</body></html>\n' > "$DASHBOARD_DIR_PATH/dist/index.html"
    cat > "$ENV_PATH" <<EOF
# Hermes Life OS – Seed
HOME=$DATA_PATH
LIFE_OS_PROVIDER=openrouter
OPENROUTER_API_KEY=seedkey1234567890
HERMES_LIFE_OS_PORT=8080
EOF
    chmod 600 "$ENV_PATH"
    cat > "$UNIT_PATH" <<EOF
[Unit]
Description=Hermes Life OS Upstream Dashboard (seed)

[Service]
ExecStart=$VENV_PATH/bin/hermes-life-os-web --host 127.0.0.1 --port 18090
EOF
    cat > "$DASHBOARD_UNIT_PATH" <<EOF
[Unit]
Description=Hermes Life OS Modern Dashboard (seed)

[Service]
ExecStart=$VENV_PATH/bin/python $DASHBOARD_DIR_PATH/server.py --host 0.0.0.0 --port 8080 --upstream http://127.0.0.1:18090
EOF
    cat > "$CLI_PATH" <<'EOF'
#!/usr/bin/env bash
echo "hermes-life-os 1.64.0"
EOF
    chmod 755 "$CLI_PATH"
    cat > "$DASH_PATH" <<'EOF'
_INDEX_HTML = """<html><head><style>
  body { color: #fff; }
</style></head><body><select id="days"></select></body></html>"""
EOF
}

# ── Runner ──────────────────────────────────────────────────────────────────
run_installer() {
    ( unshare -rm env -i PATH="$HOSTBIN:/usr/sbin:/usr/bin:/sbin:/bin" \
        HARNESS_STATE="$HS" HOME=/root TERM=dumb LANG=C.UTF-8 \
        bash "$SCRIPT" "$@" > "$CUR_DIR/out.log" 2>&1 )
    echo $?
}
run_installer_stdin() {
    local input="$1"; shift
    ( printf '%b' "$input" | unshare -rm env -i PATH="$HOSTBIN:/usr/sbin:/usr/bin:/sbin:/bin" \
        HARNESS_STATE="$HS" HOME=/root TERM=dumb LANG=C.UTF-8 \
        bash "$SCRIPT" "$@" > "$CUR_DIR/out.log" 2>&1 )
    echo $?
}
run_installer_env() { # extra KEY=VAL … -- args
    local -a envs=()
    while (($#)) && [[ "$1" != "--" ]]; do envs+=("$1"); shift; done
    [[ "${1:-}" == "--" ]] && shift
    ( unshare -rm env -i PATH="$HOSTBIN:/usr/sbin:/usr/bin:/sbin:/bin" \
        HARNESS_STATE="$HS" HOME=/root TERM=dumb LANG=C.UTF-8 \
        ${envs[@]+"${envs[@]}"} bash "$SCRIPT" "$@" > "$CUR_DIR/out.log" 2>&1 )
    echo $?
}
run_installer_bash_c() { # ECHTES bash -c-Muster: Option wird als $0 geliefert
    local arg="$1"
    ( unshare -rm env -i PATH="$HOSTBIN:/usr/sbin:/usr/bin:/sbin:/bin" \
        HARNESS_STATE="$HS" HOME=/root TERM=dumb LANG=C.UTF-8 \
        bash -c "$(cat "$SCRIPT")" "$arg" > "$CUR_DIR/out.log" 2>&1 )
    echo $?
}
run_installer_bash_c_args() { # ECHTES One-Liner-Muster: bash -c "$(…)" -- <args…>
    ( unshare -rm env -i PATH="$HOSTBIN:/usr/sbin:/usr/bin:/sbin:/bin" \
        HARNESS_STATE="$HS" HOME=/root TERM=dumb LANG=C.UTF-8 \
        bash -c "$(cat "$SCRIPT")" "$@" > "$CUR_DIR/out.log" 2>&1 )
    echo $?
}

echo "════════════════════════════════════════════════════════════"
echo " 🧪 HermesLifeOS-Proxmox Harness – $(date +%H:%M:%S)"
echo "════════════════════════════════════════════════════════════"

# ════════════════ A. Argumente & Validierung ════════════════
t "--help"
reset_state
ec=$(run_installer --help); assert_exit 0 "$ec"
assert_out "Hermes Life OS-Installer für Proxmox VE"
assert_out "--update"
assert_out "--uninstall"
assert_out "--status"
assert_out "--provider"
assert_out "--api-key"
assert_out "--ollama-host"
assert_out "--non-interactive"
assert_out "--yes"

t "Unbekannte Option"
reset_state
ec=$(run_installer --schnulli); assert_exit 1 "$ec"
assert_out "Unbekannte Option: --schnulli"

t "Option ohne Wert"
reset_state
ec=$(run_installer --id); assert_exit 1 "$ec"
assert_out "Option --id braucht einen Wert"

t "Ungültiger Port"
reset_state
ec=$(run_installer --non-interactive --port abc); assert_exit 1 "$ec"
assert_out "--port muss zwischen 1 und 65535"

t "Reservierter Port 18090 (internes Upstream-Dashboard)"
reset_state
ec=$(run_installer --non-interactive --port 18090); assert_exit 1 "$ec"
assert_out "--port 18090 ist für das interne Upstream-Dashboard reserviert"
assert_no_calls "pct create"

t "Ungültige CPU/RAM/Disk-Werte"
reset_state
ec=$(run_installer --non-interactive --cores 0); assert_exit 1 "$ec"
assert_out "--cores muss eine Zahl zwischen 1 und 64"
ec=$(run_installer --non-interactive --memory 64); assert_exit 1 "$ec"
assert_out "--memory muss zwischen 128 und 65536 MB"
ec=$(run_installer --non-interactive --rootfs 0); assert_exit 1 "$ec"
assert_out "--rootfs muss zwischen 1 und 1024 GB"

t "Ungültige Version / Provider / Keys"
reset_state
ec=$(run_installer --non-interactive --version foo); assert_exit 1 "$ec"
assert_out "--version 'foo' ungültig"
ec=$(run_installer --non-interactive --provider foo); assert_exit 1 "$ec"
assert_out "--provider 'foo' ungültig"
ec=$(run_installer --non-interactive --api-key sk-test); assert_exit 1 "$ec"
assert_out "--api-key erfordert --provider openai|anthropic|openrouter"
ec=$(run_installer --non-interactive --provider ollama --api-key sk-test); assert_exit 1 "$ec"
assert_out "--api-key erfordert --provider openai|anthropic|openrouter"
ec=$(run_installer --non-interactive --provider openai --api-key 'sk test'); assert_exit 1 "$ec"
assert_out "--api-key darf keine Leerzeichen"
ec=$(run_installer --non-interactive --ollama-host ftp://x); assert_exit 1 "$ec"
assert_out "--ollama-host 'ftp://x' muss mit http:// oder https:// beginnen"

t "Statische IP ohne Gateway / Gateway ohne IP / ungültige CIDR"
reset_state
ec=$(run_installer --non-interactive --ip 192.168.1.50/24); assert_exit 1 "$ec"
assert_out "--ip erfordert auch --gateway"
ec=$(run_installer --non-interactive --gateway 192.168.1.1); assert_exit 1 "$ec"
assert_out "--gateway wurde ohne --ip angegeben"
ec=$(run_installer --non-interactive --ip 999.1.1.1/24 --gateway 192.168.1.1); assert_exit 1 "$ec"
assert_out "keine gültige IPv4-CIDR"

t "Mehrere Aktionen"
reset_state
ec=$(run_installer --update --uninstall); assert_exit 1 "$ec"
assert_out "Bitte nur eine Aktion angeben"

# ════════════════ B. Install happy path ════════════════
t "Install (non-interactive)"
reset_state
ec=$(run_installer --non-interactive); assert_exit 0 "$ec"
assert_out "Aktuelle PyPI-Version: 1.64.0"
assert_out "Template: local:vztmpl/debian-12-standard_12.12-1_amd64.tar.zst"
assert_out "Container-IP: $CT_IP"
assert_out "Service hermes-life-os-web (intern) ist aktiv"
assert_out "Service hermes-life-os-dashboard ist aktiv"
assert_out "Dashboard antwortet (http://$CT_IP:8080/)"
assert_out "Dashboard-API liefert Daten (http://$CT_IP:8080/api/dashboard-data)"
assert_out "Health-Endpunkt antwortet (http://$CT_IP:8080/api/healthz)"
assert_out "PWA-Bausteine antworten (manifest.webmanifest + sw.js)"
assert_out "Container startet automatisch mit (onboot=1)"
assert_out "Hermes Life OS 1.64.0 ist bereit!"
assert_out "URL          : http://$CT_IP:8080"
assert_out "Container    : 200 (hermes-life-os) – running"
assert_out "Daten        : /var/lib/hermes-life-os/.hermes/life-os"
assert_out "Konfig       : /etc/hermes-life-os/hermes-life-os.env"
assert_out "Provider     : nicht konfiguriert"
assert_out "CLI/Chat     : pct exec 200 -- /usr/local/bin/hermes-life-os-shell -c 'hermes-life-os --mode chat'"
assert_oregex 'Root-PW      : [A-Za-z0-9]{12,}'
assert_out "Update       : bash -c"
assert_calls 1 "pveam download local debian-12-standard_12.12-1_amd64.tar.zst"
assert_calls 1 "pct create 200 local:vztmpl/debian-12-standard_12.12-1_amd64.tar.zst"
assert_fcontains "$HS/ct_200.create" "TEMPLATE=local:vztmpl/debian-12-standard_12.12-1_amd64.tar.zst"
assert_fcontains "$HS/ct_200.create" "--hostname hermes-life-os"
assert_fcontains "$HS/ct_200.create" "--cores 1"
assert_fcontains "$HS/ct_200.create" "--memory 1024"
assert_fcontains "$HS/ct_200.create" "--swap 512"
assert_fcontains "$HS/ct_200.create" "--rootfs local-lvm:4"
assert_fcontains "$HS/ct_200.create" "--net0 name=eth0,bridge=vmbr0,ip=dhcp"
assert_fcontains "$HS/ct_200.create" "--unprivileged 1"
assert_fcontains "$HS/ct_200.create" "--features nesting=1,keyctl=1"
if LC_ALL=C grep -q '[^ -~]' <<< "$(sed -n 's/^ARGS=//p' "$HS/ct_200.create")"; then
    fail "pct create ARGS enthalten Nicht-ASCII-Zeichen"
else
    pass "pct create ARGS sind ASCII-only"
fi
assert_fcontains "$HS/ct_200.create" "--onboot 1"
assert_fcontains "$HS/ct_200.create" "--start 1"
assert_fcontains "$HS/ct_200.create" "--password "
assert_calls 1 "apt-get install -y -qq --no-install-recommends ca-certificates curl git nodejs npm python3 python3-venv"
assert_calls 1 "useradd --system --user-group --home-dir $DATA_PATH --create-home --shell /usr/sbin/nologin hermes-life-os"
assert_calls 1 "pip install --quiet --disable-pip-version-check --upgrade hermes-life-os[web,encryption]==1.64.0"
assert_calls 1 "git clone --depth 1 --branch main https://github.com/HatchetMan111/HermesLifeOSProxmox $APP_PATH/ui-src"
assert_calls 1 "npm ci --no-audit --no-fund"
assert_calls 1 "npm run build"
assert_calls 1 "systemctl daemon-reload"
assert_calls 1 "systemctl enable hermes-life-os-web.service"
assert_calls 1 "systemctl enable hermes-life-os-dashboard.service"
assert_calls 1 "systemctl restart hermes-life-os-web.service"
assert_calls 1 "systemctl restart hermes-life-os-dashboard.service"
assert_file "$ENV_PATH"
assert_perm "$ENV_PATH" 600
assert_fcontains "$ENV_PATH" "# Hermes Life OS – Konfiguration"
assert_fcontains "$ENV_PATH" "HOME=$DATA_PATH"
assert_fcontains "$ENV_PATH" "HERMES_LIFE_OS_PORT=8080"
assert_fcontains "$ENV_PATH" "# LIFE_OS_PROVIDER=openrouter"
assert_file "$UNIT_PATH"
assert_fcontains "$UNIT_PATH" "User=hermes-life-os"
assert_fcontains "$UNIT_PATH" "Group=hermes-life-os"
assert_fcontains "$UNIT_PATH" "WorkingDirectory=$APP_PATH"
assert_fcontains "$UNIT_PATH" "Environment=HOME=$DATA_PATH"
assert_fcontains "$UNIT_PATH" "EnvironmentFile=-$ENV_PATH"
assert_fcontains "$UNIT_PATH" "ExecStart=$VENV_PATH/bin/hermes-life-os-web --host 127.0.0.1 --port 18090"
assert_fcontains "$UNIT_PATH" "Restart=always"
assert_fcontains "$UNIT_PATH" "ProtectSystem=strict"
assert_fcontains "$UNIT_PATH" "ProtectHome=true"
assert_fcontains "$UNIT_PATH" "ReadWritePaths=$DATA_PATH"
assert_fcontains "$UNIT_PATH" "WantedBy=multi-user.target"
assert_file "$DASHBOARD_UNIT_PATH"
assert_fcontains "$DASHBOARD_UNIT_PATH" "User=hermes-life-os"
assert_fcontains "$DASHBOARD_UNIT_PATH" "Group=hermes-life-os"
assert_fcontains "$DASHBOARD_UNIT_PATH" "WorkingDirectory=$DASHBOARD_DIR_PATH"
assert_fcontains "$DASHBOARD_UNIT_PATH" "Environment=HOME=$DATA_PATH"
assert_fcontains "$DASHBOARD_UNIT_PATH" "EnvironmentFile=-$ENV_PATH"
assert_fcontains "$DASHBOARD_UNIT_PATH" "After=network-online.target hermes-life-os-web.service"
assert_fcontains "$DASHBOARD_UNIT_PATH" "ExecStart=$VENV_PATH/bin/python $DASHBOARD_DIR_PATH/server.py --host 0.0.0.0 --port 8080 --upstream http://127.0.0.1:18090"
assert_fcontains "$DASHBOARD_UNIT_PATH" "Restart=always"
assert_fcontains "$DASHBOARD_UNIT_PATH" "ReadWritePaths=$DATA_PATH"
assert_file "$DASHBOARD_DIR_PATH/server.py"
assert_fcontains "$DASHBOARD_DIR_PATH/server.py" "/api/healthz"
assert_file "$DASHBOARD_DIR_PATH/lifeos_service.py"
assert_fcontains "$DASHBOARD_DIR_PATH/lifeos_service.py" "def log_entry"
assert_file "$DASHBOARD_DIR_PATH/dist/index.html"
assert_file "$DASHBOARD_DIR_PATH/dist/sw.js"
assert_file "$DASHBOARD_DIR_PATH/dist/manifest.webmanifest"
assert_file "$DASHBOARD_DIR_PATH/dist/icons/icon-192.png"
assert_file "$DASHBOARD_DIR_PATH/dist/assets/index-mock.js"
assert_no_file "$APP_PATH/ui-src/dashboard/node_modules"
assert_file "$DASH_PATH"
assert_fcontains "$DASH_PATH" "/* hermes-life-os-proxmox: mobile + overflow patch */"
assert_fcontains "$DASH_PATH" "font-size: 16px; min-height: 40px;"
assert_fcontains "$DASH_PATH" "overflow-x: clip; overscroll-behavior-x: none;"
assert_fcontains "$DASH_PATH" "@media (max-width: 600px)"
assert_link "$CLI_PATH"
assert_link "$MK/usr/local/bin/hermes-life-os-web"
assert_file "$SHELL_PATH"
assert_perm "$SHELL_PATH" 755
assert_fcontains "$SHELL_PATH" "ENV_FILE=$MK/etc/hermes-life-os/hermes-life-os.env"
assert_fcontains "$SHELL_PATH" "set -a"
assert_fcontains "$SHELL_PATH" 'export PATH="/usr/local/bin:$PATH"'
assert_fcontains "$SHELL_PATH" 'exec /bin/bash "$@"'

# ════════════════ C. Storage-Auswahl ════════════════
t "Storage: enger Thin-Pool → Fallback local (Reserve-Regel)"
reset_state
echo "tight" > "$HS/pvesm_mode"
ec=$(run_installer --non-interactive); assert_exit 0 "$ec"
assert_out "Storage automatisch gewählt: local (13.4 GB frei)"
assert_out "Hinweis: Thin-Pool hatte nicht genug Platz/Reserve – daher local."
assert_fcontains "$HS/ct_200.create" "--rootfs local:4"

t "Storage: kein Thin-Pool → local"
reset_state
echo "nothin" > "$HS/pvesm_mode"
ec=$(run_installer --non-interactive); assert_exit 0 "$ec"
assert_out "Storage automatisch gewählt: local (80.0 GB frei)"
assert_fcontains "$HS/ct_200.create" "--rootfs local:4"

t "Storage: nirgends genug Platz → Abbruch"
reset_state
echo "none" > "$HS/pvesm_mode"
ec=$(run_installer --non-interactive); assert_exit 1 "$ec"
assert_out "Kein Storage hat genug freien Platz für 4 GB"
assert_no_calls "pct create"

t "Storage: leere Liste → Abbruch"
reset_state
echo "empty" > "$HS/pvesm_mode"
ec=$(run_installer --non-interactive); assert_exit 1 "$ec"
assert_out "Kein Storage hat genug freien Platz"
assert_no_calls "pct create"

t "Storage explizit (--storage local)"
reset_state
ec=$(run_installer --non-interactive --storage local); assert_exit 0 "$ec"
assert_out "Storage 'local' explizit vorgegeben"
assert_fcontains "$HS/ct_200.create" "--rootfs local:4"

t "Unbekannter Storage"
reset_state
ec=$(run_installer --non-interactive --storage gibtsnicht); assert_exit 1 "$ec"
assert_out "existiert nicht oder unterstützt kein rootdir"

# ════════════════ D. Template / Architektur ════════════════
t "Architektur arm64 → Debian-13-arm64-Template"
reset_state
echo "aarch64" > "$HS/host_arch"
ec=$(run_installer --non-interactive); assert_exit 0 "$ec"
assert_out "Template: local:vztmpl/debian-13-standard_13.6-1_arm64.tar.zst"
assert_fcontains "$HS/ct_200.create" "TEMPLATE=local:vztmpl/debian-13-standard_13.6-1_arm64.tar.zst"

t "Kein Template verfügbar"
reset_state
touch "$HS/no_template"
ec=$(run_installer --non-interactive); assert_exit 1 "$ec"
assert_out "Kein Debian-Template (12/13)"
assert_no_calls "pct create"

# ════════════════ E. Version & Provider ════════════════
t "PyPI-Abfrage fehlgeschlagen → Fallback 1.64.0"
reset_state
touch "$HS/pypi_fail"
ec=$(run_installer --non-interactive); assert_exit 0 "$ec"
assert_out "PyPI-Abfrage fehlgeschlagen – nutze Fallback 1.64.0"
assert_calls 1 "hermes-life-os[web,encryption]==1.64.0"

t "Neuere PyPI-Version wird installiert"
reset_state
echo "1.70.0" > "$HS/pypi_version"
ec=$(run_installer --non-interactive); assert_exit 0 "$ec"
assert_out "Aktuelle PyPI-Version: 1.70.0"
assert_out "Hermes Life OS 1.70.0 ist bereit!"
assert_calls 1 "hermes-life-os[web,encryption]==1.70.0"

t "Version gepinnt (--version v1.60.0)"
reset_state
ec=$(run_installer --non-interactive --version v1.60.0); assert_exit 0 "$ec"
assert_out "Version (gepinnt): 1.60.0"
assert_out "Hermes Life OS 1.60.0 ist bereit!"
assert_calls 1 "hermes-life-os[web,encryption]==1.60.0"

t "Provider OpenRouter + API-Key (Key nicht in Ausgabe)"
reset_state
ec=$(run_installer --non-interactive --provider openrouter --api-key sk-or-secret123); assert_exit 0 "$ec"
assert_no_out "sk-or-secret123"
assert_out "Provider gesetzt: openrouter"
assert_out "API-Key gesetzt (openrouter)."
assert_fcontains "$ENV_PATH" "LIFE_OS_PROVIDER=openrouter"
assert_fcontains "$ENV_PATH" "OPENROUTER_API_KEY=sk-or-secret123"
assert_out "Provider     : openrouter (API-Key gesetzt)"
assert_perm "$ENV_PATH" 600

t "Provider OpenAI + Key → OPENAI_API_KEY"
reset_state
ec=$(run_installer --non-interactive --provider openai --api-key sk-openai-abc); assert_exit 0 "$ec"
assert_no_out "sk-openai-abc"
assert_fcontains "$ENV_PATH" "OPENAI_API_KEY=sk-openai-abc"
assert_fcontains "$ENV_PATH" "LIFE_OS_PROVIDER=openai"

t "Provider Anthropic + Key → ANTHROPIC_API_KEY"
reset_state
ec=$(run_installer --non-interactive --provider anthropic --api-key sk-ant-abc); assert_exit 0 "$ec"
assert_no_out "sk-ant-abc"
assert_fcontains "$ENV_PATH" "ANTHROPIC_API_KEY=sk-ant-abc"

t "Provider Ollama + OLLAMA_HOST"
reset_state
ec=$(run_installer --non-interactive --provider ollama --ollama-host http://10.120.1.50:11434); assert_exit 0 "$ec"
assert_fcontains "$ENV_PATH" "LIFE_OS_PROVIDER=ollama"
assert_fcontains "$ENV_PATH" "OLLAMA_HOST=http://10.120.1.50:11434"
assert_out "Provider     : lokal via Ollama (http://10.120.1.50:11434)"

t "Provider ohne Key (nur gesetzt)"
reset_state
ec=$(run_installer --non-interactive --provider openai); assert_exit 0 "$ec"
assert_fcontains "$ENV_PATH" "LIFE_OS_PROVIDER=openai"
assert_fcontains "$ENV_PATH" "# OPENAI_API_KEY="
assert_out "Provider     : openai (kein API-Key gesetzt)"

t "Provider per Umgebungsvariablen (PROVIDER/API_KEY/OLLAMA_HOST)"
reset_state
ec=$(run_installer_env PROVIDER=openrouter API_KEY=sk-or-envkey "--" --non-interactive); assert_exit 0 "$ec"
assert_no_out "sk-or-envkey"
assert_fcontains "$ENV_PATH" "LIFE_OS_PROVIDER=openrouter"
assert_fcontains "$ENV_PATH" "OPENROUTER_API_KEY=sk-or-envkey"

# ════════════════ F. Interaktion & Optionen ════════════════
t "Interaktive Installation (stdin-Antworten)"
reset_state
ec=$(run_installer_stdin '207\n2\n1024\n6\nj\n\n\n'); assert_exit 0 "$ec"
assert_fcontains "$HS/ct_207.create" "--hostname hermes-life-os"
assert_fcontains "$HS/ct_207.create" "--cores 2"
assert_fcontains "$HS/ct_207.create" "--memory 1024"
assert_fcontains "$HS/ct_207.create" "--rootfs local-lvm:6"
assert_fcontains "$HS/ct_207.create" "--unprivileged 1"
assert_fcontains "$HS/ct_207.create" "--net0 name=eth0,bridge=vmbr0,ip=dhcp"
assert_out "Hermes Life OS 1.64.0 ist bereit!"

t "Statische IP + Gateway + Nameserver"
reset_state
ec=$(run_installer --non-interactive --ip 192.168.1.50/24 --gateway 192.168.1.1); assert_exit 0 "$ec"
assert_fcontains "$HS/ct_200.create" "--net0 name=eth0,bridge=vmbr0,ip=192.168.1.50/24,gw=192.168.1.1"
assert_fcontains "$HS/ct_200.create" "--nameserver "

t "--privileged"
reset_state
ec=$(run_installer --non-interactive --privileged); assert_exit 0 "$ec"
assert_fcontains "$HS/ct_200.create" "--unprivileged 0"

t "Nächste freie ID überspringt belegte"
reset_state
echo "200 stopped belegt" > "$HS/ct_list"
echo "stopped" > "$HS/ct_200.status"
echo "200" > "$HS/nextid"
ec=$(run_installer --non-interactive); assert_exit 0 "$ec"
assert_calls 1 "pct create 201"
assert_fcontains "$HS/ct_201.create" "--hostname hermes-life-os"

t "Belegte ID mit --id → Fehler, Hinweis auf --update"
reset_state
echo "200 stopped hermes-life-os" > "$HS/ct_list"
echo "stopped" > "$HS/ct_200.status"
echo "200" > "$HS/ct_200.hostname"
ec=$(run_installer --non-interactive --id 200); assert_exit 1 "$ec"
assert_out "Container 200 existiert bereits – nutze --update"
assert_no_calls "pct create"

t "Interaktiv: bestehender CT + Update-Angebot (j)"
reset_state
echo "200 running hermes-life-os" > "$HS/ct_list"
echo "running" > "$HS/ct_200.status"
echo "hermes-life-os" > "$HS/ct_200.hostname"
mkdir -p "$MK/etc/hermes-life-os" "$MK/etc/systemd/system" "$DATA_PATH/.hermes/life-os" "$VENV_PATH/bin" "$(dirname "$DASH_PATH")"
touch "$HS/user_created" "$HS/web_active" "$HS/templates/debian-12-standard_12.12-1_amd64.tar.zst"
cat > "$HS/ct_200.create" <<'EOF'
TEMPLATE=local:vztmpl/debian-12-standard_12.12-1_amd64.tar.zst
ARGS=--hostname hermes-life-os --cores 1 --memory 1024 --swap 512 --rootfs local-lvm:4 --net0 name=eth0,bridge=vmbr0,ip=dhcp --unprivileged 1 --features nesting=1,keyctl=1 --onboot 1 --start 1
EOF
printf 'HOME=%s\nHERMES_LIFE_OS_PORT=8080\n' "$DATA_PATH" > "$ENV_PATH"; chmod 600 "$ENV_PATH"
ec=$(run_installer_stdin 'j\n' --id 200); assert_exit 0 "$ec"
assert_out "Update abgeschlossen"
assert_no_calls "pct create"

# ════════════════ G. Status ════════════════
t "Status ohne Container"
reset_state
ec=$(run_installer --status --non-interactive); assert_exit 1 "$ec"
assert_out "Kein Container mit Hostname 'hermes-life-os' gefunden"

t "Status (seeded)"
reset_state
seed_ct
ec=$(run_installer --status --non-interactive); assert_exit 0 "$ec"
assert_out "Status Hermes Life OS – Installer v1.2.0"
assert_out "Container : 200 (hermes-life-os) – running"
assert_out "Service   : active (web + dashboard)"
assert_out "Version   : hermes-life-os 1.64.0"
assert_out "Provider  : openrouter (API-Key gesetzt)"
assert_out "URL       : http://$CT_IP:8080"
assert_out "Daten     : /var/lib/hermes-life-os/.hermes/life-os"
assert_out "Konfig    : /etc/hermes-life-os/hermes-life-os.env"

t "Port-Erkennung ohne Env: Dashboard-Unit vor interner 18090-Unit"
reset_state
seed_ct
sed -i '/^HERMES_LIFE_OS_PORT=/d' "$ENV_PATH"
sed -i 's/--port 8080/--port 9090/' "$DASHBOARD_UNIT_PATH"
ec=$(run_installer --status --non-interactive); assert_exit 0 "$ec"
assert_out "URL       : http://$CT_IP:9090"

t "bash -c-Muster: -- als \$0 + --status als \$1"
reset_state
seed_ct
ec=$(run_installer_bash_c_args -- --status); assert_exit 0 "$ec"
assert_out "Status Hermes Life OS"

t "bash -c-Muster: -- als \$0 + --non-interactive (volles Install)"
reset_state
ec=$(run_installer_bash_c_args -- --non-interactive); assert_exit 0 "$ec"
assert_out "Hermes Life OS 1.64.0 ist bereit!"

t "Status (gestoppt)"
reset_state
seed_ct
echo "stopped" > "$HS/ct_200.status"
sed -i 's/^200 running/200 stopped/' "$HS/ct_list"
ec=$(run_installer --status --non-interactive); assert_exit 0 "$ec"
assert_out "Container : 200 (hermes-life-os) – stopped"
assert_out "Service   : (Container gestoppt)"
assert_out "Start     : pct start 200"

t "Status ohne Provider-Konfig"
reset_state
seed_ct
printf 'HOME=%s\nHERMES_LIFE_OS_PORT=8080\n' "$DATA_PATH" > "$ENV_PATH"
ec=$(run_installer --status --non-interactive); assert_exit 0 "$ec"
assert_out "Provider  : nicht konfiguriert – Tool-CLI + Dashboard gehen ohne"

t "bash -c-Muster (--status als \$0)"
reset_state
seed_ct
ec=$(run_installer_bash_c "--status"); assert_exit 0 "$ec"
assert_out "Status Hermes Life OS"

# ════════════════ H. Update ════════════════
t "Update (PyPI + Service, env bleibt erhalten)"
reset_state
seed_ct
ec=$(run_installer --update --non-interactive); assert_exit 0 "$ec"
assert_out "Aktuelle PyPI-Version: 1.64.0"
assert_out "Service hermes-life-os-web (intern) ist aktiv"
assert_out "Service hermes-life-os-dashboard ist aktiv"
assert_out "Dashboard antwortet (http://$CT_IP:8080/)"
assert_out "Health-Endpunkt antwortet (http://$CT_IP:8080/api/healthz)"
assert_out "Update abgeschlossen"
assert_calls 1 "pip install --quiet --disable-pip-version-check --upgrade hermes-life-os[web,encryption]==1.64.0"
assert_calls 1 "npm ci --no-audit --no-fund"
assert_calls 1 "npm run build"
assert_calls 1 "systemctl restart hermes-life-os-dashboard.service"
assert_no_calls "pct create"
assert_fcontains "$ENV_PATH" "OPENROUTER_API_KEY=seedkey1234567890"
assert_fcontains "$ENV_PATH" "LIFE_OS_PROVIDER=openrouter"
assert_perm "$ENV_PATH" 600
assert_fcontains "$UNIT_PATH" "ExecStart=$VENV_PATH/bin/hermes-life-os-web --host 127.0.0.1 --port 18090"
assert_fcontains "$DASHBOARD_UNIT_PATH" "ExecStart=$VENV_PATH/bin/python $DASHBOARD_DIR_PATH/server.py --host 0.0.0.0 --port 8080 --upstream http://127.0.0.1:18090"
assert_fcontains "$DASH_PATH" "/* hermes-life-os-proxmox: mobile + overflow patch */"
assert_fcount "$DASH_PATH" "/* hermes-life-os-proxmox: mobile + overflow patch */" 1

t "Update startet gestoppten CT"
reset_state
seed_ct
echo "stopped" > "$HS/ct_200.status"
sed -i 's/^200 running/200 stopped/' "$HS/ct_list"
ec=$(run_installer --update --non-interactive); assert_exit 0 "$ec"
assert_out "Starte Container 200"
assert_calls 1 "pct start 200"

t "Update mit neuem Provider/Key (Merge, kein Key-Leak)"
reset_state
seed_ct
ec=$(run_installer --update --non-interactive --provider openai --api-key sk-new-openai-key); assert_exit 0 "$ec"
assert_no_out "sk-new-openai-key"
assert_fcontains "$ENV_PATH" "LIFE_OS_PROVIDER=openai"
assert_fcontains "$ENV_PATH" "OPENAI_API_KEY=sk-new-openai-key"
assert_fcontains "$ENV_PATH" "OPENROUTER_API_KEY=seedkey1234567890"
assert_out "Provider     : openai (API-Key gesetzt)"

t "Update mit --version pinnt"
reset_state
seed_ct
ec=$(run_installer --update --non-interactive --version 1.60.0); assert_exit 0 "$ec"
assert_calls 1 "hermes-life-os[web,encryption]==1.60.0"
assert_out "Hermes Life OS 1.60.0 ist bereit!"

t "Update behält Custom-Port 9090 bei"
reset_state
seed_ct
sed -i 's/^HERMES_LIFE_OS_PORT=.*/HERMES_LIFE_OS_PORT=9090/' "$ENV_PATH"
sed -i 's/--port 8080/--port 9090/' "$UNIT_PATH" "$DASHBOARD_UNIT_PATH"
ec=$(run_installer --update --non-interactive); assert_exit 0 "$ec"
assert_calls 1 "http://$CT_IP:9090/"
assert_fcontains "$UNIT_PATH" "ExecStart=$VENV_PATH/bin/hermes-life-os-web --host 127.0.0.1 --port 18090"
assert_fcontains "$DASHBOARD_UNIT_PATH" "ExecStart=$VENV_PATH/bin/python $DASHBOARD_DIR_PATH/server.py --host 0.0.0.0 --port 9090 --upstream http://127.0.0.1:18090"
assert_fcontains "$ENV_PATH" "HERMES_LIFE_OS_PORT=9090"
assert_out "URL          : http://$CT_IP:9090"

t "Update verweigert Port-Wechsel"
reset_state
seed_ct
ec=$(run_installer --update --non-interactive --port 9999); assert_exit 1 "$ec"
assert_out "Port-Änderung wird von --update nicht unterstützt"

t "Update ohne Container"
reset_state
ec=$(run_installer --update --non-interactive); assert_exit 1 "$ec"
assert_out "Kein Container mit Hostname 'hermes-life-os' gefunden"

t "Update mit --id findet CT"
reset_state
seed_ct
ec=$(run_installer --update --non-interactive --id 200); assert_exit 0 "$ec"
assert_out "Update abgeschlossen"

t "Update bei PyPI-Ausfall → Fallback"
reset_state
seed_ct
touch "$HS/pypi_fail"
ec=$(run_installer --update --non-interactive); assert_exit 0 "$ec"
assert_out "PyPI-Abfrage fehlgeschlagen – nutze Fallback 1.64.0"

# ════════════════ I. Uninstall ════════════════
t "Uninstall (non-interactive)"
reset_state
seed_ct
ec=$(run_installer --uninstall --non-interactive); assert_exit 0 "$ec"
assert_out "wurde gelöscht"
assert_calls 1 "pct stop 200"
assert_calls 1 "pct destroy 200 --purge"
if grep -qF "200" "$HS/ct_list"; then fail "CT 200 noch in ct_list"; else pass "CT 200 aus ct_list entfernt"; fi

t "Uninstall ohne Container"
reset_state
ec=$(run_installer --uninstall --non-interactive); assert_exit 1 "$ec"
assert_out "Kein Container mit Hostname 'hermes-life-os' gefunden"

t "Uninstall interaktiv abgelehnt"
reset_state
seed_ct
ec=$(run_installer_stdin 'n\n' --uninstall); assert_exit 0 "$ec"
assert_out "Abgebrochen – nichts gelöscht"
assert_no_calls "pct destroy"

# ════════════════ J. Fehlerkette & Diagnose ════════════════
t "Dashboard-Service-Start-Fehler zeigt Fehlerkette"
reset_state
touch "$HS/fail_dashboard"
ec=$(run_installer --non-interactive); assert_exit 1 "$ec"
assert_out "mock: Dashboard-Start fehlgeschlagen"
assert_out "FEHLER in Zeile"
assert_out "Phase     : Setup im Container"
assert_out "hermes-life-os-dashboard.service"

t "Dashboard-Service inaktiv → Verifikation schlägt fehl"
reset_state
touch "$HS/inactive_dashboard"
ec=$(run_installer --non-interactive); assert_exit 1 "$ec"
assert_out "Service hermes-life-os-web (intern) ist aktiv"
assert_out "Service hermes-life-os-dashboard ist NICHT aktiv"
assert_out "Installation unvollständig"
assert_out "Phase     : Verifikation"
assert_out "hermes-life-os-dashboard.service"

t "PWA-Bausteine fehlen → Verifikation schlägt fehl"
reset_state
touch "$HS/host_pwa_fail"
ec=$(run_installer --non-interactive); assert_exit 1 "$ec"
assert_out "PWA-Bausteine antworten nicht wie erwartet"
assert_out "Phase     : Verifikation"

t "Health-Endpunkt-Fehler bricht Verifikation ab"
reset_state
touch "$HS/host_health_fail"
ec=$(run_installer --non-interactive); assert_exit 1 "$ec"
assert_out "Health-Endpunkt antwortet nicht wie erwartet (http://$CT_IP:8080/api/healthz)"
assert_out "Phase     : Verifikation"

t "Install mit Custom-Port 9090 (Upstream bleibt intern 18090)"
reset_state
ec=$(run_installer --non-interactive --port 9090); assert_exit 0 "$ec"
assert_fcontains "$DASHBOARD_UNIT_PATH" "ExecStart=$VENV_PATH/bin/python $DASHBOARD_DIR_PATH/server.py --host 0.0.0.0 --port 9090 --upstream http://127.0.0.1:18090"
assert_fcontains "$UNIT_PATH" "ExecStart=$VENV_PATH/bin/hermes-life-os-web --host 127.0.0.1 --port 18090"
assert_fcontains "$ENV_PATH" "HERMES_LIFE_OS_PORT=9090"
assert_out "Dashboard antwortet (http://$CT_IP:9090/)"
assert_out "URL          : http://$CT_IP:9090"

t "Status zeigt Teilausfall (Dashboard gestoppt)"
reset_state
seed_ct
rm -f "$HS/svc_hermes-life-os-dashboard_active"
ec=$(run_installer --status --non-interactive); assert_exit 0 "$ec"
assert_out "Service   : web=active, dashboard=inactive"

t "Service-Start-Fehler zeigt Fehlerkette"
reset_state
touch "$HS/fail_service"
ec=$(run_installer --non-interactive); assert_exit 1 "$ec"
assert_out "FEHLER"
assert_out "Phase     : Setup im Container"
assert_out "FEHLER in Zeile"

t "Host-Healthcheck-Fehler zeigt Verifikations-Diagnose"
reset_state
touch "$HS/host_curl_fail"
ec=$(run_installer --non-interactive); assert_exit 1 "$ec"
assert_out "Dashboard antwortet nicht (http://$CT_IP:8080/)"
assert_out "Installation unvollständig"
assert_out "Phase     : Verifikation"
assert_out "FEHLER"

t "Dashboard-API-Fehler bricht Verifikation ab"
reset_state
touch "$HS/host_api_fail"
ec=$(run_installer --non-interactive); assert_exit 1 "$ec"
assert_out "Dashboard-API antwortet nicht wie erwartet"
assert_out "Phase     : Verifikation"

t "DNS-Fehler im Container bricht mit Hinweis ab"
reset_state
touch "$HS/dns_fail"
ec=$(run_installer --non-interactive); assert_exit 1 "$ec"
assert_out "Kein DNS im Container"
assert_out "FEHLER"

t "Keine IP im Container bricht ab"
reset_state
touch "$HS/no_ip"
ec=$(run_installer --non-interactive); assert_exit 1 "$ec"
assert_out "keine IPv4-Adresse erhalten"
assert_out "FEHLER"

t "pct create-Fehler → Fehlerkette"
reset_state
touch "$HS/create_fail"
ec=$(run_installer --non-interactive); assert_exit 255 "$ec"
assert_out "mock: create fehlgeschlagen"
assert_out "Phase     : Container-Erstellung"
assert_out "FEHLER"

t "--debug setzt Trace"
reset_state
seed_ct
ec=$(run_installer --status --non-interactive --debug); assert_exit 0 "$ec"
if grep -qF "+ " "$CUR_DIR/out.log"; then pass "Bash-Trace vorhanden"; else fail "Bash-Trace fehlt"; fi

echo
echo "════════════════════════════════════════════════════════════"
echo " Ergebnis: $PASSED bestanden, $FAILED fehlgeschlagen"
echo "════════════════════════════════════════════════════════════"
[[ "$FAILED" -eq 0 ]]
