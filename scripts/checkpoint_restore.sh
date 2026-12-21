#!/system/bin/sh
# checkpoint_restore.sh — restaura estado bom conhecido a partir de
# /data/local/linux/checkpoint_backup/.
set -u
BASE="${PHOSH_BASE:-/data/local/linux}"
CHK="$BASE/checkpoint_backup"
[ -d "$CHK" ] || { echo "checkpoint ausente"; exit 1; }
for f in enter_phosh.sh exit_phosh.sh phosh_diag.sh; do
    [ -f "$CHK/$f" ] && cp -f "$CHK/$f" "$BASE/scripts/$f" && echo "restaurado $f"
done
if [ -f "$CHK/debian-phosh.img.bak" ]; then
    cp -f "$CHK/debian-phosh.img.bak" "$BASE/debian-phosh.img" && echo "imagem restaurada"
fi
echo "checkpoint restaurado"
