#!/system/bin/sh
# exit_phosh.sh
# Encerra a sessao Debian Phosh, desmonta o rootfs com seguranca e devolve
# o controle para a One UI (hwcomposer -> surfaceflinger -> zygote).
#
# Versao do script (lida pelo app para confirmar atualizacao):
# SCRIPT_VERSION=2.2.0
#
# Uso: /system/bin/sh /data/local/linux/scripts/exit_phosh.sh [motivo]
# Pode ser chamado pelo enter_phosh.sh, pelo panic_button.sh ou manualmente
# via adb/root.

set -u

PATH="/data/adb/ksu/bin:/data/adb/ap/bin:/data/adb/magisk:/system/bin:/system/xbin:/vendor/bin:$PATH"
export PATH

IMG="${PHOSH_IMG:-/data/local/linux/debian-phosh.img}"
BASE="${PHOSH_BASE:-/data/local/linux}"
MNT="${PHOSH_MNT:-$BASE/mnt}"
RUN_DIR="$BASE/run"
EXIT_LOCK="$RUN_DIR/exit.lock"
REASON="${1:-manual}"

log() { printf '[%s] [exit] %s\n' "$(date '+%H:%M:%S' 2>/dev/null || echo '--:--:--')" "$*"; }

if [ "$(id -u)" != "0" ]; then
    printf '[exit] ERRO: este script precisa rodar como root (uid=0)\n' >&2
    exit 1
fi

mkdir -p "$RUN_DIR" 2>/dev/null || true

# Serializa encerramentos concorrentes (sessao + panic button, por exemplo).
_acquired=0
_i=0
while [ "$_i" -lt 30 ]; do
    if mkdir "$EXIT_LOCK" 2>/dev/null; then
        _acquired=1
        break
    fi
    sleep 1
    _i=$((_i + 1))
done
if [ "$_acquired" != "1" ]; then
    log "exit.lock antigo detectado; removendo"
    rm -rf "$EXIT_LOCK"
    mkdir "$EXIT_LOCK" 2>/dev/null || true
fi
printf '%s\n' "$$" > "$EXIT_LOCK/pid" 2>/dev/null || true

release_exit_lock() {
    _rc=$?
    rm -rf "$EXIT_LOCK" 2>/dev/null || true
    exit "$_rc"
}
trap release_exit_lock 0
trap 'exit 130' INT TERM HUP

log "iniciando retorno ao Android (motivo: $REASON)"

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
is_mounted() {
    _want="$1"
    while read -r _dev _mp _rest; do
        [ "$_mp" = "$_want" ] && return 0
    done < /proc/mounts
    return 1
}

# Encerra o watchdog do botao fisico e seus leitores de /dev/input.
kill_watchdog() {
    _self="$$"
    _parent="${PPID:-0}"
    for _p in /proc/[0-9]*; do
        [ -d "$_p" ] || continue
        _pid="${_p#/proc/}"
        [ "$_pid" = "$_self" ] && continue
        [ "$_pid" = "$_parent" ] && continue
        _cmd="$(tr '\0' ' ' < "$_p/cmdline" 2>/dev/null || true)"
        [ -n "$_cmd" ] || continue
        case "$_cmd" in
            *panic_button.sh*|*"dd if=/dev/input/event"*)
                kill "$_pid" 2>/dev/null || true
                ;;
        esac
    done
    rm -f "$RUN_DIR"/panic-*.state "$RUN_DIR"/panic-*.state.tmp "$RUN_DIR/watchdog.pid" 2>/dev/null || true
}

# Encerra todo processo cujo root do chroot seja $MNT.
kill_chroot_processes() {
    _pids=""
    for _p in /proc/[0-9]*; do
        [ -d "$_p" ] || continue
        _pid="${_p#/proc/}"
        [ "$_pid" = "$$" ] && continue
        _root="$(readlink "$_p/root" 2>/dev/null || true)"
        if [ "$_root" = "$MNT" ]; then
            _pids="$_pids $_pid"
        fi
    done

    if [ -z "$_pids" ]; then
        log "nenhum processo ativo dentro do chroot"
        return 0
    fi

    log "enviando SIGTERM aos processos do chroot:$_pids"
    for _pid in $_pids; do
        kill -TERM "$_pid" 2>/dev/null || true
    done

    _n=0
    while [ "$_n" -lt 12 ]; do
        _alive=""
        for _pid in $_pids; do
            if [ -d "/proc/$_pid" ]; then
                _alive="$_alive $_pid"
            fi
        done
        if [ -z "$_alive" ]; then
            log "processos do chroot encerrados"
            return 0
        fi
        sleep 0.3 2>/dev/null || sleep 1
        _n=$((_n + 1))
    done

    if [ -n "${_alive:-}" ]; then
        log "forcando SIGKILL nos processos restantes:$_alive"
        for _pid in $_alive; do
            kill -KILL "$_pid" 2>/dev/null || true
        done
        sleep 0.5 2>/dev/null || sleep 1
    fi
    return 0
}

