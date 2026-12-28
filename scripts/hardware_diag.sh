#!/system/bin/sh
# hardware_diag.sh
# Coletor de hardware/drivers/GPU para o primeiro boot em cada dispositivo.
# Roda como root antes de parar o Android.
#
# Gera:
#   $BASE/hardware_report.txt        (Android, sobrevive ao retorno ao Android)
#   $MNT/tmp/hardware_report.txt     (visivel dentro do chroot)
#   $MNT/tmp/render_mode.txt         ("gles2" ou "pixman")
#
# O modo de render e escolhido assim:
#   gles2  -> existe /dev/dri/renderD* E bibliotecas EGL/GLES2 E driver Mesa (dri)
#   pixman -> qualquer outro caso (GPU sem render node, sem Mesa ou sem EGL/GLES2)
#
# Uso: /system/bin/sh hardware_diag.sh
# Forcar nova coleta: PHOSH_HW_DIAG_FORCE=1

set -u

PATH="/data/adb/ksu/bin:/data/adb/ap/bin:/data/adb/magisk:/system/bin:/system/xbin:/vendor/bin:$PATH"
export PATH

BASE="${PHOSH_BASE:-/data/local/linux}"
MNT="${PHOSH_MNT:-$BASE/mnt}"
OUT="$BASE/hardware_report.txt"
FORCE="${PHOSH_HW_DIAG_FORCE:-0}"

_prop() { getprop "$1" 2>/dev/null | tr '\r\n' ' ' | sed 's/[[:space:]]*$//'; }

KEY="_model=$(_prop ro.product.model)|_hw=$(_prop ro.hardware)|_board=$(_prop ro.product.board)|_sdk=$(_prop ro.build.version.sdk)"
[ "$KEY" = "_model=|_hw=|_board=|_sdk=" ] && KEY="unknown"

if [ "$FORCE" != "1" ] && [ -s "$OUT" ] && grep -q "^device_key=${KEY}$" "$OUT" 2>/dev/null; then
    _rec="$(grep '^recommended_renderer=' "$OUT" 2>/dev/null | head -1 | cut -d= -f2)"
    case "$_rec" in gles2|pixman) ;; *) _rec="pixman" ;; esac
    if [ -d "$MNT/tmp" ]; then
        printf '%s\n' "$_rec" > "$MNT/tmp/render_mode.txt" 2>/dev/null || true
        cp -f "$OUT" "$MNT/tmp/hardware_report.txt" 2>/dev/null || true
    fi
    echo "relatorio ja existe para este dispositivo ($KEY); renderer=$_rec"
    exit 0
fi

echo "coletando informacoes de hardware/drivers/GPU (primeiro boot neste dispositivo)..."

TMP="$OUT.tmp"
mkdir -p "$BASE" 2>/dev/null || true
: > "$TMP" 2>/dev/null || { echo "ERRO: nao foi possivel escrever $TMP"; exit 1; }

_w() { printf '%s\n' "$*" >> "$TMP"; }

_w "==================== PhantomBOOT hardware report ===================="
_w "device_key=$KEY"
_w "date=$(date 2>/dev/null)"
_w "model=$(_prop ro.product.model)"
_w "device=$(_prop ro.product.device)"
_w "manufacturer=$(_prop ro.product.manufacturer)"
_w "brand=$(_prop ro.product.brand)"
_w "android=$(_prop ro.build.version.release) sdk=$(_prop ro.build.version.sdk)"
_w "hardware=$(_prop ro.hardware)"
_w "board=$(_prop ro.product.board)"
_w "platform=$(_prop ro.board.platform) soc_manufacturer=$(_prop ro.soc.manufacturer) soc_model=$(_prop ro.soc.model)"
_w "security_patch=$(_prop ro.build.version.security_patch)"
_w "fingerprint=$(_prop ro.build.fingerprint)"
_w "abi=$(_prop ro.product.cpu.abi) abi2=$(_prop ro.product.cpu.abi2) abilist=$(_prop ro.product.cpu.abilist)"
_w "selinux=$(getenforce 2>/dev/null || echo '?')"

