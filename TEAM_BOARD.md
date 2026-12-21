# TEAM_BOARD

## Diagnóstico Atual

- wlan0 state DOWN, NM "unavailable"; rfkill desbloqueado; /dev/wmtWifi existe (0660 wifi wifi). Firmware presente em /vendor/firmware.
- /dev/snd/* 0660 system audio; audio sink configurado via PipeWire.
- Root cause: chip MediaTek Connsys nao inicializado (wmtWifi nao acionado com echo 1 antes do NM); interface nao gerenciada.
- v1.1.70: Wi-Fi listou redes mas desconectou ao autenticar; áudio MT6366 mudo. Causa provável: scan-rand-mac-address derrubando interface MediaTek; mixer ALSA não aplicado antes do PipeWire.

## Alterações de Sistema (v1.1.71)

- enter_phosh.sh: checkpoint de segurança em /data/local/linux/checkpoint_backup/.
- Remoção automática de pacotes residuais (foot, konsole, sxmo-utils, sway, waybar, wofi, lisgd, wvkbd, plasma-mobile, kwin-wayland).
- Wi-Fi: /etc/NetworkManager/conf.d/99-mediatek-fix.conf (scan-rand-mac-address=no, cloned-mac-address=preserve).
- Watchdog leve em background monitora wpa_supplicant e NetworkManager.
- Áudio: alsaucm HiFi/Speaker + alsactl restore + amixer unmute antes do PipeWire.
- phoc.ini: mode=1080x2340@90Hz, scale=3.0.
- CSS notch: padding-top 46px, padding-left/right 20px, min-height 74px em /etc/gtk-3.0 e ~/.config.
- exit_phosh.sh: ip link up wlan0, rfkill unblock ao retornar.
- checkpoint_restore.sh adicionado.
- prepare_rootfs.sh: purge de pacotes residuais.

## Alterações de UI

- Removida seção "Retorno de emergência".
- Dark OLED HyperOS (#090B0E / #13171F).
- Layout único sem scroll: topo compacto, StatusCard, indicador de checkpoint, botão "Iniciar Debian Phosh", barra inferior com Importar/Checkpoint/Logs.
