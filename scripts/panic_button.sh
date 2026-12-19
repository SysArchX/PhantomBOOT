#!/system/bin/sh
# panic_button.sh
# Watchdog de retorno de emergencia para o Android.
# Le os eventos crus de /dev/input/event* (struct input_event de 24 bytes no
# ARM64) e dispara exit_phosh.sh quando Volume Up + Volume Down ficam
# pressionados juntos por 5 segundos.
#
# Iniciado em background por enter_phosh.sh. Nao depende de getevent.

set -u

PATH="/data/adb/ksu/bin:/data/adb/ap/bin:/data/adb/magisk:/system/bin:/system/xbin:/vendor/bin:$PATH"
export PATH

BASE="${PHOSH_BASE:-/data/local/linux}"
RUN_DIR="$BASE/run"
TRIGGER="$RUN_DIR/trigger"

case "$0" in
    */*) SCRIPT_DIR="${0%/*}" ;;
    *)   SCRIPT_DIR="." ;;
esac
[ -n "$SCRIPT_DIR" ] || SCRIPT_DIR="/"
EXIT_SCRIPT="$SCRIPT_DIR/exit_phosh.sh"

KEY_VOLUMEUP=115
KEY_VOLUMEDOWN=114
KEY_POWER=116
HOLD_SECONDS=5

log() { printf '[%s] [panic] %s\n' "$(date '+%H:%M:%S' 2>/dev/null || echo '--:--:--')" "$*"; }

mkdir -p "$RUN_DIR" 2>/dev/null || { log "ERRO: nao foi possivel criar $RUN_DIR"; exit 1; }
[ -f "$EXIT_SCRIPT" ] || { log "ERRO: script ausente: $EXIT_SCRIPT"; exit 1; }

# Executado em background quando as duas teclas estao pressionadas.
# Le o estado atual; se ambas continuarem pressionadas, dispara a saida.
check_hold_timer() {
    _state="$1"
    sleep "$HOLD_SECONDS"

    _up=0
    _down=0
    _line="$(cat "$_state" 2>/dev/null || echo '0 0')"
    set -- $_line
    [ "$#" -ge 2 ] || return 0
    _up="$1"
    _down="$2"

    if [ "$_up" = "1" ] && [ "$_down" = "1" ]; then
        # Garante que apenas um timer dispare a saida.
        if ( set -C; : > "$TRIGGER" ) 2>/dev/null; then
            log "Volume Up + Volume Down segurados por ${HOLD_SECONDS}s; voltando ao Android"
            /system/bin/sh "$EXIT_SCRIPT" panic-button
        fi
    fi
    return 0
}

# Le um dispositivo de entrada por vez. Cada worker tem seu proprio arquivo
# de estado, pois Volume Up e Volume Down normalmente pertencem ao mesmo
# dispositivo gpio-keys.
watch_device() {
    _dev="$1"
    _name="${_dev##*/}"
    _state="$RUN_DIR/panic-$_name.state"

    _up=0
    _down=0
    _timer_pid=""

    printf '0 0\n' > "$_state" 2>/dev/null || return 0

    trap 'if [ -n "${_timer_pid:-}" ]; then kill "$_timer_pid" 2>/dev/null || true; fi; rm -f "$_state" "$_state.tmp" 2>/dev/null || true; exit 0' INT TERM HUP

    while :; do
        # 24 bytes = timeval(16) + type(2) + code(2) + value(4), little-endian.
        # od imprime os bytes em hex; o set converte em parametros posicionais.
        set -- $(dd if="$_dev" bs=24 count=1 2>/dev/null | od -An -tx1 -v)
        if [ "$#" -ne 24 ]; then
            log "watchdog: leitura de $_dev falhou/encerrou ($# bytes); worker encerrado"
            break
        fi

        _type=$((0x${17} + 0x${18} * 256))
        [ "$_type" -eq 1 ] || continue   # EV_KEY == 1
        _code=$((0x${19} + 0x${20} * 256))
        _value=$((0x${21} + 0x${22} * 256 + 0x${23} * 65536 + 0x${24} * 16777216))

        case "$_code" in
            "$KEY_VOLUMEUP")
                if [ "$_value" -eq 0 ]; then
                    _up=0
                elif [ "$_value" -eq 1 ] || [ "$_value" -eq 2 ]; then
                    _up=1
                else
                    continue
                fi
                ;;
            "$KEY_VOLUMEDOWN")
                if [ "$_value" -eq 0 ]; then
                    _down=0
                elif [ "$_value" -eq 1 ] || [ "$_value" -eq 2 ]; then
                    _down=1
                else
                    continue
                fi
                ;;
            "$KEY_POWER")
                # Liga/desliga a tela (backlight) sem suspender o sistema.
                if [ "$_value" -eq 1 ]; then
                    _cur="$(cat "$RUN_DIR/backlight.state" 2>/dev/null || echo 1)"
                    if [ "$_cur" = "1" ]; then
                        echo 0 > "$RUN_DIR/backlight.state" 2>/dev/null || true
                        for _b in /sys/class/backlight/*; do
                            [ -d "$_b" ] || continue
                            echo 0 > "$_b/brightness" 2>/dev/null || true
                        done
                    else
                        echo 1 > "$RUN_DIR/backlight.state" 2>/dev/null || true
                        for _b in /sys/class/backlight/*; do
                            [ -d "$_b" ] || continue
                            _max="$(cat "$_b/max_brightness" 2>/dev/null || echo 0)"
                            [ "$_max" -gt 0 ] && echo "$_max" > "$_b/brightness" 2>/dev/null || true
                        done
                    fi
                fi
                continue
                ;;
            *)
                continue
                ;;
        esac

        # Atualizacao atomica do estado lido pelo timer.
        printf '%s %s\n' "$_up" "$_down" > "$_state.tmp" 2>/dev/null \
            && mv -f "$_state.tmp" "$_state" 2>/dev/null

        if [ "$_up" -eq 1 ] && [ "$_down" -eq 1 ]; then
            if [ -z "$_timer_pid" ] || ! kill -0 "$_timer_pid" 2>/dev/null; then
                ( check_hold_timer "$_state" ) &
                _timer_pid=$!
            fi
        else
            if [ -n "$_timer_pid" ]; then
                kill "$_timer_pid" 2>/dev/null || true
                _timer_pid=""
            fi
        fi
    done

    if [ -n "$_timer_pid" ]; then
        kill "$_timer_pid" 2>/dev/null || true
    fi
    rm -f "$_state" "$_state.tmp" 2>/dev/null || true
}

[ "$(id -u)" = "0" ] || { log "ERRO: watchdog precisa de root"; exit 1; }

rm -f "$RUN_DIR"/panic-*.state "$RUN_DIR"/panic-*.state.tmp "$TRIGGER" 2>/dev/null || true

# So monitora dispositivos que tenham as teclas de volume (bits 114/115 em
# capabilities/key). Isso evita ler o touchscreen a cada toque (que gerava
# centenas de dd/od por segundo e travava a tela) e reduz carga de CPU.
_cap_has_volkey() {
    _cf="$1"
    [ -r "$_cf" ] || return 1
    set -- $(cat "$_cf" 2>/dev/null)
    [ $# -ge 4 ] || return 1
    eval "_w=\${4}"
    _v=$(( 16#$_w ))
    [ $(( (_v >> 18) & 1 )) -eq 1 ] && return 0
    [ $(( (_v >> 19) & 1 )) -eq 1 ] && return 0
    # bit 116 (KEY_POWER) = bit 20 da 4a palavra.
    [ $(( (_v >> 20) & 1 )) -eq 1 ] && return 0
    return 1
}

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

# Fallback: se nenhum dispositivo teve as bits (formato diferente), monitora
# os que tem 'key'/'button'/'gpio' no nome.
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
    exit 1
fi

log "watchdog ativo em $_started dispositivo(s); segure Volume+ e Volume- por ${HOLD_SECONDS}s"

# Espera os workers. O exit_phosh.sh encerra todos quando a sessao termina.
wait
exit 0