_w ""
_w "---- CPU ----"
_w "cpu_hardware=$(grep -m1 -i '^Hardware' /proc/cpuinfo 2>/dev/null | cut -d: -f2- | sed 's/^ *//')"
_w "cpu_model=$(grep -m1 -i '^model name' /proc/cpuinfo 2>/dev/null | cut -d: -f2- | sed 's/^ *//')"
_w "cpu_cores=$(ls -d /sys/devices/system/cpu/cpu[0-9]* 2>/dev/null | wc -l)"
_w "cpu_online=$(cat /sys/devices/system/cpu/online 2>/dev/null)"
_w "cpu_possible=$(cat /sys/devices/system/cpu/possible 2>/dev/null)"
for _c in /sys/devices/system/cpu/cpu[0-9]*; do
    [ -d "$_c" ] || continue
    _n="${_c##*/}"
    _w "cpu_$_n: max=$(cat "$_c/cpufreq/cpuinfo_max_freq" 2>/dev/null || echo '?') cur=$(cat "$_c/cpufreq/scaling_cur_freq" 2>/dev/null || echo '?') gov=$(cat "$_c/cpufreq/scaling_governor" 2>/dev/null || echo '?') part=$(cat "$_c/topology/physical_package_id" 2>/dev/null || echo '?') cap=$(cat "$_c/cpu_capacity" 2>/dev/null || echo '?')"
done
_w "cpu_freqs_cpu0=$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_available_frequencies 2>/dev/null | tr '\n' ' ')"
_w "cpu_freqs_last=$(cat /sys/devices/system/cpu/cpu7/cpufreq/scaling_available_frequencies 2>/dev/null | tr '\n' ' ')"
_w "---- /proc/cpuinfo ----"
grep -E '^(processor|BogoMIPS|Features|CPU implementer|CPU architecture|CPU variant|CPU part|CPU revision|Hardware)' /proc/cpuinfo 2>/dev/null | head -60 >> "$TMP"

_w ""
_w "---- MEMORIA ----"
grep -E '^(MemTotal|MemAvailable|MemFree|SwapTotal|SwapFree|Buffers|Cached):' /proc/meminfo 2>/dev/null >> "$TMP"
_w "zram: $(cat /sys/block/zram0/disksize 2>/dev/null || echo 'nao')"
_w "---- armazenamento ----"
df -h /data / 2>/dev/null >> "$TMP"

_w ""
_w "---- KERNEL ----"
_w "uname=$(uname -a 2>/dev/null)"
_w "kernel_cmdline=$(cat /proc/cmdline 2>/dev/null)"

_w ""
_w "---- GPU / DRM (Android) ----"
_w "dri_nodes=$(ls /dev/dri 2>/dev/null | tr '\n' ' ')"
_RN="no"
for _r in /dev/dri/renderD*; do
    [ -e "$_r" ] || continue
    _RN="yes"
    _w "render_node=$_r"
done
_w "render_nodes_present=$_RN"
for _card in /sys/class/drm/card[0-9]*; do
    [ -e "$_card" ] || continue
    _cn="${_card##*/}"
    _w "drm_${_cn}_driver=$(readlink "$_card/device/driver" 2>/dev/null | sed 's#.*/##')"
    _w "drm_${_cn}_uevent=$(tr '\n' ' ' < "$_card/device/uevent" 2>/dev/null)"
done
for _st in /sys/class/drm/card0-*/status; do
    [ -r "$_st" ] || continue
    _w "drm_${_st##*/card0-}: $(cat "$_st" 2>/dev/null)"
done
for _md in /sys/class/drm/card0-*/modes; do
    [ -r "$_md" ] || continue
    _w "modes_${_md##*/}: $(tr '\n' ' ' < "$_md" 2>/dev/null)"