# Mata qualquer processo (Android ou chroot) que ainda tenha /dev/dri/card0
# ou /dev/input/event* aberto, para liberar o DRM/input antes do unmount.
kill_fd_holders() {
    _hold=""
    for _p in /proc/[0-9]*; do
        [ -d "$_p/fd" ] || continue
        _pid="${_p#/proc/}"
        [ "$_pid" = "$$" ] && continue
        _hit=0
        for _fd in "$_p"/fd/*; do
            [ -e "$_fd" ] || continue
            _tgt="$(readlink "$_fd" 2>/dev/null || true)"
            case "$_tgt" in
                /dev/dri/card0|/dev/input/event*) _hit=1; break ;;
            esac
        done
        [ "$_hit" = "1" ] && _hold="$_hold $_pid"
    done
    if [ -z "$_hold" ]; then
        log "nenhum descritor aberto em /dev/dri/card0 ou /dev/input/event*"
        return 0
    fi
    log "fechando descritores DRM/input dos pids:$_hold"
    for _pid in $_hold; do kill -TERM "$_pid" 2>/dev/null || true; done
    sleep 1
    for _pid in $_hold; do
        [ -d "/proc/$_pid" ] && kill -KILL "$_pid" 2>/dev/null || true
    done
    return 0
}

unmount_with_retry() {
    _mp="$1"
    is_mounted "$_mp" || return 0

    log "desmontando $_mp"
    _n=0
    while [ "$_n" -lt 4 ]; do
        if umount "$_mp" 2>/dev/null; then
            return 0
        fi
        sleep 0.5 2>/dev/null || sleep 1
        _n=$((_n + 1))
    done

    # Ultimo recurso: desmontagem lazy+force, para nao deixar o Android preso.
    log "aviso: $_mp ocupado; usando umount -lf"
    umount -lf "$_mp" 2>/dev/null || true
    return 0
}

start_and_wait() {
    _svc="$1"
    _before="$(getprop "init.svc.$_svc" 2>/dev/null || true)"
    if [ "$_before" = "running" ]; then
        log "servico $_svc ja esta running"
        return 0
    fi

    log "iniciando servico Android: $_svc"
    start "$_svc" 2>/dev/null || setprop ctl.start "$_svc" 2>/dev/null || true

    _n=0
    while [ "$_n" -lt 40 ]; do
        _st="$(getprop "init.svc.$_svc" 2>/dev/null || true)"
        if [ "$_st" = "running" ]; then
            log "servico $_svc: running"
            return 0
        fi
        sleep 0.25 2>/dev/null || sleep 1
        _n=$((_n + 1))
    done

    # Segunda tentativa direta pelo init, caso o comando 'start' falhe.
    log "aviso: $_svc nao ficou running ('${_st:-?}'); tentando setprop ctl.start"
    setprop ctl.start "$_svc" 2>/dev/null || true
    _n=0
    while [ "$_n" -lt 40 ]; do
        _st="$(getprop "init.svc.$_svc" 2>/dev/null || true)"
        if [ "$_st" = "running" ]; then
            log "servico $_svc: running (2a tentativa)"
            return 0
        fi
        sleep 0.25 2>/dev/null || sleep 1
        _n=$((_n + 1))
    done

    log "ERRO: $_svc nao ficou running (estado '${_st:-desconhecido}')"
    return 1
}

# ---------------------------------------------------------------------------
# 1) Mata watchdog, agente remoto e processos do chroot
# ---------------------------------------------------------------------------
kill_watchdog
if [ -f "$RUN_DIR/remote_agent.pid" ]; then
    _rapid="$(cat "$RUN_DIR/remote_agent.pid" 2>/dev/null || true)"
    [ -n "$_rapid" ] && kill "$_rapid" 2>/dev/null || true
    rm -f "$RUN_DIR/remote_agent.pid" 2>/dev/null || true
fi
for _p in /proc/[0-9]*; do
    [ -d "$_p" ] || continue
    _pid="${_p#/proc/}"
    _cmd="$(tr '\0' ' ' < "$_p/cmdline" 2>/dev/null || true)"
    case "$_cmd" in
        *remote_agent.sh*) kill "$_pid" 2>/dev/null || true ;;
    esac
done
kill_chroot_processes
# Garante encerramento dos processos principais da sessao (SIGKILL se preciso).
for _name in phosh-session phoc seatd wireplumber pipewire pipewire-pulse; do
    pkill -TERM -x "$_name" 2>/dev/null || true
done
sleep 1
for _name in phosh-session phoc seatd wireplumber pipewire pipewire-pulse; do
    pkill -KILL -x "$_name" 2>/dev/null || true
done
kill_fd_holders

# ---------------------------------------------------------------------------
# 2) Desmonta bind-mounts e rootfs em ordem reversa da montagem
#    enter: imagem -> /dev -> /dev/pts -> /proc -> /sys
#    exit:  /sys -> /proc -> /dev/pts -> /dev -> imagem
# ---------------------------------------------------------------------------
unmount_with_retry "$MNT/home/user/AndroidDownloads"
unmount_with_retry "$MNT/tmp/run-out"
unmount_with_retry "$MNT/dev/shm"
for _fw in /system/lib/firmware /system/vendor/firmware /lib/firmware /vendor/etc /vendor/firmware; do
    unmount_with_retry "$MNT/$_fw"
done
unmount_with_retry "$MNT/sys"
unmount_with_retry "$MNT/proc"
unmount_with_retry "$MNT/dev/pts"
unmount_with_retry "$MNT/dev"
unmount_with_retry "$MNT"

sync

# ---------------------------------------------------------------------------
# 3) Libera o loop device
# ---------------------------------------------------------------------------
LOOP_DEV=""
if [ -f "$RUN_DIR/loop" ]; then
    LOOP_DEV="$(cat "$RUN_DIR/loop" 2>/dev/null || true)"
fi

if [ -n "$LOOP_DEV" ]; then
    log "liberando loop device $LOOP_DEV"
    losetup -d "$LOOP_DEV" 2>/dev/null || true
fi

# Fallback: procura qualquer loop associado a imagem, caso o arquivo de estado
# tenha se perdido.
if command -v losetup >/dev/null 2>&1; then
    losetup -a 2>/dev/null | while IFS=: read -r _loop _rest; do
        case "$_rest" in
            *"($IMG)"*)
                [ -n "$_loop" ] && losetup -d "$_loop" 2>/dev/null || true
                ;;
        esac
    done
fi

rm -f "$RUN_DIR/loop"

# ---------------------------------------------------------------------------
# 4) Devolve o display e o framework para a One UI
# ---------------------------------------------------------------------------
log "restaurando servicos graficos do Android"

# Restaura dono/modo originais dos eventos de input (podem ter sido alterados
# para dar acesso ao usuario do chroot durante a sessao Phosh).
if [ -s "$RUN_DIR/input_modes" ]; then
    log "restaurando permissoes de /dev/input"
    while read -r _im _io _in; do
        [ -n "${_in:-}" ] || continue
        [ -c "$_in" ] || continue
        chown "$_io" "$_in" 2>/dev/null || true
        chmod "$_im" "$_in" 2>/dev/null || true
    done < "$RUN_DIR/input_modes"
    rm -f "$RUN_DIR/input_modes" 2>/dev/null || true
fi

# Restaura brilho e modo do touchscreen se o botao power deixou a tela apagada.
if [ -s "$RUN_DIR/power-touchmodes" ]; then
    while read -r _ptm _pts; do
        [ -n "${_pts:-}" ] || continue
        [ -c "$_pts" ] || continue
        chmod "$_ptm" "$_pts" 2>/dev/null || true
    done < "$RUN_DIR/power-touchmodes"
fi
if [ -s "$RUN_DIR/power-brightness" ]; then
    while read -r _pbv _pbf; do
        [ -n "${_pbf:-}" ] || continue
        [ -w "$_pbf" ] 2>/dev/null || continue
        echo "$_pbv" > "$_pbf" 2>/dev/null || true
    done < "$RUN_DIR/power-brightness"
fi
rm -f "$RUN_DIR/power-touchmodes" "$RUN_DIR/power-brightness" "$RUN_DIR/power.state" 2>/dev/null || true

# Ordem estrita: HWC/composer -> 2s -> surfaceflinger -> 2s -> ctl.restart zygote.
if [ -s "$RUN_DIR/stopped_hwc" ]; then
    while IFS= read -r _svc; do
        [ -n "$_svc" ] || continue
        start_and_wait "$_svc" || true
    done < "$RUN_DIR/stopped_hwc"
fi
sleep 2
if [ -f "$RUN_DIR/needs_surfaceflinger" ] || [ "$(getprop init.svc.surfaceflinger 2>/dev/null || true)" != "running" ]; then
    start_and_wait surfaceflinger || true
fi
sleep 2
if [ -f "$RUN_DIR/needs_zygote_secondary" ]; then
    start_and_wait zygote_secondary || true
fi
log "reiniciando zygote via ctl.restart para arvore limpa do framework"
setprop ctl.restart zygote 2>/dev/null || true
if [ -f "$RUN_DIR/needs_zygote_secondary" ]; then
    setprop ctl.restart zygote_secondary 2>/dev/null || true
fi
sleep 2
if [ "$(getprop init.svc.zygote 2>/dev/null || true)" != "running" ]; then
    log "zygote nao voltou apos ctl.restart; tentando start_and_wait"
    start_and_wait zygote || true
fi

# Devolve o controle do Wi-Fi a One UI.
ip link set wlan0 up 2>/dev/null || true
rfkill unblock all 2>/dev/null || true
start wpa_supplicant 2>/dev/null || true
start vendor.wpa_supplicant 2>/dev/null || true
for _wsvc in wificond wlan_assistant vendor.wifi_hal_ext vendor.wifi_hal_legacy; do
    start "$_wsvc" 2>/dev/null || true
done
log "servicos Wi-Fi do Android religados"
# Reativa o radio Wi-Fi no Android (evita voltar com Wi-Fi desligado).
sleep 2
svc wifi enable 2>/dev/null || true
cmd wifi set-wifi-enabled enabled 2>/dev/null || true
settings put global wifi_on 1 2>/dev/null || true
log "Wi-Fi reativado no Android"

sleep 1

SF_STATE="$(getprop init.svc.surfaceflinger 2>/dev/null || true)"
ZYGOTE_STATE="$(getprop init.svc.zygote 2>/dev/null || true)"
log "estado final: surfaceflinger=${SF_STATE:-?} zygote=${ZYGOTE_STATE:-?}"

if [ "$SF_STATE" != "running" ] || [ "$ZYGOTE_STATE" != "running" ]; then
    log "AVISO: Android nao voltou completamente; nova tentativa em 2s"
    sleep 2
    [ "$(getprop init.svc.surfaceflinger 2>/dev/null || true)" = "running" ] || start_and_wait surfaceflinger || true
    [ "$(getprop init.svc.zygote 2>/dev/null || true)" = "running" ] || start_and_wait zygote || true
    sync
    SF_STATE="$(getprop init.svc.surfaceflinger 2>/dev/null || true)"
    ZYGOTE_STATE="$(getprop init.svc.zygote 2>/dev/null || true)"
    log "estado final (2a tentativa): surfaceflinger=${SF_STATE:-?} zygote=${ZYGOTE_STATE:-?}"
fi

if [ "$SF_STATE" != "running" ] || [ "$ZYGOTE_STATE" != "running" ]; then
    log "AVISO: Android nao voltou completamente. Use 'reboot' se a tela continuar preta."
    if [ "${PHOSH_REBOOT_FALLBACK:-1}" = "1" ]; then
        log "PHOSH_REBOOT_FALLBACK=1: solicitando reboot de emergencia (evita tela preta travada)"
        setprop sys.powerctl reboot 2>/dev/null || true
    fi
fi

# ---------------------------------------------------------------------------
# 5) Limpa o estado da sessao
# ---------------------------------------------------------------------------
rm -f "$RUN_DIR/needs_zygote" "$RUN_DIR/needs_zygote_secondary" \
      "$RUN_DIR/needs_surfaceflinger" "$RUN_DIR/stopped_hwc" \
      "$RUN_DIR/trigger" "$RUN_DIR/input_modes" 2>/dev/null || true
rm -f "$RUN_DIR"/panic-*.state "$RUN_DIR"/panic-*.state.tmp 2>/dev/null || true

# Libera o wakelock do kernel.
echo "phosh_dualboot" > /sys/power/wake_unlock 2>/dev/null || true
# Restaura governor padrao para economia de bateria.
for _g in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do
    [ -w "$_g" ] && echo schedutil > "$_g" 2>/dev/null || true
done

log "retorno ao Android concluido"
# Restaura afinidade do framework (pode ter sido restrita aos nucleos 0-5).
for _ap in $(pidof zygote zygote64 system_server 2>/dev/null); do
    taskset -ap ff "$_ap" >/dev/null 2>&1 || true
done

exit 0
