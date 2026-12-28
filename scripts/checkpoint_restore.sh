#!/system/bin/sh
# checkpoint_restore.sh — restaura os scripts a partir de
# /data/local/linux/checkpoint_backup/. Nao mexe na imagem.
set -u
BASE="${PHOSH_BASE:-/data/local/linux}"
CHK="$BASE/checkpoint_backup"
[ -d "$CHK" ] || { echo "checkpoint ausente"; exit 1; }
for f in enter_phosh.sh exit_phosh.sh phosh_diag.sh; do
    [ -f "$CHK/$f" ] && cp -f "$CHK/$f" "$BASE/scripts/$f" && echo "restaurado $f"
done
rm -f "$CHK/debian-phosh.img.bak" 2>/dev/null || true
echo "checkpoint restaurado"