done
_w "gpu_android_egl=$(_prop ro.hardware.egl)"
_w "gpu_android_gles=$(_prop ro.opengles.version)"
_w "gpu_android_vulkan=$(_prop ro.hardware.vulkan)"
_w "---- bibliotecas graficas do Android ----"
for _d in /vendor/lib64/egl /vendor/lib/egl /system/lib64/egl /system/lib/egl; do
    [ -d "$_d" ] && _w "$_d: $(ls "$_d" 2>/dev/null | tr '\n' ' ')"
done
for _f in /vendor/lib64/libGLESv2.so /vendor/lib64/libEGL.so /vendor/lib64/libvulkan.so*; do
    [ -e "$_f" ] && _w "lib=$_f"
done
_w "---- dmesg GPU/DRM ----"
dmesg 2>/dev/null | grep -iE 'drm|gpu|mali|kgsl|panfrost|lima|adreno|v3d|etnaviv|mediatek.*gpu|mtk.*gpu' | tail -40 >> "$TMP"

_w ""
_w "---- INPUT ----"
for _e in /dev/input/event*; do
    [ -e "$_e" ] || continue
    _en="${_e##*/}"
    _w "$_e: name=$(cat /sys/class/input/$_en/device/name 2>/dev/null) dev=$(cat /sys/class/input/$_en/dev 2>/dev/null)"
done

_w ""
_w "---- AUDIO ----"
cat /proc/asound/cards 2>/dev/null >> "$TMP" || _w "(sem /proc/asound)"
_w "sound_cards=$(ls /sys/class/sound 2>/dev/null | tr '\n' ' ')"
_w "audio_hal=$(_prop ro.hardware.audio.primary)"

_w ""
_w "---- WI-FI / REDE ----"
_w "net_devices=$(ls /sys/class/net 2>/dev/null | tr '\n' ' ')"
for _nw in /sys/class/net/wlan*; do
    [ -e "$_nw" ] || continue
    _wn="${_nw##*/}"
    _w "${_wn}_driver=$(readlink "$_nw/device/driver" 2>/dev/null | sed 's#.*/##')"
done
_w "wifi_vendor=$(_prop ro.hardware.wifi) wifi_chip=$(_prop persist.vendor.wifi.hw)"
_w "wifi_service=$(getprop 2>/dev/null | grep -iE 'init\.svc\..*(wifi|wmt|conninfra)' | head -10 | tr '\n' ' ')"
getprop 2>/dev/null | grep -iE '^\[?(vendor\.)?(wifi|wlan|wmt|conninfra|mediatek\.wlan)' | head -30 >> "$TMP"

_w ""
_w "---- SERVICOS GRAFICOS ----"
_w "svc_graphics=$(getprop 2>/dev/null | grep -oE 'init\.svc\.(vendor\.)?(hwcomposer|surfaceflinger|graphics|allocator|memtrack)[a-z0-9._-]*' | tr '\n' ' ')"

