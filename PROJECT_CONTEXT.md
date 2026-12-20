# PhoshDualBoot (PhantomBOOT) — Contexto completo para diagnóstico e melhorias

Documento único com tudo sobre o projeto, para que outra IA possa buscar alternativas
ao pixman/gles2, corrigir o botão power (desliga a tela mas não liga de volta),
melhorar o atraso de ~0,5 s na UI, e consertar Wi-Fi e áudio.

## 1. Visão geral

- Projeto: dual-boot real de usuário (soft-reboot) entre Android (One UI) e Debian 13 (Trixie) ARM64 com Phosh.
- Aparelho alvo: Samsung Galaxy A17, Android 16, root via KernelSU, bootloader trancado.
- O Phosh assume diretamente /dev/dri/card0 via WLR_BACKENDS=drm,libinput.
- A One UI é parada (zygote opcional, surfaceflinger, hwcomposer) para liberar o DRM Master.
- Retorno ao Android: segurar Volume + e Volume − por 5 s, ou sair da sessão Phosh.
- Versão atual: 1.1.29 (versionCode 41). APK: PhantomBOOT-1.1.29.apk.
- Repositório: https://github.com/SysArchX/PhantomBOOT (release v1.1.29 publicada, Latest).

## 2. Hardware / software relevante

- SoC: MediaTek (MT6789) com GPU Mali (Panfrost/PanVK candidato?).
- Display: painel DSI-1, 1080x2340, nativo ~90 Hz (log da v1.1.4: "DSI-1, 1080x2340@90Hz").
- Áudio: codec MT6366 (UCM existe em /usr/share/alsa/ucm2/MediaTek/mt6789-mt6366).
- Wi-Fi: interface wlan0 (MediaTek), firmware MediaTek.
- Kernel: Android 16 (sdk 35/36), SELinux Enforcing.
- Root: KernelSU (ksud). Comandos rodam como root.

## 3. Arquitetura da troca de tela

1. App Android chama enter_phosh.sh (nohup, saída em boot.log).
2. enter_phosh.sh valida pré-requisitos, monta imagem ext4 em loop, bind-mounts /dev, /dev/pts, /proc, /sys, /sdcard/Download.
3. Para surfaceflinger e hwcomposer (zygote mantido por padrão; parar framework pode reiniciar Samsung).
4. Inicia panic_button.sh (watchdog de Volume+ + Volume− por 5 s).
5. Entra no chroot (unshare PID quando possível), inicia udevd, seatd, dbus-daemon --system, phosh-session como user (UID 1000).
6. phosh-session tenta gles2; se falhar rápido, tenta pixman.
7. Watchdog de início: se o socket Wayland não aparecer em 45 s, aborta e restaura Android.
8. Ao sair, exit_phosh.sh mata processos, desmonta, religa HWC → SurfaceFlinger → zygote, reboot de emergência se necessário.

## 4. Renderização (PROBLEMA PRINCIPAL: atraso ~0,5 s)

Configuração atual (enter_phosh.sh):

- phoc.ini força 60 Hz:
```
[output:DSI-1]
mode=1080x2340@60Hz
```
Comentário no código: "phoc.ini: força 60 Hz no painel DSI-1 (reduz carga do renderer por software)."

- Variáveis de ambiente do phosh-session:
  - WLR_BACKENDS=drm,libinput
  - WLR_DRM_DEVICES=/dev/dri/card0
  - WLR_RENDERER=pixman (ou gles2)
  - WLR_RENDERER_ALLOW_SOFTWARE=1
  - WLR_DRM_NO_MODIFIERS=1
  - WLR_SCENE_DISABLE_DIRECT_SCANOUT=1
  - WLR_LIBINPUT_NO_DEVICES=1

- Ordem de tentativa: run_session pixman primeiro (comentário: "Tenta pixman primeiro (software, mais estável; evita chuviscos do gles2 neste hardware)."), depois gles2 se pixman falhar.

- Uso de software rendering (pixman) em CPU a 1080x2340 causa ~0,5 s de delay na UI. O usuário relata que pixman funciona "relativamente bem" mas com delay de quase meio segundo.

