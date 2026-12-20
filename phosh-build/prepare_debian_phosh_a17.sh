#!/usr/bin/env bash
set -euo pipefail

BUILD_DIR="$HOME/phosh-build"
IMG="$BUILD_DIR/debian-phosh-a17.img"
MNT="$BUILD_DIR/mnt"
MIRROR="$(printf '%s' 'aHR0cDovL2RlYi5kZWJpYW4ub3JnL2RlYmlhbg==' | base64 -d)"

if [ "$(id -u)" -ne 0 ]; then
    echo "Execute este script com sudo: sudo bash $0"
    exit 1
fi

mkdir -p "$BUILD_DIR" "$MNT"

echo "[1/5] Criando imagem de 6144 MB..."
rm -f "$IMG"
truncate -s 6144M "$IMG"
mkfs.ext4 -F "$IMG"

echo "[2/5] Montando imagem..."
mount -o loop "$IMG" "$MNT"

cleanup_mounts() {
    set +e
    umount "$MNT/dev/pts" 2>/dev/null
    umount "$MNT/dev" 2>/dev/null
    umount "$MNT/proc" 2>/dev/null
    umount "$MNT/sys" 2>/dev/null
    umount "$MNT" 2>/dev/null
}
trap cleanup_mounts EXIT

echo "[3/5] Executando debootstrap arm64 trixie..."
debootstrap --arch=arm64 trixie "$MNT" "$MIRROR"

echo "[4/5] Montando pseudo-sistemas e instalando pacotes..."
mount --bind /dev "$MNT/dev"
mount --bind /dev/pts "$MNT/dev/pts"
mount --bind /proc "$MNT/proc"
mount --bind /sys "$MNT/sys"
cp /etc/resolv.conf "$MNT/etc/resolv.conf"

chroot "$MNT" /bin/bash -c '
set -e
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y \
  phosh-core phoc squeekboard kgx nautilus gnome-control-center \
  seatd libseat1 dbus-x11 polkitd pkexec \
  libgl1-mesa-dri mesa-vulkan-drivers mesa-utils libinput-tools xwayland \
  sudo locales network-manager curl wget nano ca-certificates \
  pipewire wireplumber pipewire-pulse pipewire-alsa alsa-utils
'

# Locales
sed -i 's/^# *pt_BR.UTF-8 UTF-8/pt_BR.UTF-8 UTF-8/' "$MNT/etc/locale.gen"
sed -i 's/^# *en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/' "$MNT/etc/locale.gen"
chroot "$MNT" locale-gen
printf 'LANG=pt_BR.UTF-8\n' > "$MNT/etc/default/locale"

# Usuário e grupos
chroot "$MNT" groupadd -g 1000 user 2>/dev/null || true
for g in sudo video input render audio plugdev netdev; do
    chroot "$MNT" groupadd -f "$g" >/dev/null 2>&1 || true
done
chroot "$MNT" useradd -u 1000 -g 1000 -m -s /bin/bash user 2>/dev/null || true
echo 'user:1234' | chroot "$MNT" chpasswd
echo 'root:1234' | chroot "$MNT" chpasswd
chroot "$MNT" usermod -aG sudo,video,input,render,audio,plugdev,netdev user
printf '%%sudo ALL=(ALL:ALL) NOPASSWD:ALL\n' > "$MNT/etc/sudoers.d/user-nopasswd"
chmod 440 "$MNT/etc/sudoers.d/user-nopasswd"
mkdir -p "$MNT/home/user/AndroidDownloads"
chroot "$MNT" chown 1000:1000 /home/user/AndroidDownloads

# Limpeza
chroot "$MNT" apt-get clean
rm -rf "$MNT/var/lib/apt/lists/"*

echo "[5/5] Desmontando..."
umount "$MNT/dev/pts"
umount "$MNT/dev"
umount "$MNT/proc"
umount "$MNT/sys"
umount "$MNT"
trap - EXIT

echo "Verificando integridade..."
e2fsck -fy "$IMG"

echo "Compactando..."
zstd -T0 -6 "$IMG" -o "$BUILD_DIR/debian-phosh-a17.img.zst" -f

echo "Concluído."
du -h "$BUILD_DIR/debian-phosh-a17.img.zst"