_w ""
_w "---- CHROOT: EGL/GLES2/Mesa ----"
_GL="no"
_WHY="coletor nao conseguiu verificar o chroot"
_MESA=""
_DRI_LIST=""
if [ -d "$MNT" ] && [ -x "$MNT/bin/sh" ]; then
    _CHK="$(chroot "$MNT" /usr/bin/env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin /bin/sh -c '
        echo "dri=$(ls /dev/dri 2>/dev/null | tr "\n" ",")"
        for d in /usr/lib/aarch64-linux-gnu /usr/lib/arm-linux-gnueabihf /usr/lib /usr/lib64; do
            [ -d "$d/dri" ] && echo "dri_drivers=$d/dri: $(ls "$d/dri" 2>/dev/null | grep "_dri.so" | tr "\n" ",")"
        done
        for d in /usr/lib/aarch64-linux-gnu /usr/lib/arm-linux-gnueabihf /usr/lib /usr/lib64; do
            for l in libEGL.so.1 libGLESv2.so.2 libgbm.so.1 libdrm.so.2; do
                [ -e "$d/$l" ] && echo "lib=$d/$l"
            done
        done
        command -v ldconfig >/dev/null 2>&1 && ldconfig -p 2>/dev/null | grep -E "libEGL|libGLESv2|libgbm" | head -10
        command -v eglinfo >/dev/null 2>&1 && echo "eglinfo=presente"
        true
    ' 2>/dev/null)"
    _CH_DRI="$(printf '%s\n' "$_CHK" | grep -m1 '^dri=' | cut -d= -f2-)"
    _DRI_LIST="$(printf '%s\n' "$_CHK" | grep '^dri_drivers=' | sed 's/^dri_drivers=//' | tr '\n' ' ')"
    _HAS_EGL=0; _HAS_GLES=0; _HAS_GBM=0
    printf '%s\n' "$_CHK" | grep -q '/libEGL\.so' && _HAS_EGL=1
    printf '%s\n' "$_CHK" | grep -q '/libGLESv2\.so' && _HAS_GLES=1
    printf '%s\n' "$_CHK" | grep -q '/libgbm\.so' && _HAS_GBM=1
    _CH_RN=0
    printf '%s\n' "$_CH_DRI" | grep -q 'renderD' && _CH_RN=1
    _HAS_DRI=0
    printf '%s\n' "$_DRI_LIST" | grep -q '_dri\.so' && _HAS_DRI=1
    _w "chroot_dri_nodes=$_CH_DRI"
    _w "chroot_mesa_dri=$_DRI_LIST"
    _w "chroot_has_libegl=$_HAS_EGL chroot_has_libglesv2=$_HAS_GLES chroot_has_libgbm=$_HAS_GBM"
    _w "chroot_has_render_node=$_CH_RN"
    if [ "$_CH_RN" = "1" ] && [ "$_HAS_EGL" = "1" ] && [ "$_HAS_GLES" = "1" ] && [ "$_HAS_DRI" = "1" ]; then
        _GL="yes"
        _WHY="render node + libEGL/libGLESv2 + driver Mesa DRI presentes"
    else
        _GL="no"
        _MESA="sem_render_node=${_CH_RN} sem_libegl=$((1 - _HAS_EGL)) sem_libglesv2=$((1 - _HAS_GLES)) sem_mesa_dri=$((1 - _HAS_DRI))"
        _WHY="sem render node ou sem bibliotecas GLES2/Mesa: $_MESA"
    fi
else
    _WHY="chroot nao montado"
fi

_ENV_RENDER="${PHOSH_RENDERER:-}"
_REC="pixman"
if [ "$_GL" = "yes" ]; then
    _REC="gles2"
fi
case "$_ENV_RENDER" in
    gles2|pixman) _REC="$_ENV_RENDER"; _WHY="override por PHOSH_RENDERER=$_ENV_RENDER ($_WHY)" ;;
esac

_w "gpu_render_node_android=$_RN"
_w "gles2_supported=$_GL"
_w "gles2_reason=$_WHY"
_w "recommended_renderer=$_REC"
_w "==================== fim do relatorio ===================="

mv -f "$TMP" "$OUT" 2>/dev/null || { echo "ERRO: falha ao salvar $OUT"; exit 1; }
chmod 0644 "$OUT" 2>/dev/null || true

if [ -d "$MNT/tmp" ]; then
    printf '%s\n' "$_REC" > "$MNT/tmp/render_mode.txt" 2>/dev/null || true
    cp -f "$OUT" "$MNT/tmp/hardware_report.txt" 2>/dev/null || true
fi

echo "relatorio salvo: $OUT"
echo "gpu_render_node_android=$_RN gles2_supported=$_GL recommended_renderer=$_REC"
echo "motivo=$_WHY"
exit 0
