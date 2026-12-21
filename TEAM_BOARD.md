# TEAM_BOARD

## Diagnóstico Atual

- wlan0 state DOWN, NM "unavailable"; rfkill desbloqueado; /dev/wmtWifi existe (0660 wifi wifi). Firmware presente em /vendor/firmware.
- /dev/snd/* 0660 system audio; audio sink configurado via PipeWire.
- Root cause: chip MediaTek Connsys nao inicializado (wmtWifi nao acionado com echo 1 antes do NM); interface nao gerenciada.

## Alterações de Sistema

- enter_phosh.sh: adicionado patch ksud sepolicy para sockets netlink/wpa; mantido wmt_launcher/conninfra_loader ativos.
- exit_phosh.sh: restaura affinity e Wi-Fi (ja implementado).

## Alterações de UI

- Removida secao "Retorno de emergencia".
- Dark OLED HyperOS (ja aplicado).
