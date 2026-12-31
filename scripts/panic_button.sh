#!/system/bin/sh
# panic_button.sh
# Watchdog de retorno de emergencia para o Android.
# Dois mecanismos:
#   1) Volume Up + Volume Down segurados por HOLD_SECONDS segundos.
#   2) Arquivo de gatilho $RUN_DIR/exit-trigger (criado pelo botao
#      "Voltar ao Android" dentro do Phosh ou por qualquer processo).
# Em ambos os casos executa exit_phosh.sh.

set -u

PATH="/data/adb/ksu/bin:/data/adb/ap/bin:/data/adb/magisk:/system/bin:/system/xbin:/vendor/bin:$PATH"
export PATH

BASE="${PHOSH_BASE:-/data/local/linux}"
RUN_DIR="$BASE/run"
TRIGGER="$RUN_DIR/trigger"
EXIT_TRIGGER="$RUN_DIR/exit-trigger"

case "$0" in
    */*) SCRIPT_DIR="${0%/*}" ;;
    *)   SCRIPT_DIR="." ;;
esac
[ -n "$SCRIPT_DIR" ] || SCRIPT_DIR="/"
EXIT_SCRIPT="$SCRIPT_DIR/exit_phosh.sh"

KEY_VOLUMEUP=115
KEY_VOLUMEDOWN=114
HOLD_SECONDS=3

log() { printf '[%s] [panic] %s\n' "$(date '+%H:%M:%S' 2>/dev/null || echo '--:--:--')" "$*"; }

mkdir -p "$RUN_DIR" 2>/dev/null || { log "ERRO: nao foi possivel criar $RUN_DIR"; exit 1; }
[ -f "$EXIT_SCRIPT" ] || { log "ERRO: script ausente: $EXIT_SCRIPT"; exit 1; }

_cap_has_bit() {
    _cf="$1"; _bit="$2"
    [ -r "$_cf" ] || return 1
    set -- $(cat "$_cf" 2>/dev/null)
    _wi=$(( _bit / 64 ))
    _bi=$(( _bit % 64 ))
    [ $# -gt "$_wi" ] || return 1
    eval "_wv=\${$((_wi + 1))}"
    _val=$(( 16#$_wv ))
    [ $(( (_val >> _bi) & 1 )) -eq 1 ]
}

_cap_has_volkey() {
    _cf="$1"
    _cap_has_bit "$_cf" "$KEY_VOLUMEDOWN" || _cap_has_bit "$_cf" "$KEY_VOLUMEUP"
}

fire_exit() {
    # Garante que apenas uma saida seja disparada (lock atomico).
    # Se o trigger antigo e de uma saida que nao esta mais rodando, reaproveita.
    if ! ( set -C; : > "$TRIGGER" ) 2>/dev/null; then
        _epid="$(cat "$RUN_DIR/exit.lock/pid" 2>/dev/null || true)"
        if [ -n "$_epid" ] && kill -0 "$_epid" 2>/dev/null; then
            return 0
        fi
        # Lock stale: remove e tenta de novo.
        rm -f "$TRIGGER" "$RUN_DIR/exit.lock/pid" 2>/dev/null || true
        rmdir "$RUN_DIR/exit.lock" 2>/dev/null || true
        ( set -C; : > "$TRIGGER" ) 2>/dev/null || return 0
    fi
    log "$1; voltando ao Android"
    rm -f "$EXIT_TRIGGER" 2>/dev/null || true
    /system/bin/sh "$EXIT_SCRIPT" panic-button
}

check_hold_timer() {
    sleep "$HOLD_SECONDS"
    _up=0; _down=0
    for _sf in "$RUN_DIR"/panic-*.state; do
        [ -r "$_sf" ] || continue
        set -- $(cat "$_sf" 2>/dev/null)
        [ "${1:-0}" = "1" ] && _up=1
        [ "${2:-0}" = "1" ] && _down=1
    done
    if [ "$_up" = "1" ] && [ "$_down" = "1" ]; then
        fire_exit "Volume Up + Volume Down segurados por ${HOLD_SECONDS}s"
    fi
    return 0
}

watch_device() {
    _dev="$1"
    _name="${_dev##*/}"
    _state="$RUN_DIR/panic-$_name.state"
    printf '0 0\n' > "$_state" 2>/dev/null || return 0
    trap 'rm -f "$_state" "$_state.tmp" 2>/dev/null || true; exit 0' INT TERM HUP
    _up=0; _down=0
    while :; do
        getevent "$_dev" 2>/dev/null | while IFS= read -r _ev_type _ev_code _ev_value; do
            [ -n "$_ev_type" ] || continue
            _type=$((0x$_ev_type))
            [ "$_type" -eq 1 ] || continue
            _code=$((0x$_ev_code))
            _value=$((0x$_ev_value))
            case "$_code" in
                "$KEY_VOLUMEUP")
                    if [ "$_value" -eq 0 ]; then _up=0
                    elif [ "$_value" -eq 1 ] || [ "$_value" -eq 2 ]; then _up=1
                    else continue; fi ;;
                "$KEY_VOLUMEDOWN")
                    if [ "$_value" -eq 0 ]; then _down=0
                    elif [ "$_value" -eq 1 ] || [ "$_value" -eq 2 ]; then _down=1
                    else continue; fi ;;
                *) continue ;;
            esac
            printf '%s %s\n' "$_up" "$_down" > "$_state.tmp" 2>/dev/null && mv -f "$_state.tmp" "$_state" 2>/dev/null
            _all_up=0; _all_down=0
            for _sf in "$RUN_DIR"/panic-*.state; do
                [ -r "$_sf" ] || continue
                set -- $(cat "$_sf" 2>/dev/null)
                [ "${1:-0}" = "1" ] && _all_up=1
                [ "${2:-0}" = "1" ] && _all_down=1
            done
            if [ "$_all_up" = "1" ] && [ "$_all_down" = "1" ]; then
                ( check_hold_timer ) &
            fi
        done
        sleep 1
    done
    rm -f "$_state" "$_state.tmp" 2>/dev/null || true
}

