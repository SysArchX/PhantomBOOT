#!/usr/bin/env bash
# prepare_rootfs.sh
# Prepara a imagem Debian 13 (Trixie) ARM64 para o PhoshDualBoot.
# Execute em uma maquina Linux ARM64 (com sudo/root), com a imagem desmontada ou ja montada.
#
# Uso:
#   sudo ./scripts/prepare_rootfs.sh
#   sudo PHOSH_IMG=/caminho/debian-phosh.img PHOSH_MNT=/caminho/mnt ./scripts/prepare_rootfs.sh

set -Eeuo pipefail

log()  { printf '[prepare_rootfs] %s\n' "$*"; }
die()  { printf '[prepare_rootfs] ERRO: %s\n' "$*" >&2; exit 1; }

if [ "$(id -u)" -ne 0 ]; then
    die "execute como root: sudo $0"
fi

TARGET_HOME="${HOME:-/root}"
if [ -n "${SUDO_USER:-}" ] && [ "${SUDO_USER}" != "root" ]; then
    TARGET_HOME="$(getent passwd "$SUDO_USER" | cut -d: -f6)"
fi

IMG="${PHOSH_IMG:-${TARGET_HOME}/phosh-build/debian-phosh.img}"
MNT="${PHOSH_MNT:-${TARGET_HOME}/phosh-build/mnt}"

[ -f "$IMG" ] || die "imagem nao encontrada: $IMG"
[ -r "$IMG" ] || die "sem permissao de leitura para: $IMG"

for tool in losetup mount umount chroot mountpoint; do
    command -v "$tool" >/dev/null 2>&1 || die "ferramenta ausente no host: $tool"
done

MOUNTS=()
LOOP_DEV=""
IMAGE_MOUNTED_BY_US=0

