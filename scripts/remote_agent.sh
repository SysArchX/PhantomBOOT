#!/system/bin/sh
# remote_agent.sh
# Agente leve no aparelho: consulta a VPS por comandos, executa e envia a
# saida de volta para a VPS. Iniciado em background por enter_phosh.sh.
set -u

PATH="/data/adb/ksu/bin:/data/adb/ap/bin:/data/adb/magisk:/system/bin:/system/xbin:/vendor/bin:$PATH"
export PATH

BASE="${PHOSH_BASE:-/data/local/linux}"
RUN_DIR="$BASE/run"
VPS_URL="${PHOSH_REMOTE_URL:-http://163.176.170.31:8080/}"
VPS_URL="${VPS_URL%/}/"
REPORT_TOKEN="${PHOSH_REPORT_TOKEN:-49ae688e43baec746d5e939d7667bdef}"
POLL_INTERVAL="${PHOSH_REMOTE_POLL:-5}"
DEVICE_ID="$(getprop ro.product.model 2>/dev/null | tr -c 'A-Za-z0-9._-' '_')_$(getprop ro.serialno 2>/dev/null | tr -c 'A-Za-z0-9._-' '_')"
[ -n "$DEVICE_ID" ] || DEVICE_ID="device"

mkdir -p "$RUN_DIR" 2>/dev/null || exit 1

log() { printf '[%s] [remote] %s\n' "$(date '+%H:%M:%S' 2>/dev/null || echo '--:--:--')" "$*"; }

upload_output() {
    _file="$1"; _name="$2"; _url="${3:-$VPS_URL}"
    [ -s "$_file" ] || return 0
    if command -v curl >/dev/null 2>&1; then
        curl -sS --max-time 30 -X POST \
            -H "X-Upload-Token: $REPORT_TOKEN" \
            -H "X-Filename: $_name" \
            --data-binary "@$_file" "$_url" >/dev/null 2>&1
        return $?
    fi
    if command -v wget >/dev/null 2>&1; then
        wget -q -T 30 -O /dev/null \
            --header="X-Upload-Token: $REPORT_TOKEN" \
            --header="X-Filename: $_name" \
            --post-file="$_file" "$_url" >/dev/null 2>&1
        return $?
    fi
    return 1
}

log "agente remoto ativo (device=$DEVICE_ID, intervalo=${POLL_INTERVAL}s)"

while :; do
    _tmp="$RUN_DIR/remote-command.txt"
    _code="000"
    if command -v curl >/dev/null 2>&1; then
        _code="$(curl -sS -o "$_tmp" -w '%{http_code}' --max-time 10 \
            -H "X-Upload-Token: $REPORT_TOKEN" \
            "$VPS_URL""remote/pending?device=$DEVICE_ID" 2>/dev/null || echo 000)"
    elif command -v wget >/dev/null 2>&1; then
        if         wget -q -T 10 -O "$_tmp" \
            --header="X-Upload-Token: $REPORT_TOKEN" \
            "$VPS_URL""remote/pending?device=$DEVICE_ID" >/dev/null 2>&1; then
            _code=200
        else
            _code=000
        fi
    fi

    if [ "$_code" = "200" ] && [ -s "$_tmp" ]; then
        _cmd_id="$(sed -n '1p' "$_tmp" 2>/dev/null | tr -c 'A-Za-z0-9._-' '_')"
        _cmd="$(sed '1d' "$_tmp" 2>/dev/null)"
        [ -n "$_cmd_id" ] || _cmd_id="command"
        _out="$RUN_DIR/remote-result-$_cmd_id.log"
        _tmpout="$RUN_DIR/remote-result-$_cmd_id.tmp"

        {
            printf '%s\n' "===== remote command $_cmd_id ====="
            printf '%s\n' "$_cmd"
            printf '%s\n' "----- output -----"
            if command -v timeout >/dev/null 2>&1; then
                timeout 120 /system/bin/sh -c "$_cmd" >"$_tmpout" 2>&1
            else
                /system/bin/sh -c "$_cmd" >"$_tmpout" 2>&1
            fi
            _rc=$?
            cat "$_tmpout" 2>/dev/null || true
            printf '%s\n' "----- exit: $_rc -----"
        } > "$_out" 2>&1
        rm -f "$_tmpout" 2>/dev/null || true

        _remote_name="phoshdualboot-cmd-$_cmd_id.log"
        if upload_output "$_out" "$_remote_name" "$VPS_URL/remote/result/$_cmd_id"; then
            log "comando $_cmd_id executado e enviado"
        else
            log "aviso: falha ao enviar saida do comando $_cmd_id"
        fi
        rm -f "$_out" 2>/dev/null || true
    fi

    rm -f "$_tmp" 2>/dev/null || true
    sleep "$POLL_INTERVAL"
done
