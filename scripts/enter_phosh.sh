#!/system/bin/sh
# enter_phosh.sh
# Executado como root (KernelSU) para assumir o hardware e iniciar o Phosh
# nativo em DRM/KMS. O Android (zygote/surfaceflinger/hwcomposer) e parado
# antes da sessao e restaurado por exit_phosh.sh ao final.
#
# Versao do script (lida pelo app para confirmar atualizacao):
# SCRIPT_VERSION=2.14.3
#
# Uso: /system/bin/sh /data/local/linux/scripts/enter_phosh.sh
#      (a saida padrao/erro deve ser redirecionada para um log pelo chamador)

set -u

PATH="/data/adb/ksu/bin:/data/adb/ap/bin:/data/adb/magisk:/system/bin:/system/xbin:/vendor/bin:$PATH"
export PATH

IMG="${PHOSH_IMG:-/data/local/linux/debian-phosh.img}"
BASE="${PHOSH_BASE:-/data/local/linux}"
MNT="${PHOSH_MNT:-$BASE/mnt}"
# Foco exclusivo em Phosh (GNOME Mobile / Adwaita).
SELECTED_DE="phosh"
log "ambiente grafico selecionado: $SELECTED_DE (Phosh-only)"
RUN_DIR="$BASE/run"
LOCK_DIR="$BASE/.phoshdualboot.lock"

# Log remoto: a VPS recebe POST/PUT em REPORT_URL somente com token.
# Os logs ficam fora da pasta publica do servidor.
REPORT_URL="${PHOSH_REPORT_URL:-http://163.176.170.31:8080/}"
REPORT_TOKEN="${PHOSH_REPORT_TOKEN:-49ae688e43baec746d5e939d7667bdef}"
export PHOSH_REPORT_URL="$REPORT_URL"
export PHOSH_REPORT_TOKEN="$REPORT_TOKEN"
_MODEL_SAFE="$(getprop ro.product.model 2>/dev/null | tr -c 'A-Za-z0-9._-' '_')"
[ -n "$_MODEL_SAFE" ] || _MODEL_SAFE="device"
REPORT_ID="${PHOSH_REPORT_ID:-phoshdualboot-${_MODEL_SAFE}-$(date +%Y%m%d-%H%M%S 2>/dev/null || echo boot)}"
export PHOSH_REPORT_ID="$REPORT_ID"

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
MOUNTED_SHM=0
MOUNTED_RUNOUT=0
MOUNTED_RUNSCRIPTS=0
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
    if [ "$MOUNTED_RUNOUT" = 1 ]; then umount_one "$MNT/tmp/run-out"; MOUNTED_RUNOUT=0; fi
    if [ "$MOUNTED_RUNSCRIPTS" = 1 ]; then umount_one "$MNT/tmp/run-scripts"; MOUNTED_RUNSCRIPTS=0; fi
    if [ "$MOUNTED_SHM" = 1 ]; then umount_one "$MNT/dev/shm"; MOUNTED_SHM=0; fi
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
    if [ -n "${_CPU_WATCHER_PID:-}" ]; then
        kill "$_CPU_WATCHER_PID" 2>/dev/null || true
    fi
    if [ -n "${_CPU_AFFINITY_PID:-}" ]; then
        kill "$_CPU_AFFINITY_PID" 2>/dev/null || true
    fi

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
chmod 1777 "$RUN_DIR" 2>/dev/null || true
# Checkpoint de segurança: backup de scripts/configs conhecidos como bons.
_CHK="$BASE/checkpoint_backup"
mkdir -p "$_CHK" 2>/dev/null || true
for _f in "$BASE/scripts/enter_phosh.sh" "$BASE/scripts/exit_phosh.sh" "$BASE/scripts/phosh_diag.sh"; do
    [ -f "$_f" ] && cp -f "$_f" "$_CHK/" 2>/dev/null || true
done
cp -f "$IMG" "$_CHK/debian-phosh.img.bak" 2>/dev/null || true
log "checkpoint de segurança salvo em $_CHK"

# Lock contra duas sessoes simultaneas. Lock de processo morto e reciclado.
if ! mkdir "$LOCK_DIR" 2>/dev/null; then
    _oldpid="$(cat "$LOCK_DIR/pid" 2>/dev/null || true)"
    if [ -n "$_oldpid" ] && kill -0 "$_oldpid" 2>/dev/null; then
        _cmd="$(tr '\0' ' ' < "/proc/$_oldpid/cmdline" 2>/dev/null || true)"
        case "$_cmd" in
            *enter_phosh.sh*|*oneos_switch.sh*)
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
    _epid="$(cat "$RUN_DIR/exit.lock/pid" 2>/dev/null || true)"
    if [ -n "$_epid" ] && ! kill -0 "$_epid" 2>/dev/null; then
        log "removendo exit.lock de processo morto (pid $_epid)"
        rm -rf "$RUN_DIR/exit.lock"
    else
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

# Firmware do Android (Wi-Fi/Bluetooth/audio) disponivel no chroot.
if [ -d /vendor/firmware ]; then
    mkdir -p "$MNT/vendor/firmware" 2>/dev/null || true
    mount --bind /vendor/firmware "$MNT/vendor/firmware" 2>/dev/null || mount -o bind /vendor/firmware "$MNT/vendor/firmware" 2>/dev/null || true
fi
if [ -d /vendor/etc ]; then
    mkdir -p "$MNT/vendor/etc" 2>/dev/null || true
    mount --bind /vendor/etc "$MNT/vendor/etc" 2>/dev/null || mount -o bind /vendor/etc "$MNT/vendor/etc" 2>/dev/null || true
fi
# Firmware adicional (MediaTek costuma em /lib/firmware ou /system/vendor/firmware).
for _fw in /lib/firmware /system/vendor/firmware /system/lib/firmware; do
    [ -d "$_fw" ] || continue
    _rel="${_fw#/}"
    mkdir -p "$MNT/$_rel" 2>/dev/null || true
    mount --bind "$_fw" "$MNT/$_rel" 2>/dev/null || mount -o bind "$_fw" "$MNT/$_rel" 2>/dev/null || true
done

# /dev/shm dedicado para buffers wl_shm do Wayland (evita travamento apos ~5 min).
mkdir -p "$MNT/dev/shm" 2>/dev/null || true
if ! mountpoint -q "$MNT/dev/shm" 2>/dev/null; then
    if mount -t tmpfs -o size=512M,mode=1777,noatime tmpfs "$MNT/dev/shm" 2>/dev/null; then
        MOUNTED_SHM=1
        log "dev/shm montado como tmpfs (512M)"
    else
        log "aviso: nao foi possivel montar dev/shm; seguindo sem"
    fi
else
    MOUNTED_SHM=1
fi

# Bind de RUN_DIR para o chroot (permite copiar logs da sessao ao vivo).
mkdir -p "$MNT/tmp/run-out" 2>/dev/null || true
if ! mountpoint -q "$MNT/tmp/run-out" 2>/dev/null; then
    if mount --bind "$RUN_DIR" "$MNT/tmp/run-out" 2>/dev/null; then
        MOUNTED_RUNOUT=1
    elif mount -o bind "$RUN_DIR" "$MNT/tmp/run-out" 2>/dev/null; then
        MOUNTED_RUNOUT=1
    else
        log "aviso: nao foi possivel montar run-out no chroot"
    fi
fi
# Bind de scripts para o chroot (permite acesso ao exit_phosh.sh de dentro).
mkdir -p "$MNT/tmp/run-scripts" 2>/dev/null || true
if ! mountpoint -q "$MNT/tmp/run-scripts" 2>/dev/null; then
    if mount --bind "$BASE/scripts" "$MNT/tmp/run-scripts" 2>/dev/null; then
        MOUNTED_RUNSCRIPTS=1
    elif mount -o bind "$BASE/scripts" "$MNT/tmp/run-scripts" 2>/dev/null; then
        MOUNTED_RUNSCRIPTS=1
    else
        log "aviso: nao foi possivel montar run-scripts no chroot"
        MOUNTED_RUNSCRIPTS=0
    fi
else
    MOUNTED_RUNSCRIPTS=1
fi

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

# Instala UCM (Use Case Manager) para audio MT6789/MT6366 (alto-falante).
_UCM="$MNT/usr/share/alsa/ucm2/MediaTek/mt6789-mt6366"
mkdir -p "$_UCM" "$MNT/etc/alsa/conf.d" 2>/dev/null || true
cat > "$_UCM/mt6789-mt6366.conf" <<'UCMCONF'
Syntax 4
LibraryConfig.tablet.SubstiConfig {
    pcm.tablet_speaker {
        type hw
        card "${CardId}"
        device 0
        drain_silence 0
    }
}
SectionUseCase."HiFi" {
    File "/MediaTek/mt6789-mt6366/HiFi.conf"
    Comment "Tablet speakers and microphone"
}
BootSequence [
    cset "name='Ext_Speaker_Amp Switch' off"
    cset "name='LOL Mux' Open"
    cset "name='HPL Mux' Open"
    cset "name='HPR Mux' Open"
    cset "name='RCV Mux' Open"
]
UCMCONF
cat > "$_UCM/HiFi.conf" <<'UCMHIFI'
SectionVerb {
    EnableSequence [
        cset "name='ADDA_DL_CH1 DL1_CH1' on"
        cset "name='ADDA_DL_CH2 DL1_CH2' on"
        cset "name='ADDA_UL_Mux' MTKAIF"
        cset "name='Mic Type Mux' ACC"
        cset "name='PGA1 Volume' 4"
        cset "name='PGA2 Volume' 4"
        cset "name='PGA L Mux' AIN0"
        cset "name='PGA R Mux' AIN0"
        cset "name='ADC L Mux' Left Preamplifier"
        cset "name='ADC R Mux' Right Preamplifier"
        cset "name='UL1_CH1 ADDA_UL_CH1' on"
        cset "name='UL1_CH2 ADDA_UL_CH2' on"
    ]
    DisableSequence [
        cset "name='ADDA_DL_CH1 DL1_CH1' off"
        cset "name='ADDA_DL_CH2 DL1_CH2' off"
        cset "name='UL1_CH1 ADDA_UL_CH1' off"
        cset "name='UL1_CH2 ADDA_UL_CH2' off"
    ]
    Value { TQ "HiFi" }
}
SectionDevice."Speaker" {
    Comment "Tablet speakers"
    EnableSequence [
        cset "name='Headset Volume' 10,10"
        cset "name='DAC In Mux' Normal Path"
        cset "name='LOL Mux' Open"
        cset "name='HPL Mux' LoudSPK Playback"
        cset "name='HPR Mux' LoudSPK Playback"
        cset "name='Ext_Speaker_Amp Switch' on"
    ]
    DisableSequence [
        cset "name='Ext_Speaker_Amp Switch' off"
        cset "name='HPL Mux' Open"
        cset "name='HPR Mux' Open"
        cset "name='LOL Mux' Open"
    ]
    Value {
        PlaybackPriority 200
        PlaybackPCM "tablet_speaker"
        PlaybackChannels 2
        PlaybackRate 48000
    }
}
SectionDevice."Mic" {
    Comment "Internal microphone"
    Value {
        CapturePriority 100
        CapturePCM "hw:${CardId},9"
        CaptureChannels 2
        CaptureRate 48000
    }
}
UCMHIFI
# Links conf.d para o driver mt6789-mt6366.
for _n in mt6789-mt6366; do
    mkdir -p "$MNT/usr/share/alsa/ucm2/conf.d/mt6789-mt6366" 2>/dev/null || true
    ln -sf "../../MediaTek/mt6789-mt6366/mt6789-mt6366.conf" "$MNT/usr/share/alsa/ucm2/conf.d/mt6789-mt6366/$_n.conf" 2>/dev/null || true
done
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

# Diagnostico simples do aparelho (sem varredura de /proc/fd, que pode travar).
{
    echo "model=$(getprop ro.product.model 2>/dev/null)"
    echo "device=$(getprop ro.product.device 2>/dev/null)"
    echo "android=$(getprop ro.build.version.release 2>/dev/null) sdk=$(getprop ro.build.version.sdk 2>/dev/null)"
    echo "hardware=$(getprop ro.hardware 2>/dev/null) board=$(getprop ro.product.board 2>/dev/null)"
    echo "selinux=$(getenforce 2>/dev/null || echo '?')"
    echo "report_id=$REPORT_ID"
    echo "---- /dev/dri ----"
    ls -l /dev/dri 2>&1 || true
    echo "---- /dev/input (contagem) ----"
    ls /dev/input/event* 2>/dev/null | wc -l
    echo "---- /dev/input (detalhe) ----"
    ls -l /dev/input 2>&1 | head -20 || true
    for _e in /dev/input/event*; do
        [ -e "$_e" ] || continue
        _en="${_e##*/}"
        echo "$_e: name=$(cat /sys/class/input/$_en/device/name 2>/dev/null) dev=$(cat /sys/class/input/$_en/dev 2>/dev/null) abs=$(cat /sys/class/input/$_en/device/capabilities/abs 2>/dev/null) rel=$(cat /sys/class/input/$_en/device/capabilities/rel 2>/dev/null) key=$(cut -c1-40 /sys/class/input/$_en/device/capabilities/key 2>/dev/null)"
    done
    echo "---- DRM uevent ----"
    cat /sys/class/drm/card0/device/uevent 2>/dev/null || true
    echo "---- DRM status ----"
    for _c in /sys/class/drm/card0-*/status; do
        [ -r "$_c" ] && echo "$_c: $(cat "$_c" 2>/dev/null)"
    done
} > "$MNT/tmp/phosh-diag.txt" 2>/dev/null || true
while IFS= read -r _l; do log "diag: $_l"; done < "$MNT/tmp/phosh-diag.txt" 2>/dev/null || true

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

# Salva dono/modo dos eventos de input para restaurar no exit_phosh.sh.
: > "$RUN_DIR/input_modes"
for _e in /dev/input/event*; do
    [ -c "$_e" ] || continue
    _st="$(stat -c '%a %u:%g %n' "$_e" 2>/dev/null || true)"
    [ -n "$_st" ] && printf '%s\n' "$_st" >> "$RUN_DIR/input_modes"
done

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

# Wakelock do kernel: impede deep sleep enquanto o zygote esta parado.
echo "phosh_dualboot" > /sys/power/wake_lock 2>/dev/null || true
echo off > /sys/power/autosleep 2>/dev/null || true
# Desativa o phantom process killer do Android (evita congelar sessao Phosh).
settings put global settings_enable_monitor_phantom_procs false 2>/dev/null || true
device_config put activity_manager max_phantom_processes 2147483647 2>/dev/null || true
log "wakelock do kernel adquirido: phosh_dualboot (autosleep off, phantom killer off)"

# Backup/restore do mixer ALSA antes de parar o audioserver.
if [ -f "$BASE/alsa_state.txt" ]; then
    mkdir -p "$MNT/data/local/linux" 2>/dev/null || true
    cp -f "$BASE/alsa_state.txt" "$MNT/data/local/linux/alsa_state.txt" 2>/dev/null || true
    log "alsa_state.txt encontrado; sera aplicado no chroot"
fi
# Copia wifi.conf para dentro do chroot (redes Wi-Fi salvas pelo app).
mkdir -p "$MNT/data/local/linux" 2>/dev/null || true
if [ -f "$BASE/wifi.conf" ]; then
    cp -f "$BASE/wifi.conf" "$MNT/data/local/linux/wifi.conf" 2>/dev/null || true
    log "wifi.conf encontrado; redes Wi-Fi serao configuradas no chroot"
else
    log "aviso: wifi.conf ausente; Wi-Fi nao sera auto-configurado"
fi
if [ -f "$BASE/alsa_state.txt" ]; then
    :
else
    log "alsa_state.txt ausente; tentando gerar backup do mixer atual"
    if chroot "$MNT" /usr/bin/env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin HOME=/root alsactl -f /tmp/alsa_state.txt store >/dev/null 2>&1; then
        cp -f "$MNT/tmp/alsa_state.txt" "$BASE/alsa_state.txt" 2>/dev/null || true
        mkdir -p "$MNT/data/local/linux" 2>/dev/null || true
        cp -f "$MNT/tmp/alsa_state.txt" "$MNT/data/local/linux/alsa_state.txt" 2>/dev/null || true
        log "backup do mixer salvo em $BASE/alsa_state.txt"
    else
        log "aviso: nao foi possivel gerar backup do mixer (alsactl ausente ou sem /dev/snd)"
    fi
fi

# Libera hardware (audio) do Android para o Debian.
# Nao para Connsys/WMT (wmt_launcher/conninfra/vendor.connsys): apenas wpa_supplicant.
stop audioserver 2>/dev/null || true
stop media 2>/dev/null || true

# Modo performance: prioriza responsividade da UI (Phosh/pixman).
for _g in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do
    [ -w "$_g" ] && echo performance > "$_g" 2>/dev/null || true
done
log "cpufreq governor: performance"