cleanup() {
    local rc=$?
    local i mp
    set +e
    trap - EXIT INT TERM

    for ((i = ${#MOUNTS[@]} - 1; i >= 0; i--)); do
        mp="${MOUNTS[$i]}"
        if ! umount "$mp" 2>/dev/null; then
            sleep 0.3
            if ! umount "$mp" 2>/dev/null; then
                log "aviso: usando umount -lf em $mp"
                umount -lf "$mp" 2>/dev/null || true
            fi
        fi
    done

    if [ "$IMAGE_MOUNTED_BY_US" -eq 1 ] && [ -n "$LOOP_DEV" ]; then
        losetup -d "$LOOP_DEV" 2>/dev/null || true
    fi

    exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

track_mount() {
    MOUNTS+=("$1")
}

# Um bind so e necessario quando o destino ainda nao esta montado.
ensure_bind() {
    local src="$1"
    local dst="$2"

    [ -e "$src" ] || die "origem do bind nao existe: $src"
    mkdir -p "$dst"

    if mountpoint -q "$dst"; then
        log "bind ja ativo, mantendo: $dst"
        return 0
    fi

    mount --bind "$src" "$dst" || die "falha no mount --bind $src $dst"
    track_mount "$dst"
    log "bind: $src -> $dst"
}

if mountpoint -q "$MNT"; then
    log "imagem ja montada em $MNT; reutilizando"
else
    mkdir -p "$MNT"
    LOOP_DEV="$(losetup -f --show "$IMG")" || die "nenhum loop device livre"
    [ -n "$LOOP_DEV" ] || die "losetup nao retornou loop device"

    log "montando $IMG via $LOOP_DEV em $MNT"
    mount -t ext4 -o rw,noatime,nodiratime "$LOOP_DEV" "$MNT" \
        || die "falha ao montar $IMG (ext4)"
    IMAGE_MOUNTED_BY_US=1
    track_mount "$MNT"
fi

[ -d "$MNT/etc" ] && [ -d "$MNT/usr" ] \
    || die "$MNT nao parece um rootfs Debian valido"

# Necessarios para apt, chroot e para o seatd/phoc conversarem com o kernel.
ensure_bind /dev "$MNT/dev"
ensure_bind /dev/pts "$MNT/dev/pts"
ensure_bind /proc "$MNT/proc"
ensure_bind /sys "$MNT/sys"

# DNS funcional durante o apt-get. O enter_phosh.sh reaplica isso no boot.
log "configurando resolv.conf temporario do rootfs"
if [ -L "$MNT/etc/resolv.conf" ]; then
    rm -f "$MNT/etc/resolv.conf"
fi
printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\n' > "$MNT/etc/resolv.conf"

log "instalando pacotes e configurando o usuario user dentro do chroot"
chroot "$MNT" /usr/bin/env -i \
    PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    HOME=/root \
    TERM=dumb \
    LANG=C.UTF-8 \
    DEBIAN_FRONTEND=noninteractive \
    /bin/bash -s <<'CHROOT_SCRIPT'
set -Eeuo pipefail

export DEBIAN_FRONTEND=noninteractive

echo "[chroot] atualizando lista de pacotes"
# Habilita non-free/non-free-firmware para firmware de Wi-Fi (MediaTek etc.).
sed -i 's/ main$/ main contrib non-free non-free-firmware/' /etc/apt/sources.list 2>/dev/null || true
for f in /etc/apt/sources.list.d/*.list /etc/apt/sources.list.d/*.sources; do
    [ -e "$f" ] || continue
    sed -i 's/ main$/ main contrib non-free non-free-firmware/' "$f" 2>/dev/null || true
done
apt-get update

# Remove pacotes residuais de testes anteriores.
apt-get purge -y foot konsole sxmo-utils sway waybar wofi lisgd wvkbd plasma-mobile kwin-wayland 2>/dev/null || true
apt-get autoremove -y 2>/dev/null || true

echo "[chroot] instalando seatd, Mesa, evtest e utilitarios"
apt-get install -y --no-install-recommends \
    seatd \
    libseat1 \
    libgl1-mesa-dri \
    mesa-vulkan-drivers \
    evtest \
    mesa-utils \
    xwayland \
    wlr-randr \
    ca-certificates \
    pulseaudio \
    pipewire \
    wireplumber \
    pipewire-pulse \
    pipewire-alsa \
    libspa-0.2-modules \
    alsa-ucm-conf \
    alsa-utils \
    network-manager \
    isc-dhcp-client \
    wpasupplicant \
    policykit-1 \
    polkitd \
    elogind \
    libpam-elogind \
    gnome-keyring \
    libpam-gnome-keyring \
    locales \
    squeekboard \
    rfkill \
    iproute2 \
    iw \
    firmware-mediatek \
    firmware-misc-nonfree \
    firmware-linux-nonfree \
    epiphany-browser \
    gstreamer1.0-plugins-base \
    gstreamer1.0-plugins-good \
    gstreamer1.0-plugins-bad \
    gstreamer1.0-libav \
    fonts-noto \
    fonts-noto-color-emoji \
    fastfetch \
    htop \
    btop \
    neofetch \
    vim \
    nano \
    curl \
    wget \
    git \
    tmux

# Garante os grupos usados por DRM (/dev/dri) e entrada (/dev/input).
for grp in video input render audio; do
    if ! getent group "$grp" >/dev/null; then
        groupadd --system "$grp"
    fi
done

# O usuario user(1000:1000) ja deve existir na imagem. Se faltar, cria.
if ! getent passwd user >/dev/null; then
    if ! getent group 1000 >/dev/null; then
        groupadd -g 1000 user
    fi
    useradd -m -u 1000 -g 1000 -s /bin/bash user
    echo "[chroot] usuario user criado com UID/GID 1000"
fi

usermod -aG video,input,render,audio,netdev user

# Gera locale pt_BR.UTF-8.
if [ -f /etc/locale.gen ]; then
    sed -i 's/^# *pt_BR.UTF-8 UTF-8/pt_BR.UTF-8 UTF-8/' /etc/locale.gen 2>/dev/null || true
    grep -q '^pt_BR.UTF-8' /etc/locale.gen 2>/dev/null || echo 'pt_BR.UTF-8 UTF-8' >> /etc/locale.gen
    locale-gen 2>/dev/null || true
fi
echo 'LANG=pt_BR.UTF-8' > /etc/default/locale 2>/dev/null || true

echo "[chroot] grupos do usuario:"
id user

for cmd in seatd phosh-session phoc dbus-run-session su; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        echo "[chroot] AVISO: comando nao encontrado: $cmd" >&2
    fi
done

for required in seatd phosh-session phoc; do
    if ! command -v "$required" >/dev/null 2>&1; then
        echo "[chroot] ERRO: comando obrigatorio ausente na imagem: $required" >&2
        echo "[chroot] ERRO: verifique a instalacao de seatd/phosh-core/phoc." >&2
        exit 1
    fi
done

# O seatd usa /run/seatd.sock. /run precisa existir no rootfs.
mkdir -p /run
chmod 0755 /run

apt-get clean
echo "[chroot] preparo concluido"
CHROOT_SCRIPT

log "rootfs pronto: $IMG"
log "grupos aplicados: video,input,render -> user (UID 1000)"