- Direct scanout está desligado (WLR_SCENE_DISABLE_DIRECT_SCANOUT=1), o que pode reduzir performance.

- gles2 foi desativado como padrão porque causava "chuviscos" (artefatos de renderização) neste hardware, mas é mais rápido (GPU).

Objetivo: encontrar alternativa que seja estável E rápida (sem delay), possivelmente:
- Ajustar gles2 para não ter chuviscos (talvez WLR_DRM_NO_MODIFIERS, formatos de buffer, EGL).
- Usar Vulkan (PanVK) se disponível.
- Tentar direct scanout habilitado com pixman/gles2.
- Ajustar a taxa de atualização (60 Hz fixo pode não ser ideal; talvez 90 Hz nativo com renderer otimizado).
- Usar compositor diferente ou flags do phoc.

## 5. Botão power (PROBLEMA: desliga a tela mas não liga de volta)

Implementação atual (enter_phosh.sh, watcher em background):

- Monitora apenas dispositivos /dev/input/event* que tenham KEY_POWER (bit 116) nas capabilities (palavras de 64 bits).
- Ao detectar pressão (type=1, code=116, value=1), chama _toggle_output().
- _toggle_output() usa arquivo de estado /tmp/phosh-output.state (on/off) e wlr-randr:
  - on → off: `wlr-randr --output DSI-1 --off`
  - off → on: `wlr-randr --output DSI-1 --on --mode 1080x2340@60Hz`
- Executa como user via su, com XDG_RUNTIME_DIR=/run/user/1000 e WAYLAND_DISPLAY detectado de /run/user/1000/wayland-*.
- Lock em /tmp/phosh-power.lock (mkdir) para serializar.
- Retry: se o comando falhar, sleep 0.5 e tenta de novo.
- gsettings: power-button-action = nothing (para o evento ir ao watcher e não suspender).

Problema relatado: ao clicar, a tela desliga, mas não liga de volta.

Possíveis causas:
- wlr-randr --on --mode 1080x2340@60Hz pode falhar (modo não suportado ou phoc não aceita reativar).
- WAYLAND_DISPLAY pode não ser detectado (glob /run/user/1000/wayland-* pode não casar).
- O estado /tmp/phosh-output.state pode ficar inconsistente (ex.: tela desligada mas state="on" se o comando --off falhou silenciosamente).
- phoc pode ter desabilitado a saída e wlr-randr não consegue reativar sem reiniciar o compositor.
- O botão power do Android/kernel pode suspender o sistema (deep sleep) independente do watcher, apesar do wakelock. O wakelock "phosh_dualboot" pode não impedir suspensão por botão power.
- Conflito: gsettings power-button-action=nothing pode não bastar; o GNOME settings daemon pode interceptar o power button e suspender.
- O watcher só reage a value=1 (press). Se o kernel enviar repeat ou o evento for consumido, o toggle pode não disparar.

Logs a checar: /tmp/wlr-power.log, /tmp/phosh-output.state, boot.log.

## 6. Wi-Fi (PROBLEMA: não funciona)

Implementação (enter_phosh.sh):

- Android: stop wificond, stop wifi, stop audioserver, stop media; ip link set wlan0 down.
- stop wpa_supplicant / vendor.wpa_supplicant; pkill.
- Dentro do chroot:
  - Detecta interface: `ls /sys/class/net | grep -E '^(wlan|wl)' | head -1`, fallback wlan0.
  - rfkill unblock wifi/all.
  - ip link set $WLAN_IF down; sleep 0.2; ip link set $WLAN_IF up.
  - NetworkManager config em /etc/NetworkManager/conf.d/99-phoshdualboot.conf (managed=1, match-device).
  - Inicia /usr/sbin/wpa_supplicant -u -s -Dnl80211 -O /run/wpa_supplicant (se existir).
  - Inicia NetworkManager --no-daemon.
  - Força managed=yes via nmcli após 2 s.