# Libera a interface wlan0 do Android para uso pelo Debian (Phosh/Wi-Fi).
log "liberando wlan0 do Android (supplicant + HALs de Wi-Fi)"
# Desliga o Wi-Fi pelo framework Android: sem isso o system_server/WifiService
# continua vivo (zygote ativo) e religa wpa_supplicant/HAL, derrubando wlan0.
if command -v svc >/dev/null 2>&1; then svc wifi disable 2>/dev/null || true; fi
if command -v cmd >/dev/null 2>&1; then cmd wifi set-wifi-enabled disabled >/dev/null 2>&1 || true; fi
settings put global wifi_on 0 2>/dev/null || true
# Desativa Wi-Fi no nível do settings (persistente).
settings put global airplane_mode_on 0 2>/dev/null || true
settings put global wifi_scan_always_enabled 0 2>/dev/null || true
# Mata o WifiService do system_server (best-effort).
pkill -f 'com.android.server.wifi' 2>/dev/null || true
sleep 1
stop wpa_supplicant 2>/dev/null || true
stop vendor.wpa_supplicant 2>/dev/null || true
for _wsvc in wificond vendor.wifi_hal_ext vendor.wifi_hal_legacy vendor.wifi_hal vendor.wifi_hal_aidl wlan_assistant; do
    stop "$_wsvc" 2>/dev/null || true
    setprop ctl.stop "$_wsvc" 2>/dev/null || true
done
# Desativa os servicos Wi-Fi no init para evitar restart automatico.
for _wsvc in wificond wlan_assistant; do
    setprop init.svc."$_wsvc" stopped 2>/dev/null || true
done
# Mata o wpa_supplicant do Android agressivamente (incluindo /vendor/bin/hw/).
pkill -f wpa_supplicant 2>/dev/null || true
pkill -9 -f 'wpa_supplicant' 2>/dev/null || true
for _wpid in $(pgrep -f wpa_supplicant 2>/dev/null); do
    kill -9 "$_wpid" 2>/dev/null || true
done
# Libera a interface wlan0 explicitamente.
ip link set wlan0 down 2>/dev/null || true
sleep 1
ip link set wlan0 up 2>/dev/null || true
# Limpa sockets antigos do wpa_supplicant.
rm -f /data/misc/wifi/sockets/* 2>/dev/null || true
mkdir -p /data/misc/wifi/sockets 2>/dev/null || true

# Acorda o driver Wi-Fi MediaTek Connsys/WMT no host Android.
# Em SELinux Enforcing o domínio ksu pode ser bloqueado ao escrever no chrdev
do_wmt_wifi_write() {
    if [ ! -e /dev/wmtWifi ]; then
        log "aviso: /dev/wmtWifi ausente"
        return 1
    fi
    if echo 1 > /dev/wmtWifi 2>/tmp/wmt-wifi.err; then
        log "wmtWifi: escrito 1 em /dev/wmtWifi"
        return 0
    fi
    _werr="$(cat /tmp/wmt-wifi.err 2>/dev/null || true)"
    log "aviso: escrita em /dev/wmtWifi falhou: $_werr"
    _src_ctx="$(cat /proc/self/attr/current 2>/dev/null | tr -d '\000')"
    _src_type="${_src_ctx#*:r:}"; _src_type="${_src_type%%:*}"
    [ -n "$_src_type" ] || _src_type="ksu"
    _tgt_type=""
    _z="$(ls -Z /dev/wmtWifi 2>/dev/null || true)"
    _tgt_ctx="$(printf '%s\n' "$_z" | awk '{print $1}')"
    case "$_tgt_ctx" in
        *:object_r:*) _tgt_type="${_tgt_ctx#*:object_r:}"; _tgt_type="${_tgt_type%%:*}" ;;
    esac
    if [ -z "$_tgt_type" ]; then
        # Extrai o contexto alvo da ultima negacao AVC, se o kernel registrou.
        _avc="$(dmesg 2>/dev/null | grep 'avc:.*denied' | grep -E 'chr_file|wmt|ksu' | tail -1 || true)"
        _tgt_type="$(printf '%s\n' "$_avc" | sed -n 's/.*tcontext=u:object_r:\([^:]*\):s0.*/\1/p')"
    fi
    if [ -n "$_tgt_type" ] && command -v ksud >/dev/null 2>&1; then
        for _rule in \
            "allow $_src_type $_tgt_type:chr_file { open read write ioctl getattr }" \
            "allow $_src_type $_tgt_type:chr_file { ioctl read write getattr open }" \
            "allow $_src_type $_tgt_type:chr_file *"; do
            ksud sepolicy patch "$_rule" >/tmp/ksud-wmt.log 2>&1 && \
                log "SELinux: regra aplicada via ksud: $_rule" || true
        done
        # SELinux: sockets netlink/wpa para o Connsys/WMT.
        for _rule in \
            "allow $_src_type self:netlink_socket { create bind read write }" \
            "allow $_src_type self:unix_stream_socket { connectto }"; do
            ksud sepolicy patch "$_rule" >/tmp/ksud-wmt.log 2>&1 && \
                log "SELinux: regra aplicada via ksud: $_rule" || true
        done
        if echo 1 > /dev/wmtWifi 2>/tmp/wmt-wifi.err; then
            log "wmtWifi: escrito 1 apos regra SELinux (alvo=$_tgt_type)"
            return 0
        fi
        log "aviso: ainda falhou escrever em /dev/wmtWifi: $(cat /tmp/wmt-wifi.err 2>/dev/null)"
    else
        log "aviso: sem tipo alvo/ksud para corrigir SELinux (alvo='${_tgt_type:-?}' src='$_src_type')"
    fi
    return 1
}
do_wmt_wifi_write || true
if command -v rfkill >/dev/null 2>&1; then rfkill unblock all 2>/dev/null || true; fi
ip link set wlan0 up 2>/dev/null || true
# Mantem o WMT/Connsys vivo (nao para wmt_launcher/conninfra_loader).
for _wproc in wmt_launcher conninfra_loader; do
    if ! pidof "$_wproc" >/dev/null 2>&1 && [ -x "/vendor/bin/$_wproc" ]; then
        /vendor/bin/$_wproc >/dev/null 2>&1 &
        log "relancado processo Wi-Fi do host: $_wproc"
    fi
done
{
    echo "=== ip addr show wlan0 ==="
    ip addr show wlan0 2>&1 || true
    echo "=== dmesg wlan/mtk/wmt (tail) ==="
    dmesg 2>/dev/null | grep -iE "wlan|mtk|wmt" | tail -40 || true
} | while IFS= read -r _l; do log "diag-wifi: $_l"; done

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
# Agente remoto (VPS -> aparelho): consulta comandos, executa e envia saida
# ---------------------------------------------------------------------------
log "iniciando agente remoto"
if [ -x "$BASE/scripts/remote_agent.sh" ]; then
    /system/bin/sh "$BASE/scripts/remote_agent.sh" >/dev/null 2>&1 &
    printf '%s\n' "$!" > "$RUN_DIR/remote_agent.pid"
    log "agente remoto ativo (pid $!)"
else
    log "aviso: remote_agent.sh ausente; canal remoto desativado"
fi

# ---------------------------------------------------------------------------
# Sessao grafica: namespace de PID + chroot + seatd + dbus + phosh-session
# ---------------------------------------------------------------------------
# Foco exclusivo em Phosh: sem fake-logind (KDE/Plasma removido).
log "iniciando sessao Phosh (WLR_BACKENDS=drm,libinput, WLR_DRM_DEVICES=/dev/dri/card0)"

# Sinal de vida durante a troca (evita "tela preta misteriosa")
if command -v cmd >/dev/null 2>&1; then
    cmd vibrator vibrate 120 >/dev/null 2>&1 || true
fi

cat > "$MNT/tmp/phosh-inner.sh" <<'INNER_EOF'
set -u
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export HOME=/root
export LANG=pt_BR.UTF-8
export LC_ALL=pt_BR.UTF-8
export LANGUAGE=pt_BR:pt:en
# Variaveis para melhorar compatibilidade de apps (browser, webkit).
export GSK_RENDERER=cairo
export WEBKIT_DISABLE_COMPOSITING_MODE=1
export GDK_BACKEND=wayland

log_inner() { printf '[%s] [chroot] %s\n' "$(date '+%H:%M:%S' 2>/dev/null || echo '--:--:--')" "$*"; }

# Fallback: cria wrappers minimos para rfkill/iw se nao existirem no chroot.
if ! command -v rfkill >/dev/null 2>&1; then
    cat > /usr/local/bin/rfkill <<'RFK'
#!/bin/sh
case "$1" in
    unblock) _rf=/sys/class/rfkill/rfkill0; [ -w "$_rf/soft" ] && echo 0 > "$_rf/soft" 2>/dev/null; [ -w "$_rf/hard" ] && echo 0 > "$_rf/hard" 2>/dev/null; exit 0 ;;
    list) for _r in /sys/class/rfkill/rfkill*; do [ -d "$_r" ] || continue; echo "$(basename $_r): $(cat $_r/type 2>/dev/null) Soft blocked: $(cat $_r/soft 2>/dev/null) Hard blocked: $(cat $_r/hard 2>/dev/null)"; done; exit 0 ;;
    *) exit 0 ;;
esac
RFK
    chmod 0755 /usr/local/bin/rfkill
fi
if ! command -v iw >/dev/null 2>&1; then
    cat > /usr/local/bin/iw <<'IWW'
#!/bin/sh
case "$*" in
    *"set power_save off"*) _if="$(echo "$*" | awk '{print $3}')"; echo off > /sys/class/net/$_if/device/power/control 2>/dev/null; exit 0 ;;
    *"scan"*) echo "SSID: (scan indisponivel - use nmcli)"; exit 0 ;;
    *) exit 0 ;;
esac
IWW
    chmod 0755 /usr/local/bin/iw
fi

REPORT_URL="${PHOSH_REPORT_URL:-http://163.176.170.31:8080/}"
REPORT_TOKEN="${PHOSH_REPORT_TOKEN:-49ae688e43baec746d5e939d7667bdef}"
REPORT_ID="${PHOSH_REPORT_ID:-phoshdualboot-inner}"
REPORT_DIR=/tmp/phosh-report
mkdir -p "$REPORT_DIR" /var/log /run
# Limpeza de pacotes residuais de testes anteriores.
if command -v apt-get >/dev/null 2>&1; then
    DEBIAN_FRONTEND=noninteractive apt-get purge -y foot konsole sxmo-utils sway waybar wofi lisgd wvkbd plasma-mobile kwin-wayland >/tmp/run-out/pkg-purge.log 2>&1 || true
    DEBIAN_FRONTEND=noninteractive apt-get autoremove -y >>/tmp/run-out/pkg-purge.log 2>&1 || true
fi

upload_file() {
    _uf="$1"; _un="$2"
    [ -s "$_uf" ] || return 0
    if command -v curl >/dev/null 2>&1; then
        if curl -sS --max-time 20 -X POST -H "X-Upload-Token: $REPORT_TOKEN" -H "X-Filename: $_un" --data-binary "@$_uf" "$REPORT_URL" >/dev/null 2>&1; then
            log_inner "log enviado para VPS: $_un"
            return 0
        fi
    fi
    if [ -x /bin/busybox ]; then
        if /bin/busybox wget -q -T 20 -O /dev/null --header="X-Upload-Token: $REPORT_TOKEN" --header="X-Filename: $_un" --post-file="$_uf" "$REPORT_URL" >/dev/null 2>&1; then
            log_inner "log enviado para VPS (busybox): $_un"
            return 0
        fi
    fi
    log_inner "aviso: falha ao enviar log para VPS: $_un"
    return 1
}

send_report() {
    _tag="$1"
    {
        echo "===== PhoshDualBoot report ($_tag) ====="
        echo "date=$(date 2>/dev/null)"
        echo "pidns=${PHOSH_IN_PIDNS:-0} backends=${WLR_BACKENDS:-} renderer=${WLR_RENDERER:-auto}"
        echo "---- phosh-diag (Android) ----"
        cat /tmp/phosh-diag.txt 2>/dev/null || echo '(sem phosh-diag)'
        echo "---- processos no chroot ----"
        ps 2>/dev/null | head -40
        if command -v udevadm >/dev/null 2>&1; then
            echo "---- udev input ----"
            for _e in /dev/input/event*; do
                echo "$_e: $(udevadm info -q property -n "$_e" 2>/dev/null | grep -E '^(ID_INPUT|ID_INPUT_TOUCHSCREEN|ID_INPUT_KEY|ID_MODEL|DEVPATH)=' | tr '\n' ' ')"
            done
        fi
        echo "---- udevd.log ----"
        tail -20 /var/log/udevd.log 2>/dev/null
        echo "---- seatd.log ----"
        tail -120 /var/log/seatd.log 2>/dev/null
        echo "---- (fake-logind removido: Phosh-only) ----"
        echo "---- phosh-session.log ----"
        tail -200 /var/log/phosh-session.log 2>/dev/null
        for _f in /var/log/phosh-session.*.log /var/log/phoc*.log; do
            [ -f "$_f" ] || continue
            echo "---- $_f ----"
            tail -200 "$_f" 2>/dev/null
        done
        echo "---- dmesg (tail) ----"
        dmesg 2>/dev/null | tail -80 || true
    } > "$REPORT_DIR/report-$_tag.txt" 2>/dev/null
    upload_file "$REPORT_DIR/report-$_tag.txt" "${REPORT_ID}-${_tag}.log"
}

# CORRECAO: dentro do chroot nao existe journald. O phosh-session detecta
# /usr/bin/systemd-cat e tenta executar "systemd-cat -t phoc phoc ..."; o
# systemd-cat falha com "Failed to create stream fd" e o phoc NUNCA inicia.
# O wrapper em /usr/local/bin (primeiro no PATH) apenas executa o comando.
mkdir -p /usr/local/bin
cat > /usr/local/bin/systemd-cat <<'EOF_SC'
#!/bin/sh
while [ $# -gt 0 ]; do
    case "$1" in
        -t|--identifier|-p|--priority|--stderr-priority|--namespace) shift 2 ;;
        -*) shift ;;
        *) break ;;
    esac
