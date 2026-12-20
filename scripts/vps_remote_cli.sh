#!/system/bin/sh
# vps_remote_cli.sh
# CLI para enviar comandos ao aparelho via VPS (endpoints autenticados).
# Uso:
#   vps_remote_cli.sh ask "<descricao>" "<comando_shell>"
#   vps_remote_cli.sh full-diag
set -u

VPS_URL="${PHOSH_REMOTE_URL:-http://163.176.170.31:8080}"
VPS_URL="${VPS_URL%/}"
TOKEN="${PHOSH_REPORT_TOKEN:-49ae688e43baec746d5e939d7667bdef}"

have_curl() { command -v curl >/dev/null 2>&1; }

post_request() {
    _desc="$1"; _cmd="$2"
    _body=$(printf '{"description":"%s","command":"%s"}' "$_desc" "$_cmd")
    if have_curl; then
        curl -sS --max-time 20 -X POST \
            -H "X-Upload-Token: $TOKEN" \
            -H "Content-Type: application/json" \
            --data "$_body" \
            "$VPS_URL/remote/request"
    fi
}

ask() {
    _desc="$1"; _cmd="$2"
    echo "Enfileirando: $_desc"
    post_request "$_desc" "$_cmd"
    echo
}

full_diag() {
    _cmd='echo "=== DRM/DSI ==="; ls -l /sys/class/drm; cat /sys/class/drm/card0-*/status 2>/dev/null; echo "=== dmesg (tail) ==="; dmesg 2>/dev/null | tail -80; echo "=== Android wifi ==="; ip addr show 2>/dev/null | grep -E "wlan|inet " ; pgrep -a wpa_supplicant 2>/dev/null; pgrep -a NetworkManager 2>/dev/null; nmcli device status 2>/dev/null; echo "=== chroot wifi ==="; chroot /data/local/linux /bin/bash -c "nmcli device status 2>&1; nmcli device wifi list 2>&1 | head -20" 2>&1 | head -40; echo "=== chroot audio ==="; chroot /data/local/linux /bin/bash -c "aplay -l 2>&1; pactl list sinks short 2>&1" 2>&1 | head -40; echo "=== libinput ==="; libinput list-devices 2>/dev/null | head -40; echo "=== processos ==="; ps 2>/dev/null | head -40; echo "=== logs ==="; for f in /data/local/linux/run/*; do echo "--- $f ---"; tail -40 "$f" 2>/dev/null; done'
    ask "full-diag" "$_cmd"
}

case "${1:-}" in
    ask) ask "$2" "$3" ;;
    full-diag) full_diag ;;
    *) echo "Uso: $0 ask \"<desc>\" \"<cmd>\" | full-diag"; exit 1 ;;
esac