Possíveis causas de falha:
- A interface wlan0 pode não estar visível no chroot (bind de /sys feito, mas firmware?).
- Firmware MediaTek pode não estar disponível no chroot (precisa bind de /lib/firmware ou /vendor/firmware).
- v1.1.28 menciona "firmware/vendor bind-mounted", mas verificar se está ativo.
- NetworkManager pode falhar por falta de D-Bus (dbus-daemon --system iniciado; verificar se responde).
- wpa_supplicant com -Dnl80211 pode falhar se o driver não suportar nl80211 (alguns MediaTek usam wext).
- Conflito: Android pode ter deixado a interface em estado inconsistente; ip link down/up pode não bastar.
- SELinux pode bloquear acesso ao firmware ou ao socket do wpa_supplicant.

Logs a checar: /var/log/wpa.log, /var/log/nm.log, boot.log, dmesg.

## 7. Áudio (PROBLEMA: não funciona)

Implementação (enter_phosh.sh):

- Android: stop audioserver, stop media.
- Dentro do chroot:
  - chown root:audio /dev/snd, chmod 660.
  - Garante grupo audio e user no grupo audio.
  - pulseaudio --start --exit-idle-time=-1 --daemonize=yes como user.
  - Tenta expor alto-falante ALSA real:
    - _c = primeira placa de aplay -l
    - pactl load-module module-alsa-sink device=hw:$_c,0
    - set-default-sink para o último sink.
  - UCM instalado em /usr/share/alsa/ucm2/MediaTek/mt6789-mt6366 (prepare_rootfs.sh).

Possíveis causas:
- /dev/snd pode não estar disponível no chroot (bind de /dev feito, mas a classe de som?).
- pulseaudio pode falhar por falta de /run/user/1000 ou permissões.
- A placa ALSA pode não ser detectada (aplay -l vazio) por falta de firmware ou device nodes.
- module-alsa-sink device=hw:0,0 pode não ser o sink correto ou pode falhar (busy).
- UCM pode não estar sendo usado (pulseaudio usa ALSA diretamente via hw:).
- v1.1.28 menciona "UCM MT6789/MT6366 para alto-falante; firmware Android bind-mounted".

Logs a checar: /var/log/pulse.log, aplay -l, pactl list sinks, dmesg.

## 8. Outros pontos relevantes

- Taxa de atualização: forçada a 60 Hz (phoc.ini e wlr-randr --on --mode 1080x2340@60Hz). Painel nativo é 90 Hz.
- Direct scanout desligado (WLR_SCENE_DISABLE_DIRECT_SCANOUT=1) e WLR_DRM_NO_MODIFIERS=1.
- gsettings: power-button-action=nothing, idle-delay=0, lock desligado, animações habilitadas.
- Wakelock: /sys/power/wake_lock "phosh_dualboot", autosleep off.
- Phantom process killer desativado (settings put global).
- CPU governor: performance.
- Console blanking: setterm -blank 0 -powersave off.

## 9. Arquivos-chave para analisar/modificar

- scripts/enter_phosh.sh (fluxo principal, render, wifi, audio, power watcher)
- scripts/exit_phosh.sh (restauração)
- scripts/panic_button.sh (watchdog de volume)
- scripts/prepare_rootfs.sh (imagem Debian, pacotes, UCM)
- android-app/app/src/main/java/.../Updater.kt (atualização in-app)
- android-app/app/build.gradle.kts (versão)

## 10. Objetivos para a próxima IA

1. Tornar a UI fluida (eliminar ~0,5 s de delay) sem reintroduzir artefatos (chuviscos). Avaliar gles2 com flags corretas, Vulkan, direct scanout, taxa de atualização.
2. Corrigir botão power: desligar E ligar a tela de forma confiável (wlr-randr ou alternativa: DPMS, compositor restart, ou controle de backlight).
3. Corrigir Wi-Fi: interface visível, firmware, wpa_supplicant/nm funcionando no chroot.
4. Corrigir áudio: /dev/snd, pulseaudio, sink correto, UCM.
5. Manter estabilidade (sem crash do phoc, sem travamento de toque).

## 11. Observações

- Não há aparelho conectado neste host; testes reais de tela/DRM/Wi-Fi/áudio só no Galaxy A17.
- Logs ficam em /data/local/linux/boot.log e /data/local/linux/run/ (seatd.log, phosh-session*.log, wpa.log, nm.log, pulse.log, wlr-power.log).
- Relatório remoto para VPS: http://163.176.170.31:8080/ com X-Upload-Token.