done
[ $# -gt 0 ] || exec cat
exec "$@"
EOF_SC
chmod 0755 /usr/local/bin/systemd-cat
log_inner "systemd-cat resolvido para: $(command -v systemd-cat 2>/dev/null || echo nenhum)"

# Idioma padrao: portugues (pt_BR.UTF-8).
if command -v locale-gen >/dev/null 2>&1; then
    if ! locale -a 2>/dev/null | grep -qi 'pt_BR'; then
        echo 'pt_BR.UTF-8 UTF-8' > /etc/locale.gen 2>/dev/null || true
        locale-gen >/tmp/run-out/locale-gen.log 2>&1 || true
        log_inner "locale-gen pt_BR executado"
    fi
fi
# Define locale padrao do sistema.
if [ -f /etc/default/locale ]; then
    sed -i 's/^LANG=.*/LANG=pt_BR.UTF-8/' /etc/default/locale 2>/dev/null || true
    grep -q '^LANG=' /etc/default/locale 2>/dev/null || echo 'LANG=pt_BR.UTF-8' >> /etc/default/locale
else
    echo 'LANG=pt_BR.UTF-8' > /etc/default/locale 2>/dev/null || true
fi
export LANG=pt_BR.UTF-8
export LC_ALL=pt_BR.UTF-8
log_inner "locale: $(locale 2>/dev/null | tr '\n' ' ')"

# Botao "Voltar ao Android": script + atalho no menu do Phosh.
# Cria um gatilho em /tmp/run-out (bind-mounted para $RUN_DIR no Android);
# o watchdog panic_button.sh detecta e executa exit_phosh.sh.
cat > /usr/local/bin/exit-to-android <<'EXIT2AND'
#!/bin/sh
# Volta ao Android (PhoshDualBoot).
# Escreve o gatilho em todos os caminhos possiveis.
echo 1 > /tmp/run-out/exit-trigger 2>/dev/null || true
echo 1 > /tmp/run-out/exit-trigger.tmp 2>/dev/null && mv -f /tmp/run-out/exit-trigger.tmp /tmp/run-out/exit-trigger 2>/dev/null || true
echo 1 > /data/local/linux/run/exit-trigger 2>/dev/null || true
# Tambem tenta via bind mount de scripts.
for _p in /tmp/run-scripts/exit_phosh.sh /tmp/run-out/../scripts/exit_phosh.sh; do
    [ -x "$_p" ] && { "$_p" exit-button 2>/dev/null & exit 0; }
done
# Ultimo recurso: mata o phoc para forcar saida.
# (o enter_phosh.sh detecta a queda e executa cleanup -> exit_phosh.sh)
pkill -TERM phoc 2>/dev/null || true
sleep 2
pkill -KILL phoc 2>/dev/null || true
EXIT2AND
chmod 0755 /usr/local/bin/exit-to-android 2>/dev/null || true
mkdir -p /usr/share/applications 2>/dev/null || true
cat > /usr/share/applications/exit-to-android.desktop <<'DESKTOPEOF'
[Desktop Entry]
Type=Application
Name=Voltar ao Android
Comment=Encerra o Phosh e retorna ao One UI
Exec=/usr/local/bin/exit-to-android
Icon=system-shutdown
Terminal=false
Categories=System;Settings;
StartupNotify=false
NoDisplay=false
DESKTOPEOF
# Atualiza o cache de desktop entries para o Phosh ver o novo icone.
if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database /usr/share/applications 2>/dev/null || true
fi
log_inner "botao 'Voltar ao Android' instalado em /usr/share/applications"

# Quando nao ha --mount-proc, garante /proc util dentro do PID namespace.
if [ "${PHOSH_IN_PIDNS:-0}" = "1" ]; then
    if ! grep -q ' /proc proc ' /proc/mounts 2>/dev/null; then
        mount -t proc proc /proc 2>/dev/null || true
    fi
fi

log_inner "dev/dri visivel no chroot: $(ls /dev/dri 2>&1 | tr '\n' ' ')"
log_inner "dev/input visivel no chroot: $(ls /dev/input/event* 2>/dev/null | wc -l) evento(s)"
mkdir -p /run/user/1000 /run
chown 1000:1000 /run/user/1000
chmod 0700 /run/user/1000
rm -f /run/seatd.sock /run/seatd.sock.lock
# Remove sockets antigos persistidos na imagem (o /run da imagem fica no disco).
rm -f /run/user/1000/wayland-* /run/user/1000/.wayland-* 2>/dev/null || true
rm -f /run/user/1000/bus /run/user/1000/pipewire-* /run/user/1000/pulse/* 2>/dev/null || true
pkill -u user dbus-daemon 2>/dev/null || true

SEATD_BIN="$(command -v seatd 2>/dev/null || true)"
if [ -z "$SEATD_BIN" ]; then
    log_inner "ERRO: seatd nao instalado na imagem"
    send_report "sem-seatd"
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
    send_report "seatd-falhou"
    kill "$SEATD_PID" 2>/dev/null || true
    wait "$SEATD_PID" 2>/dev/null || true
    exit 1
fi

# O socket precisa pertencer a user:video para o libseat do usuario conectar.
chown user:video /run/seatd.sock 2>/dev/null || true
chmod 0660 /run/seatd.sock 2>/dev/null || true
log_inner "seatd pronto em /run/seatd.sock"

# Udev dentro do chroot: o libinput so enxerga /dev/input/event* quando existe
# banco do udev (/run/udev/data) com ID_INPUT*. O udevd do Debian roda no chroot
# usando o /sys e o /dev (bind) do Android.
# A regra mantem o grupo 1004 (grupo "input" do Android) para nao quebrar o
# toque do Android depois que a sessao terminar.
mkdir -p /etc/udev/rules.d /run/udev
cat > /etc/udev/rules.d/99-android-input.rules <<'EOF_UD'
SUBSYSTEM=="input", KERNEL=="event*", GROUP="1004", MODE="0660"
EOF_UD
cat > /etc/udev/rules.d/99-android-sound.rules <<'EOF_SD'
SUBSYSTEM=="sound", GROUP="1005", MODE="0660"
EOF_SD
UDEVD_BIN="$(command -v systemd-udevd 2>/dev/null || true)"
if [ -z "$UDEVD_BIN" ]; then
    UDEVD_BIN="$(ls /lib/systemd/systemd-udevd /usr/lib/systemd/systemd-udevd 2>/dev/null | head -1)"
fi
if [ -n "$UDEVD_BIN" ]; then
    "$UDEVD_BIN" --daemon > /var/log/udevd.log 2>&1 || true
    _u=0
    while [ "$_u" -lt 30 ] && [ ! -S /run/udev/control ]; do
        sleep 0.1
        _u=$((_u + 1))
    done
    if command -v udevadm >/dev/null 2>&1; then
        udevadm trigger --subsystem-match=input --action=add >/dev/null 2>&1 || true
        udevadm settle --timeout=4 >/dev/null 2>&1 || true
    fi
    # O udevd do chroot nao recebe uevents antigos do kernel. Anuncia os
    # dispositivos de som e rede escrevendo "change" em seus uevent, para o
    # PipeWire ver a placa (SOUND_INITIALIZED) e o NetworkManager tirar a
    # wlan0 do estado unmanaged (PLATFORM_INIT).
    for _ue in /sys/class/sound/card* /sys/class/sound/controlC* /sys/class/net/*; do
        [ -e "$_ue/uevent" ] || continue
        echo change > "$_ue/uevent" 2>/dev/null || true
    done
    _uu=0
    while [ "$_uu" -lt 20 ]; do
        [ -s /run/udev/data/+sound:card0 ] && break
        sleep 0.1
        _uu=$((_uu + 1))
    done
    _un=0
    while [ "$_un" -lt 20 ]; do
        [ -n "$(ls /run/udev/data/n* 2>/dev/null)" ] && break
        sleep 0.1
        _un=$((_un + 1))
    done
    log_inner "udevd: control=$( [ -S /run/udev/control ] && echo ok || echo ausente ) tags_input=$(ls /run/udev/data/c13:* 2>/dev/null | wc -l) sound_db=$( [ -s /run/udev/data/+sound:card0 ] && echo ok || echo ausente ) net_db=$( [ -n "$(ls /run/udev/data/n* 2>/dev/null)" ] && echo ok || echo ausente )"
    if [ -s /var/log/udevd.log ]; then
        tail -5 /var/log/udevd.log 2>/dev/null | while IFS= read -r _l; do log_inner "udevd.log: $_l"; done
    fi
else
    log_inner "aviso: systemd-udevd ausente; libinput pode nao achar dispositivos"
fi

# Fallback: dentro do chroot o udevd as vezes nao recebe os uevents do kernel
# (banco /run/udev/data/c13:* vazio), e o libinput nao acha nenhum dispositivo
# (Phosh sobe sem toque). Usa o proprio input_id do udev para classificar cada
# /dev/input/event* e grava o banco manualmente.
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
seed_udev_db() {
    _seeded=0
    for _ev in /dev/input/event*; do
        [ -e "$_ev" ] || continue
        _evname="${_ev##*/}"
        _evsys="/sys/class/input/$_evname"
        [ -d "$_evsys" ] || continue
        _devnum="$(cat "$_evsys/dev" 2>/dev/null || true)"
        [ -n "$_devnum" ] || continue
        _db="/run/udev/data/c${_devnum}"
        [ -s "$_db" ] && continue
        _props=""
        if command -v udevadm >/dev/null 2>&1; then
            _props="$(udevadm test-builtin input_id "$_evsys" 2>/dev/null | grep -E '^ID_INPUT(_[A-Z]+)?=1$' || true)"
        fi
        if [ -z "$_props" ]; then
            if _cap_has_bit "$_evsys/device/capabilities/abs" 53; then
                _props="ID_INPUT=1
ID_INPUT_TOUCHSCREEN=1"
            elif _cap_has_bit "$_evsys/device/capabilities/rel" 0 && _cap_has_bit "$_evsys/device/capabilities/rel" 1; then
                _props="ID_INPUT=1
ID_INPUT_MOUSE=1"
            elif _cap_has_bit "$_evsys/device/capabilities/key" 30; then
                _props="ID_INPUT=1
ID_INPUT_KEY=1
ID_INPUT_KEYBOARD=1"
            elif _cap_has_bit "$_evsys/device/capabilities/key" 116; then
                _props="ID_INPUT=1
ID_INPUT_KEY=1"
            fi
        fi
        [ -n "$_props" ] || continue
        {
            printf 'I:%s\n' "$(date +%s 2>/dev/null || echo 0)"
            printf '%s\n' "$_props" | sed 's/^/E:/'
            printf 'E:ID_SEAT=seat0\n'
            printf 'G:input\nQ:input\nV:1\n'
        } > "$_db" 2>/dev/null || true
        chmod 0644 "$_db" 2>/dev/null || true
        _seeded=$((_seeded + 1))
    done
    log_inner "banco udev semeado manualmente: $_seeded dispositivo(s)"
}
# Semeia o banco do udev para todo evento que ainda nao tenha db (nao apenas
# quando todos faltam): o udevd do chroot as vezes gera db para teclado/volume
# mas nao para o touchscreen, e o libinput entao nao ve o toque.
seed_udev_db
if command -v udevadm >/dev/null 2>&1; then
    for _ev in /dev/input/event*; do
        [ -e "$_ev" ] || continue
        log_inner "udev $_ev: $(udevadm info -q property -n "$_ev" 2>/dev/null | grep -E '^ID_INPUT' | tr '\n' ' ')"
    done
fi
# Garante que o usuario da sessao pode abrir os eventos de input: o grupo 1004 do
# Android pode nao existir no chroot, entao torna os eventos acessiveis (0666)
# e adiciona o user aos grupos 1004/1005 (input/audio) se possivel.
getent group 1004 >/dev/null 2>&1 || groupadd -g 1004 android_input 2>/dev/null || true
getent group 1005 >/dev/null 2>&1 || groupadd -g 1005 android_audio 2>/dev/null || true
usermod -aG 1004,1005 user 2>/dev/null || true
for _ev in /dev/input/event*; do
    [ -e "$_ev" ] || continue
    chmod 0666 "$_ev" 2>/dev/null || true
done
log_inner "acesso aos eventos de input liberado (chmod 0666)"
# Re-anuncia os eventos de input para o udevd gerar/atualizar o banco.
for _ue in /sys/class/input/event*; do
    [ -e "$_ue/uevent" ] || continue
    echo change > "$_ue/uevent" 2>/dev/null || true
done

# D-Bus do sistema: sem um system bus VIVO o gnome-session/phosh aborta
# com "Failed to connect to system bus" logo depois do phoc iniciar.
# /run fica na imagem (persistente), entao o socket pode sobrar de sessao
# anterior sem daemon algum: so aceita se o bus responder de verdade.
_dbus_alive=0
if [ -S /run/dbus/system_bus_socket ]; then
    if command -v dbus-send >/dev/null 2>&1 && \
       dbus-send --system --print-reply --dest=org.freedesktop.DBus / org.freedesktop.DBus.GetId >/dev/null 2>&1; then
        _dbus_alive=1
    fi
fi
if [ "$_dbus_alive" = "1" ]; then
    log_inner "dbus do sistema: ja ativo e respondendo"
else
    # Remove socket/pid velhos; encerra daemon antigo se ainda existir.
    if [ -f /run/dbus/pid ]; then
        _oldpid="$(tr -dc '0-9' < /run/dbus/pid 2>/dev/null || true)"
        if [ -n "$_oldpid" ] && grep -q 'dbus-daemon' "/proc/$_oldpid/comm" 2>/dev/null; then
            kill "$_oldpid" 2>/dev/null || true
            sleep 0.2
        fi
    fi
    rm -f /run/dbus/system_bus_socket /run/dbus/pid 2>/dev/null || true
    mkdir -p /run/dbus
    DBUS_DAEMON_BIN="$(command -v dbus-daemon 2>/dev/null || true)"
    if [ -n "$DBUS_DAEMON_BIN" ]; then
        "$DBUS_DAEMON_BIN" --system --fork > /var/log/dbus-system.log 2>&1 || true
        _d=0
        while [ "$_d" -lt 30 ] && [ ! -S /run/dbus/system_bus_socket ]; do
            sleep 0.1
            _d=$((_d + 1))
        done
        _bus_ok=0
        if [ -S /run/dbus/system_bus_socket ]; then
            if command -v dbus-send >/dev/null 2>&1; then
                dbus-send --system --print-reply --dest=org.freedesktop.DBus / org.freedesktop.DBus.GetId >/dev/null 2>&1 && _bus_ok=1
            else
                _bus_ok=1
            fi
        fi
        if [ "$_bus_ok" = "1" ]; then
            log_inner "dbus do sistema: iniciado e respondendo"
        else
            log_inner "aviso: dbus do sistema nao criou/respondeu no socket"
            cat /var/log/dbus-system.log 2>/dev/null | while IFS= read -r _l; do log_inner "dbus: $_l"; done
        fi
    else
        log_inner "aviso: dbus-daemon ausente no imagem; gnome-session pode abortar"
    fi
fi

# Polkit: necessario para o Phosh/NM autorizar acoes (quick settings de Wi-Fi etc.).
# Sem logind, o usuario nao e considerado "ativo" e as acoes falham silenciosamente.
# IMPORTANTE: escrever as regras ANTES de iniciar o polkitd, senao o daemon
# nao le as regras (carrega apenas no startup).
mkdir -p /etc/polkit-1/rules.d 2>/dev/null || true
cat > /etc/polkit-1/rules.d/99-phoshdualboot.rules <<'POLKIT'
polkit.addRule(function(action, subject) {
    if (action.id.indexOf("org.freedesktop.NetworkManager") === 0) {
        return polkit.Result.YES;
    }
    if (action.id.indexOf("org.freedesktop.login1") === 0) {
        return polkit.Result.YES;
    }
    if (action.id.indexOf("org.freedesktop.PolicyKit1") === 0) {
        return polkit.Result.YES;
    }
    return polkit.Result.NOT_HANDLED;
});
POLKIT
log_inner "polkit: regra permissiva para NetworkManager/login1 aplicada"

# Tenta iniciar elogind/systemd-logind para rastreamento de sessao (necessario
# para o polkit considerar o usuario ativo). Sem logind, as acoes do quick
# settings falham silenciosamente mesmo com regra permissiva.
_ELOGIND=""
if command -v elogind >/dev/null 2>&1; then _ELOGIND="$(command -v elogind)"; fi
if [ -z "$_ELOGIND" ] && [ -x /usr/lib/elogind/elogind ]; then _ELOGIND="/usr/lib/elogind/elogind"; fi
if [ -z "$_ELOGIND" ] && [ -x /lib/systemd/systemd-logind ]; then _ELOGIND="/lib/systemd/systemd-logind"; fi
if [ -z "$_ELOGIND" ] && [ -x /usr/lib/systemd/systemd-logind ]; then _ELOGIND="/usr/lib/systemd/systemd-logind"; fi
if [ -n "$_ELOGIND" ]; then
    "$_ELOGIND" >/var/log/elogind.log 2>&1 &
    sleep 1
    log_inner "elogind/logind iniciado: $_ELOGIND"
else
    # Tenta instalar elogind via apt (se rede disponivel).
    if [ ! -f /tmp/run-out/.elogind-tried ]; then
        : > /tmp/run-out/.elogind-tried
        if command -v apt-get >/dev/null 2>&1; then
            log_inner "elogind ausente; tentando instalar via apt-get..."
            DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends elogind >/tmp/run-out/elogind-install.log 2>&1 || true
            if command -v elogind >/dev/null 2>&1; then
                _ELOGIND="$(command -v elogind)"
            elif [ -x /usr/lib/elogind/elogind ]; then
                _ELOGIND="/usr/lib/elogind/elogind"
            elif [ -x /lib/systemd/systemd-logind ]; then
                _ELOGIND="/lib/systemd/systemd-logind"
            fi
            if [ -n "$_ELOGIND" ]; then
                "$_ELOGIND" >/var/log/elogind.log 2>&1 &
                sleep 1
                log_inner "elogind/logind instalado e iniciado: $_ELOGIND"
            else
                log_inner "aviso: elogind nao pode ser instalado; quick settings podem falhar"
            fi
        fi
    fi
fi

# Tenta registrar uma sessao do user no logind (se disponivel).
if command -v loginctl >/dev/null 2>&1 && pgrep -x -f 'elogind|systemd-logind' >/dev/null 2>&1; then
    # Cria uma sessao via dbus-run-session ou loginctl (best-effort).
    loginctl enable-linger user 2>/dev/null || true
    log_inner "logind: linger habilitado para user"
fi

# Adiciona o user aos grupos necessarios para rede/Wi-Fi.
usermod -aG netdev,audio,video,input,render user 2>/dev/null || true

_POLKITD=""
if command -v polkitd >/dev/null 2>&1; then _POLKITD="$(command -v polkitd)"; fi
if [ -z "$_POLKITD" ] && [ -x /usr/lib/polkit-1/polkitd ]; then _POLKITD="/usr/lib/polkit-1/polkitd"; fi
if [ -n "$_POLKITD" ]; then
    "$_POLKITD" --no-debug >/var/log/polkitd.log 2>&1 &
    sleep 1
    log_inner "polkitd iniciado: $_POLKITD"
else
    log_inner "aviso: polkitd ausente; quick settings podem nao funcionar"
fi

# Phosh-only: sem fake-logind (KDE/Plasma removido).

