#!/system/bin/sh
# enter_phosh.sh
# Executado como root (KernelSU) para assumir o hardware e iniciar o Phosh
# nativo em DRM/KMS. O Android (zygote/surfaceflinger/hwcomposer) e parado
# antes da sessao e restaurado por exit_phosh.sh ao final.
#
# Uso: /system/bin/sh /data/local/linux/scripts/enter_phosh.sh
#      (a saida padrao/erro deve ser redirecionada para um log pelo chamador)

set -u

PATH="/data/adb/ksu/bin:/data/adb/ap/bin:/data/adb/magisk:/system/bin:/system/xbin:/vendor/bin:$PATH"
export PATH

IMG="${PHOSH_IMG:-/data/local/linux/debian-phosh.img}"
BASE="${PHOSH_BASE:-/data/local/linux}"
MNT="${PHOSH_MNT:-$BASE/mnt}"
RUN_DIR="$BASE/run"
LOCK_DIR="$BASE/.phoshdualboot.lock"

case "$0" in
    */*) SCRIPT_DIR="${0%/*}" ;;
    *)   SCRIPT_DIR="." ;;
esac
[ -n "$SCRIPT_DIR" ] || SCRIPT_DIR="/"
EXIT_SCRIPT="$SCRIPT_DIR/exit_phosh.sh"
PANIC_SCRIPT="$SCRIPT_DIR/panic_button.sh"

log() { printf '[%s] [enter] %s\n' "$(date '+%H:%M:%S' 2>/dev/null || echo '--:--:--')" "$*"; }
die() { log "ERRO: $*"; exit 1; }

# ---------------------------------------------------------------------------
# Limpeza / montagens
# ---------------------------------------------------------------------------
MOUNTED_IMG=0
MOUNTED_DEV=0
MOUNTED_DEVPTS=0
MOUNTED_PROC=0
MOUNTED_SYS=0
MOUNTED_ANDROID_DOWNLOADS=0
LOOP_DEV=""
SERVICES_STOPPED=0
CLEANED=0

is_mounted() {
    _want="$1"
    while read -r _dev _mp _rest; do
        [ "$_mp" = "$_want" ] && return 0
    done < /proc/mounts
    return 1
}

umount_one() {
    _mp="$1"
    is_mounted "$_mp" || return 0
    if umount "$_mp" 2>/dev/null; then
        return 0
    fi
    sleep 1
    if umount "$_mp" 2>/dev/null; then
        return 0
    fi
    log "aviso: usando umount -lf em $_mp"
    umount -lf "$_mp" 2>/dev/null || true
}

detach_loop() {
    if [ -n "$LOOP_DEV" ]; then
        if losetup -d "$LOOP_DEV" 2>/dev/null; then
            log "loop liberado: $LOOP_DEV"
        fi
        LOOP_DEV=""
    fi
}

unmount_own_mounts() {
    # Ordem reversa da montagem: sys, proc, dev/pts, dev, imagem.
    if [ "$MOUNTED_SYS" = 1 ]; then umount_one "$MNT/sys"; MOUNTED_SYS=0; fi
    if [ "$MOUNTED_PROC" = 1 ]; then umount_one "$MNT/proc"; MOUNTED_PROC=0; fi
    if [ "$MOUNTED_DEVPTS" = 1 ]; then umount_one "$MNT/dev/pts"; MOUNTED_DEVPTS=0; fi
    if [ "$MOUNTED_DEV" = 1 ]; then umount_one "$MNT/dev"; MOUNTED_DEV=0; fi
    if [ "$MOUNTED_ANDROID_DOWNLOADS" = 1 ]; then umount_one "$MNT/home/user/AndroidDownloads"; MOUNTED_ANDROID_DOWNLOADS=0; fi
    if [ "$MOUNTED_IMG" = 1 ]; then umount_one "$MNT"; MOUNTED_IMG=0; fi
    detach_loop
}

cleanup() {
    _rc=$?
    trap - 0 INT TERM HUP
    if [ "$CLEANED" = 1 ]; then
        exit "$_rc"
    fi
    CLEANED=1

    if [ "$SERVICES_STOPPED" = 1 ] && [ -f "$EXIT_SCRIPT" ]; then
        log "cleanup: restaurando Android via exit_phosh.sh"
        /system/bin/sh "$EXIT_SCRIPT" enter-exit || true
    else
        unmount_own_mounts
    fi

    rm -rf "$LOCK_DIR" 2>/dev/null || true
    exit "$_rc"
}
trap cleanup 0
trap 'exit 130' INT TERM HUP

# ---------------------------------------------------------------------------
# Pre-requisitos (nada do Android foi parado ainda)
# ---------------------------------------------------------------------------
[ "$(id -u)" = "0" ] || die "este script precisa rodar como root (uid=0)"

[ -f "$IMG" ] || die "imagem nao encontrada: $IMG"
[ -c /dev/dri/card0 ] || die "/dev/dri/card0 nao existe (DRM/KMS indisponivel)"
if ! ls /dev/input/event* >/dev/null 2>&1; then
    die "nenhum dispositivo /dev/input/event* encontrado"
fi

[ -f "$EXIT_SCRIPT" ] || die "script ausente: $EXIT_SCRIPT"
[ -f "$PANIC_SCRIPT" ] || die "script ausente: $PANIC_SCRIPT"

for tool in losetup mount umount chroot unshare getprop stop start; do
    command -v "$tool" >/dev/null 2>&1 || die "comando ausente no Android: $tool"
done

log "PhoshDualBoot: entrando em Debian Phosh (DRM/KMS nativo)"
log "imagem: $IMG"

mkdir -p "$BASE" "$RUN_DIR" || die "nao foi possivel criar $RUN_DIR"

# Lock contra duas sessoes simultaneas. Lock de processo morto e reciclado.
if ! mkdir "$LOCK_DIR" 2>/dev/null; then
    _oldpid="$(cat "$LOCK_DIR/pid" 2>/dev/null || true)"
    if [ -n "$_oldpid" ] && kill -0 "$_oldpid" 2>/dev/null; then
        _cmd="$(tr '\0' ' ' < "/proc/$_oldpid/cmdline" 2>/dev/null || true)"
        case "$_cmd" in
            *enter_phosh.sh*|*oneos_switch.sh*|*phosh*)
                die "outra sessao do PhoshDualBoot ja esta ativa (pid $_oldpid)"
                ;;
            *)
                log "aviso: lock antigo pertence a pid $_oldpid (nao parece sessao Phosh); removendo"
                ;;
        esac
    fi
    log "removendo lock antigo"
    rm -rf "$LOCK_DIR"
    mkdir "$LOCK_DIR" || die "nao foi possivel criar o lock"
fi
printf '%s\n' "$$" > "$LOCK_DIR/pid"

# Espera um encerramento anterior terminar de desmontar.
if [ -d "$RUN_DIR/exit.lock" ]; then
    log "aguardando um encerramento anterior..."
    _i=0
    while [ -d "$RUN_DIR/exit.lock" ] && [ "$_i" -lt 20 ]; do
        sleep 1
        _i=$((_i + 1))
    done
    if [ -d "$RUN_DIR/exit.lock" ]; then
        log "aviso: removendo exit.lock antigo"
        rm -rf "$RUN_DIR/exit.lock"
    fi
fi

rm -f "$RUN_DIR/needs_zygote" "$RUN_DIR/needs_zygote_secondary" \
      "$RUN_DIR/needs_surfaceflinger" "$RUN_DIR/stopped_hwc" \
      "$RUN_DIR/running_services.tmp" "$RUN_DIR/loop" "$RUN_DIR/trigger" \
      "$RUN_DIR/watchdog.pid" "$RUN_DIR"/panic-*.state "$RUN_DIR"/panic-*.state.tmp 2>/dev/null || true

if is_mounted "$MNT"; then
    die "$MNT ja esta montado. Execute exit_phosh.sh antes de entrar novamente."
fi

# ---------------------------------------------------------------------------
# Montagem do rootfs Debian
# ---------------------------------------------------------------------------
mkdir -p "$MNT" || die "nao foi possivel criar $MNT"

LOOP_DEV="$(losetup -f --show "$IMG" 2>/dev/null)" || LOOP_DEV=""
[ -n "$LOOP_DEV" ] || die "nenhum loop device livre para $IMG"
printf '%s\n' "$LOOP_DEV" > "$RUN_DIR/loop"
log "loop device: $LOOP_DEV"

mount -t ext4 -o rw,noatime,nodiratime "$LOOP_DEV" "$MNT" \
    || die "falha ao montar $IMG (ext4)"
MOUNTED_IMG=1

[ -d "$MNT/etc" ] && [ -d "$MNT/usr" ] || die "$MNT nao parece um rootfs Debian"

log "aplicando bind-mounts (/dev, /dev/pts, /proc, /sys)"
mkdir -p "$MNT/dev" "$MNT/dev/pts" "$MNT/proc" "$MNT/sys"
mount --bind /dev "$MNT/dev" 2>/dev/null || mount -o bind /dev "$MNT/dev" \
    || die "falha no bind de /dev"
MOUNTED_DEV=1

mount --bind /dev/pts "$MNT/dev/pts" 2>/dev/null || mount -o bind /dev/pts "$MNT/dev/pts" \
    || die "falha no bind de /dev/pts"
MOUNTED_DEVPTS=1

mount --bind /proc "$MNT/proc" 2>/dev/null || mount -o bind /proc "$MNT/proc" \
    || die "falha no bind de /proc"
MOUNTED_PROC=1

mount --bind /sys "$MNT/sys" 2>/dev/null || mount -o bind /sys "$MNT/sys" \
    || die "falha no bind de /sys"
MOUNTED_SYS=1

# DNS funcional dentro do chroot (o /etc/resolv.conf da imagem pode ser symlink).
log "injetando DNS em /etc/resolv.conf"
if [ -L "$MNT/etc/resolv.conf" ]; then
    rm -f "$MNT/etc/resolv.conf"
fi
printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\n' > "$MNT/etc/resolv.conf" \
    || die "falha ao escrever resolv.conf"

if [ -f "$MNT/etc/hosts" ]; then
    grep -qE '^127\.0\.0\.1[[:space:]].*localhost' "$MNT/etc/hosts" 2>/dev/null \
        || printf '127.0.0.1 localhost\n' >> "$MNT/etc/hosts"
else
    printf '127.0.0.1 localhost\n' > "$MNT/etc/hosts"
fi

# Runtime do usuario e socket do seatd ficam no proprio rootfs.
mkdir -p "$MNT/run/user/1000" "$MNT/tmp"
chown 1000:1000 "$MNT/run/user/1000" 2>/dev/null \
    || die "chown 1000:1000 em /run/user/1000 falhou (uid 1000 existe na imagem?)"
chmod 0700 "$MNT/run/user/1000" || die "chmod 0700 em /run/user/1000 falhou"
chmod 1777 "$MNT/tmp" 2>/dev/null || true
rm -f "$MNT/run/seatd.sock" 2>/dev/null || true

# Valida o chroot antes de interromper a One UI.
log "validando usuario e binarios dentro do chroot"
if [ ! -x "$MNT/usr/bin/id" ] && [ ! -x "$MNT/bin/id" ]; then
    die "binario /usr/bin/id nao encontrado na imagem montada ($MNT)."
fi
# Usa PATH limpo de Debian (o PATH do Android nao inclui /usr/sbin etc.)
if ! chroot "$MNT" /usr/bin/env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin /usr/bin/id user >/dev/null 2>&1   && ! chroot "$MNT" /usr/bin/env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin /bin/id user >/dev/null 2>&1; then
    log "diagnostico: falha ao executar 'id user' dentro do chroot"
    ls -la "$MNT/usr/bin/id" "$MNT/bin/id" 2>&1 | while IFS= read -r _l; do log "diag: $_l"; done || true
    chroot "$MNT" /usr/bin/env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin /usr/bin/id user 2>&1 | tail -5 | while IFS= read -r _l; do log "diag(id): $_l"; done || true
    die "usuario 'user' nao encontrado/nao validavel na imagem. Rode prepare_rootfs.sh na VPS."
fi

_missing=""
for _b in /usr/sbin/seatd /usr/bin/phosh-session /usr/bin/phoc; do
    if [ ! -e "$MNT$_b" ] && [ ! -L "$MNT$_b" ]; then
        _missing="$_missing $_b"
    fi
done
if [ -n "$_missing" ]; then
    log "diagnostico: binarios ausentes no rootfs montado ($MNT):$_missing"
    ls -la "$MNT/usr/sbin/seatd" "$MNT/usr/bin/phosh-session" "$MNT/usr/bin/phoc" 2>&1 | while IFS= read -r _l; do log "diag: $_l"; done || true
    die "seatd/phosh-session/phoc ausentes na imagem (verifique se importou a imagem corrigida)."
fi

# Verifica tambem via chroot+PATH (o que realmente importa em execucao).
# IMPORTANTE: usar PATH limpo de Debian; o PATH do Android (herdado pelo chroot)
# nao inclui /usr/sbin e faz o command -v falhar mesmo com os binarios presentes.
if ! chroot "$MNT" /usr/bin/env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin /bin/sh -c 'command -v seatd >/dev/null 2>&1 && command -v phosh-session >/dev/null 2>&1 && command -v phoc >/dev/null 2>&1'; then
    log "diagnostico: binarios existem no rootfs, mas nao foram encontrados/executados via chroot com PATH Debian"
    chroot "$MNT" /usr/bin/env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin /bin/sh -c 'echo "diag(path): PATH=$PATH"; for c in seatd phosh-session phoc; do command -v "$c" || echo "diag(missing-in-path): $c"; done; ls -la /usr/sbin/seatd /usr/bin/phosh-session /usr/bin/phoc 2>&1' 2>&1 | while IFS= read -r _l; do log "$_l"; done || true
    die "falha ao validar seatd/phosh-session/phoc dentro do chroot (ambiente/execucao). Veja o log acima."
fi
log "rootfs validado"

# Compartilha a pasta de downloads do Android sem gastar espaco extra.
if [ -d /sdcard/Download ]; then
    mkdir -p "$MNT/home/user" 2>/dev/null || true
    mkdir -p "$MNT/home/user/AndroidDownloads" 2>/dev/null || true
    chown 1000:1000 "$MNT/home/user/AndroidDownloads" 2>/dev/null || true
    chmod 0755 "$MNT/home/user/AndroidDownloads" 2>/dev/null || true
    if ! is_mounted "$MNT/home/user/AndroidDownloads"; then
        if mount --bind /sdcard/Download "$MNT/home/user/AndroidDownloads" 2>/dev/null \
           || mount -o bind /sdcard/Download "$MNT/home/user/AndroidDownloads" 2>/dev/null; then
            MOUNTED_ANDROID_DOWNLOADS=1
            log "bind de /sdcard/Download -> /home/user/AndroidDownloads ativo"
        else
            log "aviso: nao foi possivel montar /sdcard/Download no chroot"
        fi
    fi
else
    log "aviso: /sdcard/Download nao existe; compartilhamento desativado"
fi

# ---------------------------------------------------------------------------
# Para o Android e libera o DRM Master
# ---------------------------------------------------------------------------
stop_and_wait() {
    _svc="$1"
    log "parando servico Android: $_svc"
    stop "$_svc" 2>/dev/null || true
    _n=0
    while [ "$_n" -lt 25 ]; do
        _st="$(getprop "init.svc.$_svc" 2>/dev/null || true)"
        if [ -z "$_st" ] || [ "$_st" = "stopped" ]; then
            return 0
        fi
        sleep 0.2 2>/dev/null || sleep 1
        _n=$((_n + 1))
    done
    log "aviso: $_svc ainda reporta estado '$_st'"
    return 0
}

log "salvando estado dos servicos graficos do Android"
if [ "$(getprop init.svc.zygote 2>/dev/null || true)" = "running" ]; then
    : > "$RUN_DIR/needs_zygote"
fi
if [ "$(getprop init.svc.zygote_secondary 2>/dev/null || true)" = "running" ]; then
    : > "$RUN_DIR/needs_zygote_secondary"
fi
if [ "$(getprop init.svc.surfaceflinger 2>/dev/null || true)" = "running" ]; then
    : > "$RUN_DIR/needs_surfaceflinger"
fi

# Descobre dinamicamente servicos de HWComposer/Composer em execucao.
getprop 2>/dev/null \
    | sed -n 's/^[[:space:]]*\[init\.svc\.\([^]]*\)\]:[[:space:]]*\[running\][[:space:]]*$/\1/p' \
    > "$RUN_DIR/running_services.tmp" || true

while IFS= read -r _svc; do
    [ -n "$_svc" ] || continue
    case "$_svc" in
        *hwcomposer*|*composer*)
            printf '%s\n' "$_svc" >> "$RUN_DIR/stopped_hwc"
            ;;
    esac
done < "$RUN_DIR/running_services.tmp"
rm -f "$RUN_DIR/running_services.tmp"

if [ -s "$RUN_DIR/stopped_hwc" ]; then
    log "servicos de compositor grafico encontrados: $(tr '\n' ' ' < "$RUN_DIR/stopped_hwc")"
fi

SERVICES_STOPPED=1

# Para o compositor primeiro (libera DRM master). Mantemos zygote por padrao
# porque parar o framework pode causar reboot em alguns Samsung/One UI.
# Defina PHOSH_STOP_ZYGOTE=1 apenas para teste se precisar liberar mais memoria.
if [ -s "$RUN_DIR/stopped_hwc" ]; then
    while IFS= read -r _svc; do
        [ -n "$_svc" ] || continue
        stop_and_wait "$_svc"
    done < "$RUN_DIR/stopped_hwc"
fi
if [ -f "$RUN_DIR/needs_surfaceflinger" ]; then
    stop_and_wait surfaceflinger
fi
if [ "${PHOSH_STOP_ZYGOTE:-0}" = "1" ]; then
    log "PHOSH_STOP_ZYGOTE=1: parando zygote (modo agressivo)"
    if [ -f "$RUN_DIR/needs_zygote_secondary" ]; then
        stop_and_wait zygote_secondary
    fi
    if [ -f "$RUN_DIR/needs_zygote" ]; then
        stop_and_wait zygote
    fi
else
    log "mantendo zygote ativo (padrao seguro); defina PHOSH_STOP_ZYGOTE=1 para modo agressivo"
fi

# Da tempo para o kernel fechar os FDs de DRM e encerrar os processos.
sleep 1
sync
log "Android grafico parado; DRM/KMS livre para o Phosh"

# ---------------------------------------------------------------------------
# Watchdog do botao fisico (Volume Up + Volume Down por 5 segundos)
# ---------------------------------------------------------------------------
log "iniciando watchdog de panic button"
rm -f "$RUN_DIR"/panic-*.state "$RUN_DIR"/panic-*.state.tmp "$RUN_DIR/trigger" 2>/dev/null || true
/system/bin/sh "$PANIC_SCRIPT" &
WATCHDOG_PID=$!
printf '%s\n' "$WATCHDOG_PID" > "$RUN_DIR/watchdog.pid"
log "watchdog pid=$WATCHDOG_PID (segure Volume+ e Volume- por 5s para voltar ao Android)"

# ---------------------------------------------------------------------------
# Sessao grafica: namespace de PID + chroot + seatd + dbus + phosh-session
# ---------------------------------------------------------------------------
log "iniciando sessao Phosh (WLR_BACKENDS=drm, WLR_DRM_DEVICES=/dev/dri/card0)"

# Sinal de vida durante a troca (evita "tela preta misteriosa")
if command -v cmd >/dev/null 2>&1; then
    cmd vibrator vibrate 120 >/dev/null 2>&1 || true
fi

cat > "$MNT/tmp/phosh-inner.sh" <<'INNER_EOF'
set -u
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export HOME=/root
export LANG=C.UTF-8

log_inner() { printf '[%s] [chroot] %s\n' "$(date '+%H:%M:%S' 2>/dev/null || echo '--:--:--')" "$*"; }

# Quando nao ha --mount-proc, garante /proc util dentro do PID namespace.
if ! grep -q ' /proc proc ' /proc/mounts 2>/dev/null; then
    mount -t proc proc /proc 2>/dev/null || true
fi

mkdir -p /run/user/1000 /run
chown 1000:1000 /run/user/1000
chmod 0700 /run/user/1000
rm -f /run/seatd.sock /run/seatd.sock.lock

SEATD_BIN="$(command -v seatd 2>/dev/null || true)"
if [ -z "$SEATD_BIN" ]; then
    echo "[chroot] ERRO: seatd nao instalado na imagem" >&2
    exit 1
fi

# O Android nao possui VTs: SEATD_VTBOUND=0 evita tentativas de abrir /dev/tty*.
# O socket e /run/seatd.sock (caminho fixo de compilacao do seatd Debian).
SEATD_VTBOUND=0 "$SEATD_BIN" -u user -g video > /var/log/seatd.log 2>&1 &
SEATD_PID=$!
log_inner "seatd iniciado (pid $SEATD_PID)"

_n=0
while [ "$_n" -lt 50 ]; do
    if [ -S /run/seatd.sock ]; then
        break
    fi
    if ! kill -0 "$SEATD_PID" 2>/dev/null; then
        break
    fi
    sleep 0.1
    _n=$((_n + 1))
done

if [ ! -S /run/seatd.sock ]; then
    log_inner "ERRO: seatd nao criou /run/seatd.sock"
    cat /var/log/seatd.log 2>/dev/null || true
    kill "$SEATD_PID" 2>/dev/null || true
    wait "$SEATD_PID" 2>/dev/null || true
    exit 1
fi

# O socket precisa pertencer a user:video para o libseat do usuario conectar.
chown user:video /run/seatd.sock 2>/dev/null || true
chmod 0660 /run/seatd.sock 2>/dev/null || true
log_inner "seatd pronto em /run/seatd.sock"

# Captura logs da sessao para diagnostico
mkdir -p /var/log /run
touch /var/log/phosh-session.log /var/log/seatd.log

su -s /bin/bash user -c '
export HOME=/home/user
export USER=user
export LOGNAME=user
export XDG_RUNTIME_DIR=/run/user/1000
export XDG_SESSION_TYPE=wayland
export XDG_CURRENT_DESKTOP=Phosh:GNOME
export LIBSEAT_BACKEND=seatd
export WLR_BACKENDS=drm
export WLR_DRM_DEVICES=/dev/dri/card0
export NO_AT_BRIDGE=1
export QT_QPA_PLATFORM=wayland
export SDL_VIDEODRIVER=wayland
export MOZ_ENABLE_WAYLAND=1
# ajuda em alguns dispositivos/ambientes sem /dev/tty
export WLR_LIBINPUT_NO_DEVICES=0
exec dbus-run-session -- phosh-session > /var/log/phosh-session.log 2>&1
'
SESSION_RC=$?
log_inner "phosh-session terminou (rc=$SESSION_RC)"
log_inner "--- seatd.log (tail) ---"
tail -60 /var/log/seatd.log 2>/dev/null || true
log_inner "--- phosh-session.log (tail) ---"
tail -120 /var/log/phosh-session.log 2>/dev/null || true

kill "$SEATD_PID" 2>/dev/null || true
wait "$SEATD_PID" 2>/dev/null || true
exit "$SESSION_RC"
INNER_EOF
chmod 0755 "$MNT/tmp/phosh-inner.sh"

# Compatibilidade: unshare varia muito no Android (toybox/busybox/util-linux).
# Tentamos modos em ordem de preferencia; /proc ja esta bind-mounted no chroot.
SESSION_RC=1
UNSHARE_BIN=""
UNSHARE_PREFIX=""
# Prefere busybox unshare quando disponivel (toybox pode rejeitar flags).
if command -v busybox >/dev/null 2>&1 && busybox unshare --help >/dev/null 2>&1; then
    UNSHARE_BIN="busybox"
    UNSHARE_PREFIX="busybox unshare"
elif command -v unshare >/dev/null 2>&1; then
    UNSHARE_BIN="unshare"
    UNSHARE_PREFIX="unshare"
fi

_unshare_mode="none"
if [ -n "$UNSHARE_PREFIX" ]; then
    if $UNSHARE_PREFIX --help 2>&1 | grep -q -e '--mount-proc' && $UNSHARE_PREFIX --pid --fork --mount-proc /system/bin/sh -c 'exit 0' >/dev/null 2>&1; then
        _unshare_mode="pid-fork-mountproc"
    elif $UNSHARE_PREFIX --pid --fork /system/bin/sh -c 'exit 0' >/dev/null 2>&1; then
        _unshare_mode="pid-fork"
    elif $UNSHARE_PREFIX -p -f /system/bin/sh -c 'exit 0' >/dev/null 2>&1; then
        _unshare_mode="pid-fork-short"
    elif $UNSHARE_PREFIX --pid /system/bin/sh -c 'exit 0' >/dev/null 2>&1; then
        _unshare_mode="pid"
    elif $UNSHARE_PREFIX -p /system/bin/sh -c 'exit 0' >/dev/null 2>&1; then
        _unshare_mode="pid-short"
    else
        _unshare_mode="none"
    fi
fi
log "unshare selecionado: ${UNSHARE_PREFIX:-nenhum}; modo=$_unshare_mode"

case "$_unshare_mode" in
    pid-fork-mountproc)
        $UNSHARE_PREFIX --pid --fork --mount-proc chroot "$MNT" /bin/bash /tmp/phosh-inner.sh
        SESSION_RC=$?
        ;;
    pid-fork)
        $UNSHARE_PREFIX --pid --fork chroot "$MNT" /bin/bash /tmp/phosh-inner.sh
        SESSION_RC=$?
        ;;
    pid-fork-short)
        $UNSHARE_PREFIX -p -f chroot "$MNT" /bin/bash /tmp/phosh-inner.sh
        SESSION_RC=$?
        ;;
    pid)
        $UNSHARE_PREFIX --pid chroot "$MNT" /bin/bash /tmp/phosh-inner.sh
        SESSION_RC=$?
        ;;
    pid-short)
        $UNSHARE_PREFIX -p chroot "$MNT" /bin/bash /tmp/phosh-inner.sh
        SESSION_RC=$?
        ;;
    none)
        log "aviso: unshare indisponivel/incompativel; iniciando sem PID namespace"
        chroot "$MNT" /bin/bash /tmp/phosh-inner.sh
        SESSION_RC=$?
        ;;
esac
# Copia logs para fora do chroot (facil de coletar pelo diag)
mkdir -p "$RUN_DIR" 2>/dev/null || true
cp -f "$MNT/var/log/seatd.log" "$RUN_DIR/seatd.log" 2>/dev/null || true
cp -f "$MNT/var/log/phosh-session.log" "$RUN_DIR/phosh-session.log" 2>/dev/null || true
rm -f "$MNT/tmp/phosh-inner.sh" 2>/dev/null || true

log "sessao Phosh encerrada (rc=$SESSION_RC); restaurando Android"
if /system/bin/sh "$EXIT_SCRIPT" natural; then
    SERVICES_STOPPED=0
    MOUNTED_IMG=0
    MOUNTED_DEV=0
    MOUNTED_DEVPTS=0
    MOUNTED_PROC=0
    MOUNTED_SYS=0
    LOOP_DEV=""
fi

exit "$SESSION_RC"
