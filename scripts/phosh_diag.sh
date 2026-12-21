#!/bin/sh
# phosh_diag.sh
# Coleta os logs principais de boot, sessao, Wi-Fi e audio em um unico
# arquivo dentro de RUN_DIR. Assim, quando o Android volta a controlar
# (apos o encerramento do Phosh), o diagnostico continua disponivel.
set -u

BASE="${PHOSH_BASE:-/data/local/linux}"
RUN_DIR="$BASE/run"
OUT="$RUN_DIR/phosh-diag.txt"

log() { printf '[%s] [phosh-diag] %s\n' "$(date '+%H:%M:%S' 2>/dev/null || echo --:--:--)" "$*"; }

mkdir -p "$RUN_DIR" 2>/dev/null || { log "ERRO: nao foi possivel criar $RUN_DIR"; exit 1; }

{
    printf '==== collect_phosh_diag %s ====\n' "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null || echo --:--:--)"
    for _f in boot.log phosh-session.live.log nm.log wpa.log ucm.log pipewire.log wireplumber.log wifi-diag.txt; do
        for _d in "$RUN_DIR" "$BASE"; do
            if [ -s "$_d/$_f" ]; then
                printf '\n---- %s ----\n' "$_f"
                cat "$_d/$_f" 2>/dev/null
            fi
        done
    done
} >> "$OUT" 2>/dev/null || true

log "arquivo de diagnostico atualizado: $OUT"