# Wi-Fi dentro do chroot: wpa_supplicant + NetworkManager (para o Phosh listar/conectar redes).
mkdir -p /run/wpa_supplicant /run/NetworkManager 2>/dev/null || true
rm -f /run/wpa_supplicant/* /run/NetworkManager/* 2>/dev/null || true
# Detecta a interface Wi-Fi (wlan0 ou outro nome), com retry.
for _i in $(seq 1 10); do
    WLAN_IF="$(ls /sys/class/net 2>/dev/null | grep -E '^(wlan|wl)' | head -1)"
    [ -n "$WLAN_IF" ] && break
    sleep 0.5
done
[ -n "$WLAN_IF" ] || WLAN_IF="wlan0"
log_inner "interface Wi-Fi detectada: $WLAN_IF"
log_inner "firmware: /vendor/firmware=$(ls /vendor/firmware 2>/dev/null | wc -l) /lib/firmware=$(ls /lib/firmware 2>/dev/null | wc -l)"
# Tenta subir a interface mesmo se o nome veio do fallback.
if [ ! -d "/sys/class/net/$WLAN_IF" ]; then
    _alt="$(ls /sys/class/net 2>/dev/null | grep -iE 'wlan|wlp|wl' | head -1)"
    [ -n "$_alt" ] && WLAN_IF="$_alt"
    log_inner "interface Wi-Fi ajustada para: $WLAN_IF"
fi
# Anuncia a interface de rede ao udevd do chroot (gera db /run/udev/data/n*).
for _ue in /sys/class/net/*; do
    [ -e "$_ue/uevent" ] || continue
    echo change > "$_ue/uevent" 2>/dev/null || true
done
if command -v udevadm >/dev/null 2>&1; then
    udevadm trigger --subsystem-match=net --action=add >/dev/null 2>&1 || true
    udevadm settle --timeout=3 >/dev/null 2>&1 || true
fi
# Regulamentacao mundial: permite todos os canais (MediaTek pode bloquear scan sem regdomain).
iw reg set 00 2>/dev/null || true
# Reset do chip MediaTek Connsys/WMT: toggle para religar firmware apos o Android desligar Wi-Fi.
if [ -e /dev/wmtWifi ]; then
    echo 0 > /dev/wmtWifi 2>/dev/null || true
    sleep 0.5
    echo 1 > /dev/wmtWifi 2>/dev/null || true
    sleep 1
fi
# Desbloqueia rfkill (se existir) e garante a interface ativa.
if command -v rfkill >/dev/null 2>&1; then
    rfkill unblock all 2>/dev/null || true
    rfkill unblock wifi 2>/dev/null || true
fi
# Derruba e sobe a interface em ciclos para religar o driver.
for _cyc in 1 2 3; do
    ip link set "$WLAN_IF" down 2>/dev/null || true
    sleep 0.5
    ip link set "$WLAN_IF" up 2>/dev/null && break
    sleep 0.5
done
log_inner "estado de $WLAN_IF antes do NM: $(ip addr show "$WLAN_IF" 2>&1 | head -2 | tr '\n' ' ')"
# Garante que o NetworkManager gerencie a interface Wi-Fi e controle o
# wpa_supplicant sozinho (evita conflito de dois supplicants no mesmo wlan0).
pkill -x wpa_supplicant 2>/dev/null || true
sleep 0.5
# Garante que a interface esta pronta para o NM: up, rfkill desbloqueado, power_save off.
rfkill unblock all 2>/dev/null || true
rfkill unblock wifi 2>/dev/null || true
ip link set "$WLAN_IF" up 2>/dev/null || true
iw dev "$WLAN_IF" set power_save off 2>/dev/null || true
# Desativa suspensao de energia do chip Wi-Fi (MediaTek entra em sleep e some).
_WLAN_DEV="$(readlink -f /sys/class/net/$WLAN_IF/device 2>/dev/null || true)"
[ -n "$_WLAN_DEV" ] && [ -w "$_WLAN_DEV/power/control" ] && echo on > "$_WLAN_DEV/power/control" 2>/dev/null || true
for _pc in /sys/bus/sdio/devices/*/power/control /sys/bus/pci/devices/*/power/control; do
    [ -w "$_pc" ] && echo on > "$_pc" 2>/dev/null || true
done
# Teste direto de scan (bypass do NM) para confirmar que o chip ve redes.
log_inner "scan direto (iw): $(iw dev "$WLAN_IF" scan 2>&1 | grep -iE 'SSID:' | head -5 | tr '\n' ' ')"
# Confirma que o udev tem db da interface de rede.
log_inner "udev net_db: $(ls /run/udev/data/n* 2>/dev/null | head -1)"
# Remove o plugin ifupdown/managed=false do Debian para o NM cuidar do wlan0.
mkdir -p /etc/NetworkManager/conf.d /run/wpa_supplicant 2>/dev/null || true
cat > /etc/NetworkManager/NetworkManager.conf <<NMMAIN
[main]
plugins=keyfile
[ifupdown]
managed=true
[device]
wifi.scan-rand-mac-address=no
wifi.backend=wpa_supplicant
NMMAIN
cat > /etc/NetworkManager/conf.d/99-phoshdualboot.conf <<NMCONF
[main]
plugins=keyfile
[ifupdown]
managed=true
[device]
wifi.scan-rand-mac-address=no
wifi.backend=wpa_supplicant
wifi.powersave=2
match-device=interface-name:$WLAN_IF
managed=1
NMCONF
cat > /etc/NetworkManager/conf.d/99-mediatek-fix.conf <<NMFIX
[device]
wifi.scan-rand-mac-address=no
wifi.cloned-mac-address=preserve
NMFIX

# Configura redes Wi-Fi a partir do arquivo wifi.conf (gerado pelo app).
# Formato: SSID|senha (uma por linha). Se o arquivo nao existir, nao configura.
mkdir -p /etc/NetworkManager/system-connections 2>/dev/null || true
_WIFI_CONF=/data/local/linux/wifi.conf
# Fallback: se wifi.conf nao existir, cria um com a rede "Joao" (senha padrao).
if [ ! -f "$_WIFI_CONF" ]; then
    if grep -q "João" /tmp/run-out/wifi-diag-inicial.txt 2>/dev/null || true; then
        :
    fi
    # Tenta criar wifi.conf com a rede padrao "João".
    printf 'João|jl123456\n' > "$_WIFI_CONF" 2>/dev/null && chmod 600 "$_WIFI_CONF" 2>/dev/null
    log_inner "wifi.conf ausente; criado fallback com rede João"
fi
if [ -f "$_WIFI_CONF" ]; then
    _WIFI_IDX=0
    while IFS='|' read -r _WIFI_SSID _WIFI_PSK; do
        [ -z "$_WIFI_SSID" ] && continue
        _WIFI_IDX=$((_WIFI_IDX + 1))
        # Gera UUID valido (formato xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx).
        _WIFI_UUID="$(printf '%08x-%04x-%04x-%04x-%012x' $_WIFI_IDX $((_WIFI_IDX + 1000)) $((_WIFI_IDX + 2000)) $((_WIFI_IDX + 3000)) $((_WIFI_IDX + 4000)) 2>/dev/null || echo "a1b2c3d4-e5f6-7890-abcd-ef123456789$_WIFI_IDX")"
        _WIFI_FILE="/etc/NetworkManager/system-connections/wifi_${_WIFI_IDX}.nmconnection"
        cat > "$_WIFI_FILE" <<NMCONN
[connection]
id=wifi_${_WIFI_IDX}
uuid=$_WIFI_UUID
type=wifi
autoconnect=true
autoconnect-priority=100
interface-name=$WLAN_IF

[wifi]
mode=infrastructure
ssid=$_WIFI_SSID
powersave=2

[wifi-security]
key-mgmt=wpa-psk
psk=$_WIFI_PSK

[ipv4]
method=auto
never-default=false
may-fail=false

[ipv6]
addr-gen-mode=default
method=auto
NMCONN
        chmod 600 "$_WIFI_FILE" 2>/dev/null || true
        log_inner "rede Wi-Fi pre-configurada: $_WIFI_SSID (autoconnect)"
    done < "$_WIFI_CONF"
    # Recarrega as conexoes no NM apos criar os arquivos.
    nmcli connection reload 2>/dev/null || true
fi
# Preserva perfis salvos; remove apenas perfis com interface errada.
for _nc in /etc/NetworkManager/system-connections/*.nmconnection; do
    [ -e "$_nc" ] || continue
    if grep -q "interface-name=$WLAN_IF" "$_nc" 2>/dev/null; then
        :
    else
        rm -f "$_nc" 2>/dev/null || true
    fi
done
if [ -x /usr/sbin/NetworkManager ]; then
    stdbuf -oL -eL /usr/sbin/NetworkManager --no-daemon --log-level=DEBUG >/tmp/run-out/nm.log 2>&1 &
    log_inner "NetworkManager iniciado (pid $!) backend=wpa_supplicant interface=$WLAN_IF"
    (
        sleep 5
        for _try in 1 2 3 4 5 6 7 8; do
            rfkill unblock all 2>/dev/null || true
            rfkill unblock wifi 2>/dev/null || true
            ip link set "$WLAN_IF" up 2>/dev/null || true
            iw dev "$WLAN_IF" set power_save off 2>/dev/null || true
            _mout="$(nmcli device set "$WLAN_IF" managed yes 2>&1)"
            log_inner "nmcli set managed ($_try): ${_mout:-ok}"
            nmcli networking on 2>/dev/null || true
            nmcli radio wifi on 2>/dev/null || true
            sleep 1
        done
        # Primeiro rescan.
        nmcli device wifi rescan 2>/dev/null || true
        sleep 4
        nmcli device wifi rescan 2>/dev/null || true
        sleep 2
        log_inner "nmcli device $WLAN_IF: $(nmcli device show "$WLAN_IF" 2>&1 | grep -iE 'state:|connection:|address|reason' | tr '\n' ' ')"
        log_inner "wifi list (1): $(nmcli device wifi list 2>&1 | head -8 | tr '\n' ' ')"
        # v2.9.0: NAO forcar "connection up" em todos os perfis. Cada "connection up"
        # derruba a conexao atual e tenta outra rede, causando loop infinito.
        # Primeiro espera o autoconnect do NetworkManager (ate 20s).
        _wifi_connected() { nmcli device show "$WLAN_IF" 2>/dev/null | grep -q 'GENERAL.STATE.*100'; }
        _wifi_ssid_visible() { nmcli -t -f SSID device wifi list 2>/dev/null | grep -Fxq "$1"; }
        _wait_autoconnect() {
            _i=0
            while [ "$_i" -lt 10 ]; do
                _wifi_connected && return 0
                sleep 2
                _i=$((_i + 1))
            done
            return 1
        }
        if _wait_autoconnect; then
            log_inner "Wi-Fi conectado automaticamente pelo NetworkManager"
        else
            # Tenta apenas perfis cujo SSID esta visivel no scan.
            for _attempt in 1 2 3; do
                _wifi_connected && break
                nmcli device wifi rescan 2>/dev/null || true
                sleep 3
                for _wcn in $(nmcli -t -f NAME connection show 2>/dev/null | grep '^wifi_' || true); do
                    _wifi_connected && break
                    _wssid="$(nmcli -t -f 802-11-wireless.ssid connection show "$_wcn" 2>/dev/null | head -1)"
                    [ -z "$_wssid" ] && continue
                    _wifi_ssid_visible "$_wssid" || continue
                    _conn_result="$(nmcli connection up "$_wcn" ifname "$WLAN_IF" 2>&1)"
                    log_inner "nmcli connection up $_wcn (tentativa $_attempt): ${_conn_result:-ok}"
                    sleep 2
                done
                _wifi_connected && break
                sleep 3
            done
        fi
        if _wifi_connected; then
            log_inner "Wi-Fi conectado: $(nmcli -t -f GENERAL.CONNECTION device show "$WLAN_IF" 2>/dev/null | head -1)"
        else
            # Fallback: tenta nmcli device wifi connect com SSID/senha do wifi.conf,
            # apenas para SSIDs visiveis no scan.
            _wc="/data/local/linux/wifi.conf"
            if [ -f "$_wc" ]; then
                while IFS='|' read -r _ws _wp; do
                    [ -z "$_ws" ] && continue
                    _wifi_connected && break
                    _wifi_ssid_visible "$_ws" || continue
                    _conn_result="$(nmcli device wifi connect "$_ws" password "$_wp" ifname "$WLAN_IF" 2>&1)"
                    log_inner "device wifi connect $_ws: ${_conn_result:-ok}"
                    sleep 2
                done < "$_wc"
            fi
        fi
        if _wifi_connected; then
            log_inner "Wi-Fi conectado com sucesso"
            # Forca gateway se o DHCP nao configurou (problema comum em roteadores).
            _gw="$(ip route show default 2>/dev/null | awk '{print $3; exit}')"
            if [ -z "$_gw" ]; then
                # Deriva o gateway a partir do IP (x.x.x.1) e tenta candidatos comuns.
                _ip="$(ip -4 addr show "$WLAN_IF" 2>/dev/null | grep -oE 'inet [0-9.]+' | awk '{print $2}' | head -1)"
                _prefix="$(echo "$_ip" | cut -d. -f1-3)"
                _gw=""
                for _cand in "${_prefix}.1" "${_prefix}.254" "${_prefix}.2"; do
                    [ -z "$_prefix" ] && break
                    if command -v ping >/dev/null 2>&1; then
                        ping -c1 -W2 "$_cand" >/dev/null 2>&1 && { _gw="$_cand"; break; }
                    else
                        _gw="${_prefix}.1"; break
                    fi
                done
                [ -z "$_gw" ] && _gw="${_prefix}.1"
                [ -z "$_gw" ] && _gw="192.168.1.1"
                log_inner "gateway ausente; derivado/candidato: $_gw (ip=$_ip)"
            else
                log_inner "gateway fornecido pelo DHCP: $_gw"
            fi
            # Persiste no perfil NM (sem reiniciar a conexao).
            for _wcn in $(nmcli -t -f NAME connection show 2>/dev/null | grep '^wifi_' || true); do
                nmcli connection modify "$_wcn" ipv4.gateway "$_gw" 2>/dev/null || true
                nmcli connection modify "$_wcn" ipv4.never-default no 2>/dev/null || true
                nmcli connection modify "$_wcn" ipv4.may-fail no 2>/dev/null || true
            done
            # Aplica rota default em todas as tabelas de roteamento (main + tabelas
            # de policy routing do Android), para que o trafego do usuario (uid 1000)
            # encontre a rota default. Sem isso, a regra 32000 (unreachable) do
            # Android bloqueia o ping com "Network is unreachable".
            ip route replace default via "$_gw" dev "$WLAN_IF" 2>/dev/null || true
            ip route show default 2>/dev/null | grep -q default || ip route add default via "$_gw" dev "$WLAN_IF" 2>/dev/null || true
            ip route show default 2>/dev/null | grep -q default || ip route replace default via "$_gw" dev "$WLAN_IF" onlink 2>/dev/null || true
            for _tbl in wlan0 wlan0_local legacy_network local_network; do
                ip route replace default via "$_gw" dev "$WLAN_IF" table "$_tbl" 2>/dev/null || true
                ip route show table "$_tbl" 2>/dev/null | grep -q default || ip route add default via "$_gw" dev "$WLAN_IF" table "$_tbl" 2>/dev/null || true
                ip route show table "$_tbl" 2>/dev/null | grep -q default || ip route replace default via "$_gw" dev "$WLAN_IF" table "$_tbl" onlink 2>/dev/null || true
            done
            # Garante que a tabela main seja consultada por todo o trafego,
            # antes da regra catch-all "unreachable" (prioridade 32000).
            ip rule show 2>/dev/null | grep -q 'lookup main' || ip rule add priority 100 lookup main 2>/dev/null || true
            sleep 1
            log_inner "gateway configurado: $(ip route show default 2>/dev/null | head -1) (tabelas: main+wlan0+wlan0_local+legacy+local)"
        else
            log_inner "Wi-Fi ainda desconectado; autoconnect do NM tentara novamente"
        fi
        # Se ainda nao ha redes, reinicia o NM uma vez e rescaneia.
        if ! nmcli device wifi list 2>/dev/null | grep -qE 'Infra|Ad-Hoc|Mesh'; then
            log_inner "nenhuma rede apos rescan; reiniciando NetworkManager"
            pkill -x NetworkManager 2>/dev/null || true
            sleep 2
            stdbuf -oL -eL /usr/sbin/NetworkManager --no-daemon --log-level=DEBUG >/tmp/run-out/nm.log 2>&1 &
            sleep 6
            rfkill unblock all 2>/dev/null || true
            ip link set "$WLAN_IF" up 2>/dev/null || true
            iw dev "$WLAN_IF" set power_save off 2>/dev/null || true
            nmcli device set "$WLAN_IF" managed yes 2>/dev/null || true
            nmcli networking on 2>/dev/null || true
            nmcli radio wifi on 2>/dev/null || true
            nmcli device wifi rescan 2>/dev/null || true
            sleep 4
            nmcli device wifi rescan 2>/dev/null || true
            sleep 2
            log_inner "nmcli device $WLAN_IF (2): $(nmcli device show "$WLAN_IF" 2>&1 | grep -iE 'state:|connection:|address|reason' | tr '\n' ' ')"
            log_inner "wifi list (2): $(nmcli device wifi list 2>&1 | head -8 | tr '\n' ' ')"
        fi
        # Scan direto final.
        log_inner "scan direto final (iw): $(iw dev "$WLAN_IF" scan 2>&1 | grep -iE 'SSID:' | head -8 | tr '\n' ' ')"
    ) &
# Diagnostico completo de Wi-Fi no inicio da sessao (rodar antes de tentar conectar).
    # Salva em /tmp/run-out/wifi-diag-inicial.txt para o botao Logs do app.
    (
        sleep 8
        {
            echo "===== WIFI DIAG INICIAL ($(date)) ====="
            echo "--- uname/kernel ---"; uname -a 2>&1
            echo "--- ip link ---"; ip link show "$WLAN_IF" 2>&1
            echo "--- ip addr ---"; ip addr show "$WLAN_IF" 2>&1
            echo "--- rfkill ---"; rfkill list 2>&1; rfkill unblock all 2>/dev/null; rfkill unblock wifi 2>/dev/null
            echo "--- iw dev info ---"; iw dev "$WLAN_IF" info 2>&1
            echo "--- iw reg ---"; iw reg get 2>&1
            echo "--- power/control ---"; _wd="$(readlink -f /sys/class/net/$WLAN_IF/device 2>/dev/null)"; echo "device=$_wd"; cat "$_wd/power/control" 2>&1; echo "runtime_status=$(cat $_wd/power/runtime_status 2>/dev/null)"
            echo "--- /dev/wmtWifi ---"; ls -l /dev/wmtWifi 2>&1; cat /dev/wmtWifi 2>&1 || true
            echo "--- nmcli general ---"; nmcli general status 2>&1
            echo "--- nmcli device status ---"; nmcli device status 2>&1
            echo "--- ip rule ---"; ip rule show 2>&1
            echo "--- ip route (main) ---"; ip route show table main 2>&1
            echo "--- ip route (all tables) ---"; ip route show table all 2>&1 | head -40
            echo "--- ping 1.1.1.1 ---"; ping -c 2 -W 3 1.1.1.1 2>&1
            echo "--- ping 8.8.8.8 ---"; ping -c 2 -W 3 8.8.8.8 2>&1
            echo "--- nmcli device show ---"; nmcli device show "$WLAN_IF" 2>&1
            echo "--- nmcli device wifi list ---"; nmcli device wifi list 2>&1
            echo "--- nmcli connection ---"; nmcli connection show 2>&1
            echo "--- wpa status ---"; wpa_cli -i "$WLAN_IF" status 2>&1 || true
            echo "--- wpa log ---"; tail -n 30 /tmp/run-out/wpa.log 2>&1
            echo "--- nm.log tail ---"; tail -n 40 /tmp/run-out/nm.log 2>&1
            echo "--- dmesg wlan/mtk/wmt (tail) ---"; dmesg 2>/dev/null | grep -iE 'wlan|mtk|wmt|cfg80211|nl80211' | tail -30
            echo "--- udev net_db ---"; ls -la /run/udev/data/n* 2>&1
            echo "--- wifi.conf ---"; cat /data/local/linux/wifi.conf 2>&1
            echo "--- system-connections ---"; ls -la /etc/NetworkManager/system-connections/ 2>&1
            echo "--- UUIDs dos perfis ---"; for _f in /etc/NetworkManager/system-connections/*.nmconnection; do [ -e "$_f" ] || continue; echo "--- $_f ---"; grep -E '^(id|uuid|ssid|interface-name)=' "$_f" 2>/dev/null; done
            echo "--- fim diag inicial ---"
        } > /tmp/run-out/wifi-diag-inicial.txt 2>&1
    ) &
    # Diagnostico de Wi-Fi gravado em local recuperavel apos voltar ao Android.
    (
        sleep 35
        {
            echo "===== wifi diag ($(date)) ====="
            echo "--- ip addr ---"; ip addr show "$WLAN_IF" 2>/dev/null
            echo "--- rfkill ---"; rfkill list 2>&1
            echo "--- nmcli device status ---"; nmcli device status 2>&1
            echo "--- nmcli device show ---"; nmcli device show "$WLAN_IF" 2>&1
            echo "--- nmcli device wifi list ---"; nmcli device wifi list 2>&1
            echo "--- nmcli connection ---"; nmcli connection show 2>&1
            echo "--- nmcli general ---"; nmcli general status 2>&1
            echo "--- wpa status ---"; wpa_cli -i "$WLAN_IF" status 2>&1 || true
            echo "--- nm.log tail ---"; tail -n 80 /tmp/run-out/nm.log 2>&1
        } > /tmp/run-out/wifi-diag.txt 2>&1
    ) &
else
    log_inner "aviso: NetworkManager ausente; iniciando wpa_supplicant direto"
    if [ -x /usr/sbin/wpa_supplicant ]; then
        /usr/sbin/wpa_supplicant -u -s -Dnl80211 -i "$WLAN_IF" -O /run/wpa_supplicant >/tmp/run-out/wpa.log 2>&1 &
        log_inner "wpa_supplicant iniciado (pid $!) interface=$WLAN_IF driver=nl80211"
    fi
fi
# Watchdog leve: monitora wpa_supplicant e NetworkManager, reinicia se cairem.
# IMPORTANTE: NAO resetar o chip MediaTek aqui. O reset anterior (echo 0/1 em
# /dev/wmtWifi) disparava falsamente (NO-CARRIER e normal quando desconectado)
# e matava o Wi-Fi de vez. Apenas recuperacao suave.
# v2.8.0: intervalo aumentado para 15s; reconexão apenas se desconectado > 30s.
(
    # Espera a inicializacao terminar antes de agir (evita falso positivo).
    sleep 30
    _wmt_counter=0
    _disconnected_since=0
    while true; do
        sleep 10
        # Se a interface sumiu do sistema, apenas registra (nao resetar chip).
        if [ ! -d "/sys/class/net/$WLAN_IF" ]; then
            log_inner "watchdog: $WLAN_IF ausente em /sys/class/net (sem reset de chip)"
            sleep 10
            continue
        fi
        if [ -x /usr/sbin/NetworkManager ] && ! pgrep -x NetworkManager >/dev/null 2>&1; then
            log_inner "watchdog: NetworkManager caiu; reiniciando (suave)"
            rfkill unblock all 2>/dev/null || true
            rfkill unblock wifi 2>/dev/null || true
            ip link set "$WLAN_IF" up 2>/dev/null || true
            iw dev "$WLAN_IF" set power_save off 2>/dev/null || true
            stdbuf -oL -eL /usr/sbin/NetworkManager --no-daemon --log-level=DEBUG >>/tmp/run-out/nm.log 2>&1 &
            sleep 3
            nmcli device set "$WLAN_IF" managed yes 2>/dev/null || true
            nmcli radio wifi on 2>/dev/null || true
            nmcli networking on 2>/dev/null || true
        fi
        if [ -x /usr/sbin/wpa_supplicant ] && pgrep -x NetworkManager >/dev/null 2>&1; then
            if ! pgrep -x wpa_supplicant >/dev/null 2>&1; then
                log_inner "watchdog: wpa_supplicant caiu; reiniciando"
                /usr/sbin/wpa_supplicant -u -s -Dnl80211 -O /run/wpa_supplicant >>/tmp/run-out/wpa.log 2>&1 &
            fi
        fi
        # Manutencao suave: interface up, power_save off, runtime PM on.
        # NAO resetar o chip (wmtWifi) - isso mata o Wi-Fi.
        ip link set "$WLAN_IF" up 2>/dev/null || true
        iw dev "$WLAN_IF" set power_save off 2>/dev/null || true
        # Tenta reconectar se nao estiver conectado por mais de 30s.
        if ! nmcli device show "$WLAN_IF" 2>/dev/null | grep -q 'GENERAL.STATE.*100'; then
            if [ "$_disconnected_since" = "0" ]; then
                _disconnected_since="$(date +%s 2>/dev/null || echo 0)"
            fi
            _now="$(date +%s 2>/dev/null || echo 0)"
            _elapsed=$(( _now - _disconnected_since ))
            if [ "$_elapsed" -ge 30 ]; then
                log_inner "watchdog: Wi-Fi desconectado ha ${_elapsed}s; tentando reconectar"
                rfkill unblock all 2>/dev/null || true
                rfkill unblock wifi 2>/dev/null || true
                ip link set "$WLAN_IF" up 2>/dev/null || true
                iw dev "$WLAN_IF" set power_save off 2>/dev/null || true
                nmcli device set "$WLAN_IF" managed yes 2>/dev/null || true
                nmcli networking on 2>/dev/null || true
                nmcli radio wifi on 2>/dev/null || true
                # v2.9.0: tenta apenas o perfil cujo SSID esta visivel no scan.
                # NAO iterar sobre todos os perfis (cada "connection up" derruba a atual).
                nmcli device wifi rescan 2>/dev/null || true
                sleep 2
                for _wcn in $(nmcli -t -f NAME connection show 2>/dev/null | grep '^wifi_' || true); do
                    nmcli device show "$WLAN_IF" 2>/dev/null | grep -q 'GENERAL.STATE.*100' && break
                    _wssid="$(nmcli -t -f 802-11-wireless.ssid connection show "$_wcn" 2>/dev/null | head -1)"
                    [ -z "$_wssid" ] && continue
                    nmcli -t -f SSID device wifi list 2>/dev/null | grep -Fxq "$_wssid" || continue
                    _rc="$(nmcli connection up "$_wcn" ifname "$WLAN_IF" 2>&1)"
                    log_inner "watchdog: connection up $_wcn: ${_rc:-ok}"
                    nmcli device show "$WLAN_IF" 2>/dev/null | grep -q 'GENERAL.STATE.*100' && break
                done
                # Fallback: tenta nmcli device wifi connect com SSID/senha do wifi.conf,
                # apenas para SSIDs visiveis no scan.
                if ! nmcli device show "$WLAN_IF" 2>/dev/null | grep -q 'GENERAL.STATE.*100'; then
                    _wc="/data/local/linux/wifi.conf"
                    if [ -f "$_wc" ]; then
                        while IFS='|' read -r _ws _wp; do
                            [ -z "$_ws" ] && continue
                            nmcli device show "$WLAN_IF" 2>/dev/null | grep -q 'GENERAL.STATE.*100' && break
                            nmcli -t -f SSID device wifi list 2>/dev/null | grep -Fxq "$_ws" || continue
                            _rc="$(nmcli device wifi connect "$_ws" password "$_wp" ifname "$WLAN_IF" 2>&1)"
                            log_inner "watchdog: device wifi connect $_ws: ${_rc:-ok}"
                        done < "$_wc"
                    fi
                fi
                # Forca gateway apos reconexao do watchdog.
                _gw="$(ip route show default 2>/dev/null | awk '{print $3; exit}')"
                if [ -z "$_gw" ]; then
                    _ip="$(ip -4 addr show "$WLAN_IF" 2>/dev/null | grep -oE 'inet [0-9.]+' | awk '{print $2}' | head -1)"
                    _prefix="$(echo "$_ip" | cut -d. -f1-3)"
                    _gw=""
                    for _cand in "${_prefix}.1" "${_prefix}.254" "${_prefix}.2"; do
                        [ -z "$_prefix" ] && break
                        if command -v ping >/dev/null 2>&1; then
                            ping -c1 -W2 "$_cand" >/dev/null 2>&1 && { _gw="$_cand"; break; }
                        else
                            _gw="${_prefix}.1"; break
                        fi
                    done
                    [ -z "$_gw" ] && _gw="${_prefix}.1"
                    [ -z "$_gw" ] && _gw="192.168.1.1"
                    for _wcn in $(nmcli -t -f NAME connection show 2>/dev/null | grep '^wifi_' || true); do
                        nmcli connection modify "$_wcn" ipv4.gateway "$_gw" 2>/dev/null || true
                        nmcli connection modify "$_wcn" ipv4.never-default no 2>/dev/null || true
                        nmcli connection modify "$_wcn" ipv4.may-fail no 2>/dev/null || true
                    done
                    ip route replace default via "$_gw" dev "$WLAN_IF" 2>/dev/null || true
                    ip route show default 2>/dev/null | grep -q default || ip route add default via "$_gw" dev "$WLAN_IF" 2>/dev/null || true
                    ip route show default 2>/dev/null | grep -q default || ip route replace default via "$_gw" dev "$WLAN_IF" onlink 2>/dev/null || true
                    for _tbl in wlan0 wlan0_local legacy_network local_network; do
                        ip route replace default via "$_gw" dev "$WLAN_IF" table "$_tbl" 2>/dev/null || true
                        ip route show table "$_tbl" 2>/dev/null | grep -q default || ip route add default via "$_gw" dev "$WLAN_IF" table "$_tbl" 2>/dev/null || true
                        ip route show table "$_tbl" 2>/dev/null | grep -q default || ip route replace default via "$_gw" dev "$WLAN_IF" table "$_tbl" onlink 2>/dev/null || true
                    done
                    ip rule show 2>/dev/null | grep -q 'lookup main' || ip rule add priority 100 lookup main 2>/dev/null || true
                fi
            fi
        else
            _disconnected_since=0
            # Garante rota default (main + tabelas de policy routing) mesmo quando conectado.
            _gw="$(ip route show default 2>/dev/null | awk '{print $3; exit}')"
            if [ -z "$_gw" ]; then
                _ip="$(ip -4 addr show "$WLAN_IF" 2>/dev/null | grep -oE 'inet [0-9.]+' | awk '{print $2}' | head -1)"
                _prefix="$(echo "$_ip" | cut -d. -f1-3)"
                _gw=""
                for _cand in "${_prefix}.1" "${_prefix}.254" "${_prefix}.2"; do
                    [ -z "$_prefix" ] && break
                    if command -v ping >/dev/null 2>&1; then
                        ping -c1 -W2 "$_cand" >/dev/null 2>&1 && { _gw="$_cand"; break; }
                    else
                        _gw="${_prefix}.1"; break
                    fi
                done
                [ -z "$_gw" ] && _gw="${_prefix}.1"
                [ -z "$_gw" ] && _gw="192.168.1.1"
                log_inner "watchdog: rota default ausente; aplicando gateway $_gw"
            fi
            if [ -n "$_gw" ]; then
                ip route replace default via "$_gw" dev "$WLAN_IF" 2>/dev/null || true
                ip route show default 2>/dev/null | grep -q default || ip route add default via "$_gw" dev "$WLAN_IF" 2>/dev/null || true
                ip route show default 2>/dev/null | grep -q default || ip route replace default via "$_gw" dev "$WLAN_IF" onlink 2>/dev/null || true
                for _tbl in wlan0 wlan0_local legacy_network local_network; do
                    ip route replace default via "$_gw" dev "$WLAN_IF" table "$_tbl" 2>/dev/null || true
                    ip route show table "$_tbl" 2>/dev/null | grep -q default || ip route add default via "$_gw" dev "$WLAN_IF" table "$_tbl" 2>/dev/null || true
                    ip route show table "$_tbl" 2>/dev/null | grep -q default || ip route replace default via "$_gw" dev "$WLAN_IF" table "$_tbl" onlink 2>/dev/null || true
                done
                ip rule show 2>/dev/null | grep -q 'lookup main' || ip rule add priority 100 lookup main 2>/dev/null || true
            fi
        fi
        _WLAN_DEV="$(readlink -f /sys/class/net/$WLAN_IF/device 2>/dev/null || true)"
        [ -n "$_WLAN_DEV" ] && [ -w "$_WLAN_DEV/power/control" ] && echo on > "$_WLAN_DEV/power/control" 2>/dev/null || true
        for _pc in /sys/bus/sdio/devices/*/power/control /sys/bus/pci/devices/*/power/control; do
            [ -w "$_pc" ] && echo on > "$_pc" 2>/dev/null || true
        done
        rfkill unblock wifi 2>/dev/null || true
        # Mata processos Android de Wi-Fi que possam ter reiniciado (zygote).
        # A cada ciclo (15s) para garantir que o Android nao interfira.
        for _awsvc in wificond wlan_assistant vendor.wifi_hal_ext vendor.wifi_hal_legacy vendor.wifi_hal vendor.wifi_hal_aidl; do
            if pgrep -x "$_awsvc" >/dev/null 2>&1; then
                pkill -9 -x "$_awsvc" 2>/dev/null || true
                log_inner "watchdog: matou processo Android Wi-Fi: $_awsvc"
            fi
        done
        # Re-trigger wmtWifi a cada 30s (mantem Connsys ativo), apenas se a interface caiu.
        _wmt_counter=$((_wmt_counter + 1))
        if [ "$((_wmt_counter % 2))" = "0" ] && [ -e /dev/wmtWifi ]; then
            if [ ! -d "/sys/class/net/$WLAN_IF" ] || ! ip link show "$WLAN_IF" 2>/dev/null | grep -q 'state UP'; then
                echo 1 > /dev/wmtWifi 2>/dev/null || true
                log_inner "watchdog: wmtWifi re-trigger (interface down)"
            fi
        fi
    done
) &
# Keepalive rapido de Wi-Fi: roda a cada 5s para manter a interface ativa.
# NAO escreve em /dev/wmtWifi aqui (pode causar reset do chip).
(
    sleep 10
    while true; do
        # Interface up.
        ip link set "$WLAN_IF" up 2>/dev/null || true
        # Power save off.
        iw dev "$WLAN_IF" set power_save off 2>/dev/null || true
        # Runtime PM off.
        _WLAN_DEV="$(readlink -f /sys/class/net/$WLAN_IF/device 2>/dev/null || true)"
        [ -n "$_WLAN_DEV" ] && [ -w "$_WLAN_DEV/power/control" ] && echo on > "$_WLAN_DEV/power/control" 2>/dev/null || true
        # rfkill unblock.
        rfkill unblock wifi 2>/dev/null || true
        # wmtWifi re-trigger a cada ciclo (mantem Connsys ativo, evita sleep).
        if [ -e /dev/wmtWifi ]; then
            echo 1 > /dev/wmtWifi 2>/dev/null || true
        fi
        # Wakelock para Wi-Fi (evita deep sleep do chip).
        echo phosh_wifi > /sys/power/wake_lock 2>/dev/null || true
        # Garante rota default (gateway) se ausente (leve: so aplica se faltar).
        if ! ip route show default 2>/dev/null | grep -q default; then
            _ip="$(ip -4 addr show "$WLAN_IF" 2>/dev/null | grep -oE 'inet [0-9.]+' | awk '{print $2}' | head -1)"
            _prefix="$(echo "$_ip" | cut -d. -f1-3)"
            _gw="${_prefix}.1"
            if [ -n "$_prefix" ]; then
                ip route replace default via "$_gw" dev "$WLAN_IF" 2>/dev/null || true
                ip route show default 2>/dev/null | grep -q default || ip route add default via "$_gw" dev "$WLAN_IF" 2>/dev/null || true
                ip route show default 2>/dev/null | grep -q default || ip route replace default via "$_gw" dev "$WLAN_IF" onlink 2>/dev/null || true
                for _tbl in wlan0 wlan0_local legacy_network local_network; do
                    ip route replace default via "$_gw" dev "$WLAN_IF" table "$_tbl" 2>/dev/null || true
                    ip route show table "$_tbl" 2>/dev/null | grep -q default || ip route add default via "$_gw" dev "$WLAN_IF" table "$_tbl" 2>/dev/null || true
                    ip route show table "$_tbl" 2>/dev/null | grep -q default || ip route replace default via "$_gw" dev "$WLAN_IF" table "$_tbl" onlink 2>/dev/null || true
                done
            fi
        fi
        ip rule show 2>/dev/null | grep -q 'lookup main' || ip rule add priority 100 lookup main 2>/dev/null || true
        sleep 2
    done
) &
# Guard dedicado: mata processos Android de Wi-Fi a cada 5s para evitar
# que o Android interfira com a interface wlan0.
(
    sleep 10
    while true; do
        for _awsvc in wificond wlan_assistant vendor.wifi_hal_ext vendor.wifi_hal_legacy vendor.wifi_hal vendor.wifi_hal_aidl; do
            if pgrep -x "$_awsvc" >/dev/null 2>&1; then
                pkill -9 -x "$_awsvc" 2>/dev/null || true
            fi
        done
        sleep 3
    done
) &
# Diagnostico periodico de Wi-Fi a cada 60s (salvo em wifi-diag-periodic.txt).
(
    sleep 60
    while true; do
        {
            echo "===== WIFI DIAG PERIODICO ($(date)) ====="
            echo "--- ip link ---"; ip link show "$WLAN_IF" 2>&1
            echo "--- ip addr ---"; ip addr show "$WLAN_IF" 2>&1
            echo "--- ip route ---"; ip route show 2>&1
            echo "--- nmcli device status ---"; nmcli device status 2>&1
            echo "--- nmcli device show ---"; nmcli device show "$WLAN_IF" 2>&1 | grep -iE 'state:|connection:|reason|gateway'
            echo "--- processos Android Wi-Fi ---"; for _p in wificond wlan_assistant vendor.wifi_hal_ext vendor.wifi_hal_legacy vendor.wifi_hal vendor.wifi_hal_aidl wpa_supplicant; do pgrep -x "$_p" >/dev/null 2>&1 && echo "$_p: RODANDO" || echo "$_p: morto"; done
            echo "--- dmesg wlan/mtk (tail) ---"; dmesg 2>/dev/null | grep -iE 'wlan|mtk|wmt' | tail -5
            echo "--- fim ---"
        } > /tmp/run-out/wifi-diag-periodic.txt 2>&1
        sleep 60
    done
) &
log_inner "keepalive Wi-Fi e guard de processos Android iniciados"
# Audio (PipeWire + ALSA/UCM) dentro do chroot, para o Phosh ter som.
# Ajusta permissoes do ALSA para o grupo audio do Debian.
if [ -d /dev/snd ]; then
    chown -R root:audio /dev/snd 2>/dev/null || true
    chmod -R 0666 /dev/snd/* 2>/dev/null || true
else
    log_inner "aviso: /dev/snd ausente"
fi
# /tmp/run-out e o RUN_DIR do Android (root 755). O user precisa escrever os
# logs do pipewire/wireplumber/wlr-randr ali; senao o redirecionamento falha
# antes de executar o comando e o audio nunca sobe.
chmod 1777 /tmp/run-out 2>/dev/null || true
rm -f /tmp/run-out/pipewire.log /tmp/run-out/wireplumber.log /tmp/run-out/pipewire-pulse.log 2>/dev/null || true
# Sessao D-Bus persistente do usuario (PipeWire/WirePlumber/Phosh usam a mesma).
BUS_PATH=/run/user/1000/bus
rm -f "$BUS_PATH" /run/user/1000/dbus-session.txt 2>/dev/null || true
if command -v dbus-daemon >/dev/null 2>&1; then
    su -s /bin/sh user -c 'export HOME=/home/user XDG_RUNTIME_DIR=/run/user/1000; dbus-daemon --session --address=unix:path=/run/user/1000/bus --fork --print-address=1 --print-pid=1 > /run/user/1000/dbus-session.txt 2>&1' || true
    sleep 0.5
    [ -S "$BUS_PATH" ] && log_inner "dbus de sessao do user pronto (pid $(sed -n '2p' /run/user/1000/dbus-session.txt 2>/dev/null))" || log_inner "aviso: dbus de sessao nao criou $BUS_PATH"
fi
_user_run() {
    su -s /bin/sh user -c "export HOME=/home/user XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus USER=user LOGNAME=user; $1" 2>/dev/null
}
# Teclado virtual: squeekboard (GNOME on-screen keyboard) com layout portugues.
# Instala se ausente e configura o layout pt.
if ! command -v squeekboard >/dev/null 2>&1; then
    if [ ! -f /tmp/run-out/.squeekboard-tried ]; then
        : > /tmp/run-out/.squeekboard-tried
        if command -v apt-get >/dev/null 2>&1; then
            log_inner "squeekboard ausente; tentando instalar via apt-get..."
            DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends squeekboard >/tmp/run-out/squeekboard-install.log 2>&1 || true
            if command -v squeekboard >/dev/null 2>&1; then
                log_inner "squeekboard instalado: $(command -v squeekboard)"
            else
                log_inner "aviso: squeekboard nao pode ser instalado"
            fi
        fi
    fi
fi
# Configura layout de teclado portugues no GNOME.
if command -v gsettings >/dev/null 2>&1; then
    su -s /bin/sh user -c 'export HOME=/home/user XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus; gsettings set org.gnome.desktop.input-sources sources "[('"'"'xkb'"'"', '"'"'br'"'"')]"' >/dev/null 2>&1 || true
    su -s /bin/sh user -c 'export HOME=/home/user XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus; gsettings set org.gnome.desktop.input-sources xkb-options "['"'"'terminate:ctrl_alt_bksp'"'"']"' >/dev/null 2>&1 || true
    log_inner "teclado: layout pt_BR configurado"
fi
# gnome-settings-daemon (opcional): melhora quick settings de brilho/volume etc.
# Verifica binarios em /usr/lib/gnome-settings-daemon/ tambem (Debian pode
# instalar la em vez de /usr/bin/).
for _gsd in gnome-settings-daemon gsd-media-keys gsd-power gsd-xsettings gsd-color gsd-keyboard gsd-rfkill gsd-network-manager; do
    if command -v "$_gsd" >/dev/null 2>&1; then
        _user_run "nohup $_gsd >/tmp/run-out/$_gsd.log 2>&1 &" 2>/dev/null || true
        log_inner "gsd iniciado: $_gsd"
    elif [ -x "/usr/lib/gnome-settings-daemon/$_gsd" ]; then
        _user_run "nohup /usr/lib/gnome-settings-daemon/$_gsd >/tmp/run-out/$_gsd.log 2>&1 &" 2>/dev/null || true
        log_inner "gsd iniciado: $_gsd (via /usr/lib)"
    fi
done
# Detecta o cartao ALSA real (MT6366/mt6789).
_ACARD="$(awk '/^[[:space:]]*[0-9]+[[:space:]]+\[/{print $1; exit}' /proc/asound/cards 2>/dev/null || true)"
if [ -z "$_ACARD" ]; then
    _ACARD="$(aplay -l 2>/dev/null | sed -n 's/^card \([0-9]*\):.*/\1/p' | head -1)"