# Watcher do arquivo de gatilho (permite saida via botao no Phosh).
# Verifica multiplos caminhos e intervalo curto para resposta rapida.
watch_trigger_file() {
    while :; do
        _found=0
        for _tp in "$EXIT_TRIGGER" "$RUN_DIR/exit-trigger"; do
            if [ -f "$_tp" ]; then
                _found=1
                break
            fi
        done
        if [ "$_found" = "1" ]; then
            fire_exit "Gatilho de saida detectado"
            # Se fire_exit nao disparou (lock ocupado), apenas remove o gatilho.
            rm -f "$EXIT_TRIGGER" "$RUN_DIR/exit-trigger" 2>/dev/null || true
        fi
        sleep 0.2
    done
}

[ "$(id -u)" = "0" ] || { log "ERRO: watchdog precisa de root"; exit 1; }

rm -f "$RUN_DIR"/panic-*.state "$RUN_DIR"/panic-*.state.tmp "$TRIGGER" "$EXIT_TRIGGER" 2>/dev/null || true

_started=0
for _dev in /dev/input/event*; do
    [ -c "$_dev" ] || continue
    _evname="${_dev##*/}"
    if ! _cap_has_volkey "/sys/class/input/$_evname/device/capabilities/key"; then
        continue
    fi
    watch_device "$_dev" &
    _started=$((_started + 1))
done

if [ "$_started" -eq 0 ]; then
    for _dev in /dev/input/event*; do
        [ -c "$_dev" ] || continue
        _nm="$(cat /sys/class/input/${_dev##*/}/device/name 2>/dev/null | tr '[:upper:]' '[:lower:]')"
        case "$_nm" in
            *key*|*button*|*gpio*)
                watch_device "$_dev" &
                _started=$((_started + 1))
                ;;
        esac
    done
fi

if [ "$_started" -eq 0 ]; then
    log "ERRO: nenhum device /dev/input/event* legivel"
    # Continua mesmo assim: o watcher de arquivo ainda funciona.
fi

# Inicia o watcher de arquivo de gatilho (sempre, mesmo sem devices).
watch_trigger_file &
log "watchdog ativo: $_started dispositivo(s) de volume + watcher de gatilho (segure Vol+ e Vol- por ${HOLD_SECONDS}s, ou use o botao 'Voltar ao Android' no Phosh)"

wait
exit 0
