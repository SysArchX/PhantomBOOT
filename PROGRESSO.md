# PhantomBOOT — Progresso (v2.0.27)

## Estado encontrado
- Repositório local e última release no GitHub: v2.0.25 (commit 316aaa0).
- Logs remotos (VPS/dispositivo) confirmam: Wi-Fi conecta e cai após ~1 min.
- O `iw` presente no chroot era o wrapper de fallback em `/usr/local/bin/iw`, que não desativa de verdade o power save 802.11 do MediaTek.
- Havia loops de fundo: keeper a cada 10s e watchdog a cada 30s tentando manter/reconectar o Wi-Fi.
- Áudio: script já configura `/dev/snd`, UCM MT6366 e PipeWire; a imagem preparada instalava PulseAudio, mas não PipeWire/WirePlumber explicitamente.
- Resolução/escala/notch/afinidade: `phoc.ini` em 1080x2340@60 Hz com scale 3.0; CSS do painel com `padding-top: 46px`, `padding-left/right: 20px`, `min-height: 74px`; phoc com afinidade nos Cortex-A76 (cpu6,7, mask `c0`) e nice -15. Mantidos.

## Correções aplicadas
- `scripts/enter_phosh.sh`:
  - detecção real do `iw` via `iw --version` (evita o wrapper mascarar a ausência);
  - `_power_save_off` só chama `iw` real;
  - perfil NM agora desativa PMF (`pmf=disable`);
  - loops de Wi-Fi substituídos por dispatcher do NetworkManager (`99-mediatek-power-save`) event-driven;
  - removidos o keeper de 10s e o watchdog/reconexão periódica.
- `scripts/prepare_rootfs.sh`: instalação explícita de `pipewire`, `wireplumber`, `pipewire-pulse`, `pipewire-alsa`, `libspa-0.2-modules` e `alsa-ucm-conf`.
- `android-app/app/build.gradle.kts`: versão 2.0.26 (versionCode 126).
- `build_apk.sh`: nome de saída atualizado para `PhantomBOOT-2.0.26.apk`.
- Publicada release v2.0.26 no GitHub com o APK anexado, para o updater interno detectar atualização.

## Validação
- Todos os `.sh` passaram em `bash -n`.
- `./build_apk.sh` concluiu com sucesso e gerou `PhantomBOOT-2.0.26.apk`.

## Pendente / verificar no aparelho
- Conexão Wi-Fi sustentada por vários minutos sem queda.
- Áudio pelo speaker.
- UI em 60 Hz / scale 3.0.
- Botão "Atualizar" do app deve agora detectar v2.0.26 (antes reportava "última versão" por falta de release mais nova no GitHub).
## v2.0.27
- Interface remodelada: grade de cards (2 colunas), status compacto em uma linha, botão principal destacado.
- Correção na atualização de scripts: agora copia cada script do cache do app para o dispositivo via root (evita falha por comando único muito grande).
- Publicada release v2.0.27 no GitHub com o APK anexado.