fi
[ -n "$_ACARD" ] || _ACARD=0
log_inner "audio: /dev/snd=$(ls /dev/snd 2>/dev/null | tr '\n' ' ') card=$_ACARD"
if command -v aplay >/dev/null 2>&1; then
    log_inner "audio: aplay=$(aplay -l 2>&1 | tr '\n' ' ')"
else
    log_inner "aviso: aplay ausente na imagem (alsa-utils nao instalado)"
fi
# Aplica dump do mixer ALSA primeiro (estado salvo), se existir.
# NOTA: o alsa_state.txt pode ter configuracao errada; por isso UCM roda DEPOIS.
if [ -f /data/local/linux/alsa_state.txt ]; then
    if command -v alsactl >/dev/null 2>&1; then
        alsactl -f /data/local/linux/alsa_state.txt restore >/tmp/run-out/alsactl-restore.log 2>&1 || true
        log_inner "alsactl restore aplicado de /data/local/linux/alsa_state.txt"
    else
        log_inner "aviso: alsactl ausente; mixer segue padrao"
    fi
else
    log_inner "aviso: alsa_state.txt indisponivel; mixer segue padrao"
fi
# UCM depois do alsactl: garante que a configuracao UCM (speaker amp, routing)
# sobrescreve o estado salvo, que pode ter sido capturado em estado errado.
if command -v alsaucm >/dev/null 2>&1; then
    alsaucm -c mt6789-mt6366 set _verb HiFi set _enadev Speaker >/var/log/ucm.log 2>&1 || true
    log_inner "alsaucm: HiFi/Speaker aplicado (pos-restore)"
    # Log do ucm para diagnostico.
    cat /var/log/ucm.log 2>/dev/null | while IFS= read -r _l; do log_inner "ucm.log: $_l"; done
else
    log_inner "aviso: alsaucm ausente (alsa-utils nao instalado)"
fi
# Configuracao manual dos controles criticos do speaker (MediaTek MT6366).
# Garante que o amplificador e o routing estejam ativos independente do UCM.
if command -v amixer >/dev/null 2>&1; then
    # Controles especificos do MediaTek MT6366.
    for _ctl_name in 'Ext_Speaker_Amp Switch' 'LOL Mux' 'HPL Mux' 'HPR Mux' 'DAC In Mux' 'Headset Volume' 'ADDA_DL_CH1 DL1_CH1' 'ADDA_DL_CH2 DL1_CH2'; do
        case "$_ctl_name" in
            'Ext_Speaker_Amp Switch')
                amixer -c "$_ACARD" cset "name='$_ctl_name'" on >/dev/null 2>&1 || true
                ;;
            'LOL Mux')
                amixer -c "$_ACARD" cset "name='$_ctl_name'" Open >/dev/null 2>&1 || true
                ;;
            'HPL Mux'|'HPR Mux')
                amixer -c "$_ACARD" cset "name='$_ctl_name'" 'LoudSPK Playback' >/dev/null 2>&1 || true
                ;;
            'DAC In Mux')
                amixer -c "$_ACARD" cset "name='$_ctl_name'" 'Normal Path' >/dev/null 2>&1 || true
                ;;
            'Headset Volume')
                amixer -c "$_ACARD" cset "name='$_ctl_name'" 10,10 >/dev/null 2>&1 || true
                ;;
            'ADDA_DL_CH1 DL1_CH1'|'ADDA_DL_CH2 DL1_CH2')
                amixer -c "$_ACARD" cset "name='$_ctl_name'" on >/dev/null 2>&1 || true
                ;;
        esac
    done
    log_inner "audio: controles MediaTek configurados manualmente"
fi
# Unmute/volume dos controles do speaker (tenta apenas controles existentes).
if command -v amixer >/dev/null 2>&1; then
    amixer -c "$_ACARD" scontrols 2>/dev/null | sed -n "s/^Simple mixer control '\(.*\)',[0-9]*$/\1/p" | while IFS= read -r _ctl; do
        case "$_ctl" in
            *Speaker*|*Headphone*|*Headset*|*Master*|*PCM*|*DAC*|*Amp*|*ADDA*|*LOUT*|*HPL*|*HPR*|*Playback*)
                amixer -c "$_ACARD" sset "$_ctl" 100% unmute >/dev/null 2>&1 || \
                    amixer -c "$_ACARD" sset "$_ctl" on >/dev/null 2>&1 || true
                ;;
        esac
    done
else
    log_inner "aviso: amixer ausente (alsa-utils nao instalado)"
fi
# Tenta instalar pacotes de audio uma vez, se estiverem ausentes.
if ! command -v pipewire >/dev/null 2>&1 || ! command -v aplay >/dev/null 2>&1 || ! command -v amixer >/dev/null 2>&1 || ! command -v alsactl >/dev/null 2>&1; then
    if [ ! -f /tmp/run-out/.audio-pkgs-tried ]; then
        : > /tmp/run-out/.audio-pkgs-tried
        if command -v apt-get >/dev/null 2>&1; then
            log_inner "audio: pacotes ausentes (pipewire/alsa-utils); tentando instalar via apt-get..."
            (
                apt-get update >/tmp/run-out/apt-update.log 2>&1 && \
                DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
                    pipewire wireplumber pipewire-pulse alsa-utils >/tmp/run-out/apt-install.log 2>&1
            ) &
            _aptpid=$!
            _aptwait=0
            while kill -0 "$_aptpid" 2>/dev/null && [ "$_aptwait" -lt 120 ]; do
                sleep 1; _aptwait=$((_aptwait + 1))
            done
            if kill -0 "$_aptpid" 2>/dev/null; then
                kill "$_aptpid" 2>/dev/null || true
                log_inner "aviso: instalacao de audio excedeu 120s; abortada"
            else
                log_inner "audio: tentativa de instalacao concluida (veja apt-install.log)"
            fi
        fi
    fi
fi

if command -v pipewire >/dev/null 2>&1; then
    log_inner "audio: pipewire encontrado em $(command -v pipewire)"
    # Garante o grupo audio e membership do user.
    getent group audio >/dev/null 2>&1 || groupadd --system audio 2>/dev/null || true
    usermod -aG audio user 2>/dev/null || true
    mkdir -p /run/user/1000/pipewire /run/user/1000/pulse 2>/dev/null || true
    chown -R 1000:1000 /run/user/1000 2>/dev/null || true
    chmod 0700 /run/user/1000 2>/dev/null || true
    # Encerra instancias anteriores.
    pkill -u user pipewire 2>/dev/null || true
    pkill -u user wireplumber 2>/dev/null || true
    pkill -u user pipewire-pulse 2>/dev/null || true
    sleep 0.3
    # Inicia o PipeWire e o gerenciador de sessao com a sessao D-Bus do user.
    _user_run 'nohup pipewire >/tmp/run-out/pipewire.log 2>&1 &'
    sleep 1
    _user_run 'nohup wireplumber >/tmp/run-out/wireplumber.log 2>&1 &'
    sleep 1
    _user_run 'nohup pipewire-pulse >/tmp/run-out/pipewire-pulse.log 2>&1 &'
    sleep 2
    _pw_r="$(_user_run "pgrep -x pipewire >/dev/null && echo running || echo stopped")"
    _wp_r="$(_user_run "pgrep -x wireplumber >/dev/null && echo running || echo stopped")"
    _pp_r="$(_user_run "pgrep -x pipewire-pulse >/dev/null && echo running || echo stopped")"
    log_inner "audio: pipewire=$_pw_r wireplumber=$_wp_r pulse=$_pp_r"
    if [ "$_pw_r" != "running" ]; then
        log_inner "audio: pipewire.log: $(tail -n 8 /tmp/run-out/pipewire.log 2>/dev/null | tr '\n' ' ')"
        log_inner "audio: wireplumber.log: $(tail -n 8 /tmp/run-out/wireplumber.log 2>/dev/null | tr '\n' ' ')"
    fi
    if command -v pactl >/dev/null 2>&1; then
        _sinks="$(_user_run 'pactl list short sinks' | awk '{print $2}')"
        # Se so existir auto_null (fallback do pulse), forca um sink ALSA real.
        case "$_sinks" in
            *auto_null*|"")
                _user_run "pactl load-module module-alsa-sink device=hw:${_ACARD},0 sink_name=speaker" >/dev/null 2>&1 || true
                sleep 1
                ;;
        esac
        # Prefere um sink que nao seja auto_null.
        _real_sink="$(_user_run 'pactl list short sinks' | awk '$2 !~ /auto_null/ {print $2; exit}')"
        [ -z "$_real_sink" ] && _real_sink="$(_user_run 'pactl list short sinks' | awk 'NR==1{print $2}')"
        [ -n "$_real_sink" ] && _user_run "pactl set-default-sink $_real_sink" >/dev/null 2>&1 || true
        # Tenta tambem o sink UCM real (HiFi Speaker) se existir.
        _ucm_sink="$(_user_run 'pactl list short sinks' | awk '/alsa_output\.platform-sound/ {print $2; exit}')"
        [ -n "$_ucm_sink" ] && _user_run "pactl set-default-sink $_ucm_sink" >/dev/null 2>&1 || true
        # Se nao houver sink UCM, tenta carregar o modulo ALSA com device=hw:ACARD,0.
        _def_sink="$(_user_run 'pactl get-default-sink' 2>/dev/null || true)"
        case "$_def_sink" in
            ""|*auto_null*)
                _user_run "pactl load-module module-alsa-sink device=hw:${_ACARD},0 sink_name=speaker" >/dev/null 2>&1 || true
                sleep 1
                _ucm_sink="$(_user_run 'pactl list short sinks' | awk '/alsa_output\.platform-sound|speaker/ {print $2; exit}')"
                [ -n "$_ucm_sink" ] && _user_run "pactl set-default-sink $_ucm_sink" >/dev/null 2>&1 || true
                ;;
        esac
        # Define o sink padrao final (prefere nao-auto_null).
        _final_sink="$(_user_run 'pactl list short sinks' | awk '$2 !~ /auto_null/ {print $2; exit}')"
        [ -z "$_final_sink" ] && _final_sink="$(_user_run 'pactl list short sinks' | awk 'NR==1{print $2}')"
        [ -n "$_final_sink" ] && _user_run "pactl set-default-sink $_final_sink" >/dev/null 2>&1 || true
        # Volume maximo, unmute e resume do sink.
        if [ -n "$_final_sink" ]; then
            _user_run "pactl set-sink-volume $_final_sink 100%" >/dev/null 2>&1 || true
            _user_run "pactl set-sink-mute $_final_sink 0" >/dev/null 2>&1 || true
            _user_run "pactl suspend-sink $_final_sink 0" >/dev/null 2>&1 || true
                # Tenta selecionar a porta do speaker, se existir.
            _ports="$( _user_run "pactl list sinks" 2>/dev/null | grep -i 'Ports:' -A1 | head -5)"
            _spk_port="$( _user_run "pactl list sinks" 2>/dev/null | grep -ioE 'analog-output-speaker|speaker|headphones' | head -1)"
            [ -n "$_spk_port" ] && _user_run "pactl set-sink-port $_final_sink $_spk_port" >/dev/null 2>&1 || true
            # Garante que o sink esta ativo (nao suspenso).
            _user_run "pactl set-sink-volume $_final_sink 100%" >/dev/null 2>&1 || true
            sleep 0.5
            # Teste de audio: toca um beep curto para verificar se o speaker funciona.
            if command -v speaker-test >/dev/null 2>&1; then
                _user_run "timeout 2 speaker-test -t sine -f 1000 -l 1 >/tmp/run-out/speaker-test.log 2>&1" || true
                log_inner "audio: speaker-test executado (veja speaker-test.log)"
            elif command -v aplay >/dev/null 2>&1; then
                # Gera um beep via /dev/zero + aplay (fallback).
                _user_run "(printf '\\x00' | head -c 4800; printf '\\xff' | head -c 4800) | aplay -f U8 -r 8000 -c 1 >/tmp/run-out/aplay-test.log 2>&1" || true
                log_inner "audio: aplay test executado (veja aplay-test.log)"
            fi
            # Re-aplica volume apos o teste.
            _user_run "pactl set-sink-volume $_final_sink 100%" >/dev/null 2>&1 || true
            _user_run "pactl set-sink-mute $_final_sink 0" >/dev/null 2>&1 || true
        fi
        log_inner "audio: pactl=$(_user_run 'pactl list short sinks' | tr '\n' ' ')"
        log_inner "audio: default_sink=$(_user_run 'pactl get-default-sink' 2>/dev/null || echo '?')"
        log_inner "audio: sink_volume=$(_user_run "pactl get-sink-volume $_final_sink" 2>/dev/null | head -1)"
    else
        log_inner "aviso: pactl ausente"
    fi
else
    log_inner "aviso: pipewire ausente; audio pode nao funcionar no Phosh"
fi

# Evita o console/blanking do kernel desligar o display de forma irrecuperavel.
# USB tethering (internet via cabo do notebook): configura usb0/usb1 por DHCP.
(
    while :; do
        for _u in usb0 usb1 enp0s20u1; do
            if [ -d "/sys/class/net/$_u" ]; then
                ip link set "$_u" up 2>/dev/null || true
                if ! ip addr show "$_u" 2>/dev/null | grep -q 'inet '; then
                    if command -v dhclient >/dev/null 2>&1; then
                        dhclient -v "$_u" >/var/log/usb-dhcp.log 2>&1 &
                    elif command -v udhcpc >/dev/null 2>&1; then
                        udhcpc -i "$_u" -b >/var/log/usb-dhcp.log 2>&1 &
                    fi
                fi
            fi
        done
        sleep 10
    done
) &

if command -v setterm >/dev/null 2>&1; then
    setterm -blank 0 -powersave off >/dev/tty0 2>/dev/null || setterm -blank 0 -powersave off 2>/dev/null || true
fi

# phoc.ini: usa o modo real aceito pelo driver DRM (DSI-1).
# O painel do A17 so anuncia 1080x2340@90 e @60: renderizamos em 1080x2340@60 com
# scale=1.5 (area logica ~720x1560, "720p") para reduzir carga de pixman e deixar
# a UI mais legivel (scale=2.25 deixava tudo muito pequeno).
mkdir -p /home/user/.config/phoc /home/user/.config/gtk-3.0 /home/user/.config/gtk-4.0 2>/dev/null || true
_DSI_MODES="$(cat /sys/class/drm/card0-DSI-1/modes 2>/dev/null || true)"
log_inner "modes DSI-1 no kernel: $(printf '%s' "$_DSI_MODES" | tr '\n' ' ')"
set_phoc_mode() {
    _pmode="$1"; _pscale="$2"
    # O phosh-session passa -C /etc/phosh/phoc.ini (se existir) ou
    # /usr/share/phosh/phoc.ini ao phoc. ~/.config/phoc.ini NAO e lido.
    mkdir -p /etc/phosh /home/user/.config/phoc 2>/dev/null || true
    cat > /etc/phosh/phoc.ini <<PHOCMODE
[output:DSI-1]
mode = $_pmode
scale = $_pscale
PHOCMODE
    cp -f /etc/phosh/phoc.ini /home/user/.config/phoc.ini 2>/dev/null || true
    cp -f /etc/phosh/phoc.ini /home/user/phoc.ini 2>/dev/null || true
    cp -f /etc/phosh/phoc.ini /home/user/.config/phoc/phoc.ini 2>/dev/null || true
    chown -R 1000:1000 /home/user/.config/phoc.ini /home/user/phoc.ini /home/user/.config/phoc 2>/dev/null || true
    chmod 0644 /etc/phosh/phoc.ini 2>/dev/null || true
    log_inner "phoc.ini: /etc/phosh/phoc.ini mode=$_pmode scale=$_pscale"
}
# Escala 3.0 (300%): area logica 360x780. Usar 60Hz (estavel, cores corretas);
# 90Hz causava distorcao grafica (listras coloridas) neste painel/driver.
set_phoc_mode "1080x2340@60Hz" "3.0"
# Backlight no maximo: o Android pode deixar o painel dimmed ao parar a UI.
for _bl in /sys/class/backlight/*/brightness /sys/class/leds/lcd-backlight/brightness; do
    [ -e "$_bl" ] || continue
    _mx="$(cat "${_bl%/*}/max_brightness" 2>/dev/null || true)"
    [ -n "$_mx" ] && echo "$_mx" > "$_bl" 2>/dev/null || true
done
log_inner "backlight ajustado para o maximo"

# CSS para o notch: empurra a barra inteira para baixo do notch central e margem segura nos cantos.
cat > /etc/gtk-3.0/gtk.css <<'GTKCSS'
phosh-top-panel { padding-top: 46px; padding-left: 20px; padding-right: 20px; min-height: 74px; }
phosh-top-panel .clock { margin-right: 140px; margin-end: 140px; }
* { box-shadow: none; text-shadow: none; }
window, dialog { border-radius: 0; }
GTKCSS
cat > /home/user/.config/gtk-3.0/gtk.css <<'GTKCSS'
phosh-top-panel { padding-top: 46px; padding-left: 20px; padding-right: 20px; min-height: 74px; }
phosh-top-panel .clock { margin-right: 140px; margin-end: 140px; }
* { box-shadow: none; text-shadow: none; }
window, dialog { border-radius: 0; }
GTKCSS
cat > /home/user/.config/gtk-4.0/gtk.css <<'GTKCSS'
phosh-top-panel { padding-top: 46px; padding-left: 20px; padding-right: 20px; min-height: 74px; }
phosh-top-panel .clock { margin-right: 140px; margin-end: 140px; }
* { box-shadow: none; text-shadow: none; }
window, dialog { border-radius: 0; }
GTKCSS
mkdir -p /etc/gtk-3.0 2>/dev/null || true
chown 1000:1000 /home/user/.config/gtk-3.0/gtk.css /home/user/.config/gtk-4.0/gtk.css 2>/dev/null || true

# Desliga o apagamento/bloqueio automatico da tela no Phosh (idle-delay=0).
_prepare_user_settings() {
    if command -v gsettings >/dev/null 2>&1; then
        su -s /bin/bash user -c '
            export HOME=/home/user USER=user LOGNAME=user
            export XDG_RUNTIME_DIR=/run/user/1000
            dbus-run-session -- sh -c "
                gsettings set org.gnome.desktop.session idle-delay 0
                gsettings set org.gnome.desktop.screensaver lock-enabled false
                gsettings set org.gnome.desktop.screensaver idle-activation-enabled false
                gsettings set org.gnome.settings-daemon.plugins.power idle-dim false
                gsettings set org.gnome.settings-daemon.plugins.power sleep-inactive-ac-timeout 0
                gsettings set org.gnome.settings-daemon.plugins.power sleep-inactive-battery-timeout 0
                gsettings set org.gnome.settings-daemon.plugins.power sleep-inactive-ac-type nothing
                gsettings set org.gnome.settings-daemon.plugins.power sleep-inactive-battery-type nothing
                gsettings set org.gnome.settings-daemon.plugins.power power-button-action nothing
                gsettings set org.gnome.desktop.lockdown disable-lock-screen true
                gsettings set org.gnome.desktop.interface enable-animations false
                gsettings set org.gnome.desktop.interface enable-hot-corners false
            "
        ' > /var/log/phosh-user-settings.log 2>&1 || true
        sleep 1
        log_inner "tela sempre ligada: idle-delay=$(su -s /bin/bash user -c 'export HOME=/home/user XDG_RUNTIME_DIR=/run/user/1000; dbus-run-session -- gsettings get org.gnome.desktop.session idle-delay' 2>/dev/null || echo '?')"
    else
        log_inner "aviso: gsettings ausente; tela pode apagar por inatividade"
    fi
}

run_session() {
    _renderer="$1"
    if [ "$_renderer" = "gles2" ]; then
        _slog=/var/log/phosh-session.log
    else
        _slog="/var/log/phosh-session.$_renderer.log"
    fi
    : > "$_slog"
    log_inner "iniciando phosh-session (WLR_RENDERER=$_renderer WLR_BACKENDS=drm,libinput)"
    (
        while :; do
            cp -f "$_slog" /tmp/run-out/phosh-session.live.log 2>/dev/null || true
            cp -f /var/log/seatd.log /tmp/run-out/seatd.log 2>/dev/null || true
            sleep 3
        done
    ) &
    _syncpid=$!
    # Watcher de resolucao/escala via wlr-randr (CPU/afinidade fica no host).
    (
        for _w in $(seq 1 100); do
            ls /run/user/1000/wayland-* >/dev/null 2>&1 && break
            sleep 0.2
        done
        _wl="$(ls /run/user/1000/wayland-* 2>/dev/null | head -1)"
        if [ -n "$_wl" ] && command -v wlr-randr >/dev/null 2>&1; then
            _wout="$(su -s /bin/bash user -c "export HOME=/home/user XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus WAYLAND_DISPLAY=${_wl##*/}; wlr-randr --output DSI-1 2>&1" || true)"
            log_inner "wlr-randr DSI-1: $_wout"
            case "$_wout" in
                *1080x2340*)
                    log_inner "modo 1080x2340 ativo; forçando scale=3.0"
                    su -s /bin/bash user -c "export HOME=/home/user XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus WAYLAND_DISPLAY=${_wl##*/}; wlr-randr --output DSI-1 --scale 3.0" >/tmp/run-out/wlr-scale.log 2>&1 || true
                    ;;
                *)
                    log_inner "aplicando fallback wlr-randr 1080x2340@60 scale=3.0"
                    su -s /bin/bash user -c "export HOME=/home/user XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus WAYLAND_DISPLAY=${_wl##*/}; wlr-randr --output DSI-1 --mode 1080x2340@60 --scale 3.0" >/tmp/run-out/wlr-fallback.log 2>&1 || true
                    set_phoc_mode "1080x2340@60Hz" "3.0"
                    ;;
            esac
        fi
        # Se o scale=2.25 nao for aceito, confirma o scale real e registra.
        if [ -n "$_wl" ] && command -v wlr-randr >/dev/null 2>&1; then
            sleep 1
            _wout2="$(su -s /bin/bash user -c "export HOME=/home/user XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus WAYLAND_DISPLAY=${_wl##*/}; wlr-randr --output DSI-1 2>&1" || true)"
            log_inner "wlr-randr DSI-1 final: $_wout2"
        fi
    ) &
    su -s /bin/bash user -c '
        cd /home/user || true
        export HOME=/home/user
        export USER=user
        export LOGNAME=user
        export XDG_RUNTIME_DIR=/run/user/1000
        export DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus
        export XDG_SESSION_TYPE=wayland
        export XDG_CURRENT_DESKTOP=Phosh:GNOME
        export LIBSEAT_BACKEND=seatd
        export WLR_BACKENDS=drm,libinput
        export WLR_DRM_DEVICES=/dev/dri/card0
        export WLR_RENDERER='"$_renderer"'
        export WLR_RENDERER_ALLOW_SOFTWARE=1
        export LIBGL_ALWAYS_SOFTWARE=1
        export GALLIUM_DRIVER=llvmpipe
        export LP_NUM_THREADS=4
        export WLR_DRM_NO_MODIFIERS=1
        export WLR_SCENE_DISABLE_DIRECT_SCANOUT=1
        export WLR_DRM_NO_ATOMIC=1
        export WLR_NO_HARDWARE_CURSORS=1
        export WLR_DEBUG=error
        export NO_AT_BRIDGE=1
        export QT_QPA_PLATFORM=wayland
        export SDL_VIDEODRIVER=wayland
        export MOZ_ENABLE_WAYLAND=1
        export WLR_LIBINPUT_NO_DEVICES=1
        export GSK_RENDERER=cairo
        if [ -S /run/user/1000/bus ]; then
            exec phosh-session
        fi
        exec dbus-run-session -- phosh-session
    ' >> "$_slog" 2>&1
    _rc=$?
    kill "$_syncpid" 2>/dev/null || true
    wait "$_syncpid" 2>/dev/null || true
    cp -f "$_slog" /tmp/run-out/phosh-session.live.log 2>/dev/null || true
    cp -f /var/log/seatd.log /tmp/run-out/seatd.log 2>/dev/null || true
    return $_rc
}

# Encerra os processos do usuario 'user' (sessao Phosh) para destravar o su.
_kill_user_procs() {
    for _d in /proc/[0-9]*; do
        [ -d "$_d" ] || continue
        _p="${_d#/proc/}"
        [ "$_p" = "$$" ] && continue
        _u="$(awk '/^Uid:/{print $2}' "$_d/status" 2>/dev/null || true)"
        if [ "$_u" = "1000" ]; then
            kill -TERM "$_p" 2>/dev/null || true
        fi
    done
    sleep 1
    for _d in /proc/[0-9]*; do
        [ -d "$_d" ] || continue
        _p="${_d#/proc/}"
        _u="$(awk '/^Uid:/{print $2}' "$_d/status" 2>/dev/null || true)"
        if [ "$_u" = "1000" ]; then
            kill -KILL "$_p" 2>/dev/null || true
        fi
    done
}

# Se o compositor nao criar o socket Wayland em PHOSH_START_TIMEOUT segundos,
# aborta a sessao: o script termina e o Android e restaurado sozinho.
_start_watchdog() {
    rm -f /tmp/phosh-timeout
    (
        _w=0
        _lim="${PHOSH_START_TIMEOUT:-45}"
        while [ "$_w" -lt "$_lim" ]; do
            if ls /run/user/1000/wayland-* >/dev/null 2>&1; then
                exit 0
            fi
            if [ ! -S /run/seatd.sock ]; then
                exit 0
            fi
            sleep 1
            _w=$((_w + 1))
        done
        if ! ls /run/user/1000/wayland-* >/dev/null 2>&1; then
            : > /tmp/phosh-timeout
            log_inner "ERRO: Phosh nao iniciou em ${_lim}s (sem socket Wayland). Abortando e restaurando o Android."
            send_report "timeout-start"
            _kill_user_procs
        fi
    ) &
    SESSION_WATCHDOG_PID=$!
}
# Power watcher movido para o lado Android (outer); evita duplicacao e gargalo de CPU.
# Agente polkit + gnome-keyring para prompts de autenticacao (Wi-Fi com senha).
_POLKIT_AGENT="$(find /usr/lib -name 'polkit-*-authentication-agent*' 2>/dev/null | head -1)"
if [ -n "$_POLKIT_AGENT" ] && [ -x "$_POLKIT_AGENT" ]; then
    su -s /bin/sh user -c "export HOME=/home/user XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus; $_POLKIT_AGENT" >/tmp/run-out/polkit-agent.log 2>&1 &
    log_inner "polkit agent iniciado: $_POLKIT_AGENT"
else
    log_inner "aviso: polkit agent nao encontrado (prompts Wi-Fi podem falhar)"
fi
if command -v gnome-keyring-daemon >/dev/null 2>&1; then
    su -s /bin/sh user -c "export HOME=/home/user XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus; gnome-keyring-daemon --start --components=secrets" >/tmp/run-out/keyring.log 2>&1 || true
    log_inner "gnome-keyring iniciado"
fi
_prepare_user_settings
_start=$(date +%s 2>/dev/null || echo 0)
_start_watchdog
# Tenta pixman primeiro (estavel, sem artefatos); cai para gles2 se falhar.
run_session pixman
SESSION_RC=$?
if [ "$SESSION_RC" -ne 0 ] && grep -q 'scale=2.25' /home/user/.config/phoc.ini 2>/dev/null; then
    log_inner "pixman falhou com scale=2.25; aplicando fallback 1080x2340@60 scale=1.75 e repetindo"
    set_phoc_mode "1080x2340@60Hz" "1.75"
    run_session pixman
    SESSION_RC=$?
fi
if [ "$SESSION_RC" -ne 0 ]; then
    log_inner "pixman falhou (rc=$SESSION_RC); tentando gles2"
    run_session gles2
    SESSION_RC=$?
fi
kill "$SESSION_WATCHDOG_PID" 2>/dev/null || true
wait "$SESSION_WATCHDOG_PID" 2>/dev/null || true
true
_end=$(date +%s 2>/dev/null || echo 0)
log_inner "phosh-session terminou (rc=$SESSION_RC, $((_end - _start))s)"
tail -100 /var/log/phosh-session.pixman.log 2>/dev/null | while IFS= read -r _l; do log_inner "sessao-pixman: $_l"; done
tail -100 /var/log/phosh-session.log 2>/dev/null | while IFS= read -r _l; do log_inner "sessao-gles2: $_l"; done
send_report "session"

if [ -f /tmp/phosh-timeout ]; then
    log_inner "watchdog de inicio disparou; nao vou tentar gles2"
else
    # Se o pixman falhou rapido, tenta o renderer gles2 como alternativa.
    if [ "$SESSION_RC" -ne 0 ] && [ $((_end - _start)) -lt 45 ]; then
        log_inner "tentando novamente com renderer gles2"
        _start_watchdog
        run_session gles2
        SESSION_RC=$?
        kill "$SESSION_WATCHDOG_PID" 2>/dev/null || true
        wait "$SESSION_WATCHDOG_PID" 2>/dev/null || true
        log_inner "phosh-session (gles2) terminou (rc=$SESSION_RC)"
        tail -100 /var/log/phosh-session.log 2>/dev/null | while IFS= read -r _l; do log_inner "sessao-gles2: $_l"; done
        send_report "gles2"
    fi
fi

log_inner "--- seatd.log (tail) ---"
tail -60 /var/log/seatd.log 2>/dev/null || true
# Copia logs de Wi-Fi/audio para local recuperavel no Android (RUN_DIR).
cp -f /var/log/nm.log /tmp/run-out/nm.log 2>/dev/null || true
cp -f /var/log/wpa.log /tmp/run-out/wpa.log 2>/dev/null || true
cp -f /var/log/ucm.log /tmp/run-out/ucm.log 2>/dev/null || true
cp -f /var/log/pipewire*.log /tmp/run-out/ 2>/dev/null || true
cp -f /var/log/seatd.log /tmp/run-out/seatd.log 2>/dev/null || true
[ -f /tmp/run-out/wifi-diag.txt ] || true
# Consolida os logs principais em um unico arquivo persistente (RUN_DIR),
# para o diagnostico sobreviver ao retorno ao Android.
"$SCRIPT_DIR/phosh_diag.sh" >/dev/null 2>&1 || true
send_report "final"

kill "$SEATD_PID" 2>/dev/null || true
wait "$SEATD_PID" 2>/dev/null || true
exit "$SESSION_RC"
INNER_EOF
chmod 0755 "$MNT/tmp/phosh-inner.sh"

# Compatibilidade: unshare varia muito no Android (toybox/busybox/util-linux).
# Tentamos modos em ordem de preferencia; /proc ja esta bind-mounted no chroot.
# Watcher do botao power no lado Android (getevent disponivel aqui).
# Usa o backlight real (/sys/class/backlight/panel) sem desligar o CRTC DRM
# e bloqueia o touchscreen enquanto a tela esta apagada.
_power_log() { printf '[%s] [power] %s\n' "$(date '+%H:%M:%S' 2>/dev/null || echo '--:--:--')" "$*" >> "$RUN_DIR/wlr-power.log" 2>/dev/null || true; }
_power_brightness_files() {
    for _b in /sys/class/backlight/*/brightness /sys/class/leds/lcd-backlight/brightness; do
        [ -e "$_b" ] && [ -w "$_b" ] 2>/dev/null && printf '%s\n' "$_b"
    done
    return 0
}
_power_touch_events() {
    for _ev in /dev/input/event*; do
        [ -c "$_ev" ] || continue
        _evname="${_ev##*/}"
        _cap="/sys/class/input/$_evname/device/capabilities/abs"
        [ -r "$_cap" ] || continue
        set -- $(cat "$_cap" 2>/dev/null)
        _wi=$(( 53 / 64 )); _bi=$(( 53 % 64 ))
        [ $# -gt "$_wi" ] || continue
        eval "_wv=\${$((_wi + 1))}"
        _val=$(( 16#$_wv )) 2>/dev/null || continue
        if [ $(( (_val >> _bi) & 1 )) -eq 1 ]; then
            printf '%s\n' "$_ev"
        fi
    done
    return 0
}
_power_toggle() {
    _plock="$RUN_DIR/power.lock"
    _pwait=0
    while ! mkdir "$_plock" 2>/dev/null; do
        _pwait=$((_pwait + 1)); [ "$_pwait" -gt 30 ] && break
        sleep 0.1
    done
    _pstate="$RUN_DIR/power.state"
    [ -f "$_pstate" ] || echo on > "$_pstate"
    _cur="$(cat "$_pstate" 2>/dev/null)"
    if [ "$_cur" = "on" ]; then
        echo off > "$_pstate"
        : > "$RUN_DIR/power-brightness"
        for _bf in $(_power_brightness_files); do
            _bv="$(cat "$_bf" 2>/dev/null || echo 180)"
            printf '%s %s\n' "$_bv" "$_bf" >> "$RUN_DIR/power-brightness"
            echo 0 > "$_bf" 2>/dev/null || true
        done
        : > "$RUN_DIR/power-touchmodes"
        for _ts in $(_power_touch_events); do
            _tm="$(stat -c '%a' "$_ts" 2>/dev/null || echo 660)"
            printf '%s %s\n' "$_tm" "$_ts" >> "$RUN_DIR/power-touchmodes"
            chmod 000 "$_ts" 2>/dev/null || true
        done
        _power_log "tela apagada (backlight=0, touch bloqueado)"
    else
        echo on > "$_pstate"
        while read -r _tm _ts; do
            [ -n "${_ts:-}" ] || continue
            chmod "$_tm" "$_ts" 2>/dev/null || true
        done < "$RUN_DIR/power-touchmodes" 2>/dev/null || true
        while read -r _bv _bf; do
            [ -n "${_bf:-}" ] || continue
            echo "$_bv" > "$_bf" 2>/dev/null || true
        done < "$RUN_DIR/power-brightness" 2>/dev/null || true
        rm -f "$RUN_DIR/power-touchmodes" "$RUN_DIR/power-brightness" 2>/dev/null || true
        _power_log "tela ligada (brilho e touch restaurados)"
    fi
    echo phosh_dualboot > /sys/power/wake_lock 2>/dev/null || true
    echo off > /sys/power/autosleep 2>/dev/null || true
    rmdir "$_plock" 2>/dev/null || true
}
(
    echo on > "$RUN_DIR/power.state" 2>/dev/null || true
    rm -f "$RUN_DIR/power-brightness" "$RUN_DIR/power-touchmodes" 2>/dev/null || true
    _pdevs=0
    # Monitora apenas dispositivos com KEY_POWER (bit 116) nas capabilities,
    # evitando getevent em touchscreen/mouse (gargalo de CPU/toque).
    for _dev in /dev/input/event*; do
        [ -c "$_dev" ] || continue
        _evname="${_dev##*/}"
        _cap="/sys/class/input/$_evname/device/capabilities/key"
        [ -r "$_cap" ] || continue
        set -- $(cat "$_cap" 2>/dev/null)
        _wi=$(( 116 / 64 )); _bi=$(( 116 % 64 ))
        [ $# -gt "$_wi" ] || continue
        eval "_wv=\${$((_wi + 1))}"
        _val=$(( 16#$_wv )) 2>/dev/null || continue
        [ $(( (_val >> _bi) & 1 )) -eq 1 ] || continue
        _pdevs=$((_pdevs + 1))
        _power_log "monitorando KEY_POWER em $_dev"
        (
            while :; do
                getevent "$_dev" 2>/dev/null | while IFS= read -r _et _ec _ev; do
                    [ -n "$_et" ] || continue
                    _type=$((0x$_et)) 2>/dev/null || continue
                    [ "$_type" -eq 1 ] || continue
                    _code=$((0x$_ec)) 2>/dev/null || continue
                    [ "$_code" -eq 116 ] || continue
                    _value=$((0x$_ev)) 2>/dev/null || continue
                    [ "$_value" -eq 1 ] || continue
                    _power_toggle
                done
                sleep 1
            done
        ) &
    done
    _power_log "watcher de power ativo em $_pdevs dispositivo(s)"
    wait
) &
_OUTER_POWER_PID=$!
log "watcher de power (Android) iniciado (pid $_OUTER_POWER_PID)"

# Aplica governor performance em TODOS os nucleos (maximiza responsividade).
for _g in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do
    [ -w "$_g" ] && echo performance > "$_g" 2>/dev/null || true
done
log "governor performance aplicado em todos os nucleos"
# Backlight no maximo antes de entrar no Phosh (evita tela escura).
for _bl in /sys/class/backlight/*/brightness /sys/class/leds/lcd-backlight/brightness; do
    [ -e "$_bl" ] || continue
    _mx="$(cat "${_bl%/*}/max_brightness" 2>/dev/null || true)"
    [ -n "$_mx" ] && echo "$_mx" > "$_bl" 2>/dev/null || true
done

# Libera os nucleos Cortex-A76 (cpu6,7) para o Phosh: a sessao e lancada pelo app
# em um cgroup restrito (cpu0,1). Move este processo para um cgroup com todos
# os nucleos e restringe o framework Android aos nucleos 0-5.
for _cg in /dev/cpuset/top-app /dev/cpuset/foreground /sys/fs/cgroup/cpuset/top-app /sys/fs/cgroup/cpuset/foreground; do
    if [ -w "$_cg/cgroup.procs" ] 2>/dev/null; then
        if echo $$ > "$_cg/cgroup.procs" 2>/dev/null; then
            log "sessao movida para $_cg (cpus=$(cat "$_cg/cpuset.cpus" 2>/dev/null))"
            break
        fi
    fi
done
for _ap in $(pidof zygote zygote64 system_server 2>/dev/null); do
    taskset -ap 3f "$_ap" >/dev/null 2>&1 || true
done
log "framework Android restrito aos nucleos 0-5 (mask 3f)"
_CPU_WATCHER_PID=""
# Watcher de afinidade: aplica taskset -pc 6,7 e renice -15 no compositor
# (phoc) quando ele aparecer. Polling rapido (1s) para nao perder a janela.
(
    _aff_applied=""
    while :; do
        for _pid in $(pidof phoc 2>/dev/null); do
            case " $_aff_applied " in *" $_pid "*) continue ;; esac
            if taskset -ap c0 "$_pid" >> "$RUN_DIR/cpu-affinity.log" 2>&1; then
                renice -n -15 -p "$_pid" >> "$RUN_DIR/cpu-affinity.log" 2>&1 || true
                _aff_applied="$_aff_applied $_pid"
                log "afinidade aplicada: phoc pid=$_pid mask=c0 nice=-15"
            fi
        done
        sleep 1
    done
) &
_CPU_AFFINITY_PID=$!
log "watcher de afinidade (cpu6,7) iniciado (pid $_CPU_AFFINITY_PID)"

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
        PHOSH_IN_PIDNS=1 PHOSH_SELECTED_DE="$SELECTED_DE" $UNSHARE_PREFIX --pid --fork --mount-proc chroot "$MNT" /bin/bash /tmp/phosh-inner.sh
        SESSION_RC=$?
        ;;
    pid-fork)
        PHOSH_IN_PIDNS=1 PHOSH_SELECTED_DE="$SELECTED_DE" $UNSHARE_PREFIX --pid --fork chroot "$MNT" /bin/bash /tmp/phosh-inner.sh
        SESSION_RC=$?
        ;;
    pid-fork-short)
        PHOSH_IN_PIDNS=1 PHOSH_SELECTED_DE="$SELECTED_DE" $UNSHARE_PREFIX -p -f chroot "$MNT" /bin/bash /tmp/phosh-inner.sh
        SESSION_RC=$?
        ;;
    pid)
        PHOSH_IN_PIDNS=1 PHOSH_SELECTED_DE="$SELECTED_DE" $UNSHARE_PREFIX --pid chroot "$MNT" /bin/bash /tmp/phosh-inner.sh
        SESSION_RC=$?
        ;;
    pid-short)
        PHOSH_IN_PIDNS=1 PHOSH_SELECTED_DE="$SELECTED_DE" $UNSHARE_PREFIX -p chroot "$MNT" /bin/bash /tmp/phosh-inner.sh
        SESSION_RC=$?
        ;;
    none)
        log "aviso: unshare indisponivel/incompativel; iniciando sem PID namespace"
        PHOSH_IN_PIDNS=0 PHOSH_SELECTED_DE="$SELECTED_DE" chroot "$MNT" /bin/bash /tmp/phosh-inner.sh
        SESSION_RC=$?
        ;;
esac
# Copia logs para fora do chroot (facil de coletar pelo diag)
mkdir -p "$RUN_DIR" 2>/dev/null || true
for _lf in seatd.log phosh-session.log phosh-session.gles2.log phosh-session.pixman.log phosh-session.last.log; do
    [ -f "$MNT/var/log/$_lf" ] && cp -f "$MNT/var/log/$_lf" "$RUN_DIR/$_lf" 2>/dev/null || true
done
# Copia o log mais recente da sessao para phosh-session.log (compatibilidade)
if [ -s "$MNT/var/log/phosh-session.pixman.log" ] && [ ! -s "$MNT/var/log/phosh-session.log" ]; then
    cp -f "$MNT/var/log/phosh-session.pixman.log" "$RUN_DIR/phosh-session.log" 2>/dev/null || true
fi

# Envia o log completo para a VPS de dentro do chroot (funciona mesmo se o
# processo do app Android nao estiver mais vivo).
_upload_via_chroot() {
    _tag="$1"
    _src="$MNT/tmp/phosh-report"
    mkdir -p "$_src" 2>/dev/null || return 0
    {
        echo "===== PhoshDualBoot Android report ($_tag) ====="
        echo "date=$(date 2>/dev/null)"
        echo "report_id=$REPORT_ID"
        echo "session_rc=${SESSION_RC:-?}"
        echo "---- phosh-diag ----"
        cat "$MNT/tmp/phosh-diag.txt" 2>/dev/null || echo '(sem phosh-diag)'
        echo "---- boot.log (tail) ----"
        tail -n 500 "$BASE/boot.log" 2>/dev/null || true
        for _f in "$RUN_DIR"/*.log; do
            [ -f "$_f" ] || continue
            echo "---- $_f ----"
            tail -n 250 "$_f" 2>/dev/null || true
        done
    } > "$_src/android-$_tag.txt" 2>/dev/null
    _un="${REPORT_ID}-android-${_tag}.log"
    if [ -x "$MNT/usr/bin/curl" ]; then
        if chroot "$MNT" /usr/bin/curl -sS --max-time 20 -X POST -H "X-Upload-Token: $REPORT_TOKEN" -H "X-Filename: $_un" \
            --data-binary "@/tmp/phosh-report/android-$_tag.txt" "$REPORT_URL" >/dev/null 2>&1; then
            log "log remoto enviado para a VPS (chroot/curl): $_un"
            return 0
        fi
    fi
    if [ -x "$MNT/bin/busybox" ]; then
        if chroot "$MNT" /bin/busybox wget -q -T 20 -O /dev/null --header="X-Upload-Token: $REPORT_TOKEN" --header="X-Filename: $_un" \
            --post-file="/tmp/phosh-report/android-$_tag.txt" "$REPORT_URL" >/dev/null 2>&1; then
            log "log remoto enviado para a VPS (chroot/busybox): $_un"
            return 0
        fi
    fi
    log "aviso: envio remoto pelo chroot falhou (o app tambem envia o log)"
    return 1
}
_upload_via_chroot "session-end"
rm -f "$MNT/tmp/phosh-inner.sh" 2>/dev/null || true

if [ -n "${_OUTER_POWER_PID:-}" ]; then kill "$_OUTER_POWER_PID" 2>/dev/null || true; wait "$_OUTER_POWER_PID" 2>/dev/null || true; fi
if [ -n "${_CPU_WATCHER_PID:-}" ]; then kill "$_CPU_WATCHER_PID" 2>/dev/null || true; wait "$_CPU_WATCHER_PID" 2>/dev/null || true; fi
if [ -n "${_CPU_AFFINITY_PID:-}" ]; then kill "$_CPU_AFFINITY_PID" 2>/dev/null || true; wait "$_CPU_AFFINITY_PID" 2>/dev/null || true; fi
for _p in /proc/[0-9]*; do
    [ -d "$_p" ] || continue
    _cmd="$(tr '\0' ' ' < "$_p/cmdline" 2>/dev/null || true)"
    case "$_cmd" in
        *getevent*|*enter_phosh.sh*power*|*power-watch*) kill "${_p#/proc/}" 2>/dev/null || true ;;
    esac
done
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
