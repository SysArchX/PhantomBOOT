# PhantomBOOT (codinome Phantom)

Dual-boot real de usuário (soft-reboot) entre Android (One UI) e Debian 13 (Trixie) ARM64 com Phosh em um Samsung Galaxy A17 com root via KernelSU e bootloader trancado.

O Phosh assume diretamente `/dev/dri/card0` via `WLR_BACKENDS=drm`, enquanto a One UI é parada (`zygote`, `surfaceflinger` e `hwcomposer`) para liberar o DRM Master. O retorno ao Android é feito pelo `exit_phosh.sh` ou segurando Volume + e Volume − por 5 segundos.

## Estrutura

- `scripts/prepare_rootfs.sh`: prepara a imagem Debian em uma máquina Linux ARM64 (seatd, Mesa, evtest, grupos).
- `scripts/enter_phosh.sh`: para o Android gráfico, monta a imagem, inicia `seatd` e lança `phosh-session`.
- `scripts/exit_phosh.sh`: encerra o Phosh, desmonta tudo e devolve o controle à One UI.
- `scripts/panic_button.sh`: watchdog de retorno por botões físicos e pelo botão "Voltar ao Android".
- `scripts/hardware_diag.sh`: coletor de hardware/drivers/GPU e escolha GLES2/Pixman no primeiro boot.
- `android-app/`: aplicativo Kotlin + Jetpack Compose + Material 3 (Dynamic Color) + libsu.
- `build_apk.sh`: compila o APK debug.
- `scripts/README.md`: documentação técnica completa dos scripts (fluxo, arquivos de estado, armadilhas).
- `android-app/README.md`: documentação técnica completa do app (arquivos, UI, build, release).

## Requisitos

- Galaxy A17 (Android 16) com KernelSU ativo.
- Imagem Debian ARM64 em `/data/local/linux/debian-phosh.img` (ou importada pelo app).
- Acesso root no app (KernelSU).
- Máquina Linux ARM64 para preparar a imagem, se necessário.

## 1. Preparar a imagem (Linux ARM64)

```bash
sudo ./scripts/prepare_rootfs.sh
```

Variáveis opcionais:

```bash
sudo PHOSH_IMG=/caminho/debian-phosh.img PHOSH_MNT=/caminho/mnt ./scripts/prepare_rootfs.sh
```

O script instala `seatd`, `libseat1`, `libgl1-mesa-dri`, `mesa-vulkan-drivers`, `evtest`, `mesa-utils` e `xwayland`, cria o usuário `user` (UID/GID 1000) se necessário e o adiciona aos grupos `video`, `input` e `render`.

## 2. Compilar o APK

No Ubuntu ARM64/x86_64 com Java 17 e Android SDK:

```bash
./build_apk.sh
```

O script verifica/instala o OpenJDK 17, baixa o Android SDK se necessário, instala `platforms;android-35` e `build-tools;35.0.0`, compila e gera `PhantomBOOT-1.1.40.apk`.

Em arquitetura ARM64, os binários do Android SDK são x86_64; é necessário ter o `box64` com `binfmt_misc` habilitado.

## 3. Instalar e usar o app

1. Instale `PhoshDualBoot-1.1.13.apk`.
2. Conceda root ao app no KernelSU.
3. Se a imagem não existir, toque em **Configurar / Importar**:
   - selecione `.img` ou `.img.zst`;
   - escolha o espaço a alocar (8 GB a 128 GB) com o slider ou os chips;
   - toque em **Instalar e Alocar Disco**.
4. O app copia/descompacta a imagem, redimensiona a partição ext4 com `truncate`, `e2fsck` e `resize2fs`, e move o resultado para `/data/local/linux/debian-phosh.img`.
5. Quando o status estiver pronto, toque em **Iniciar Dual-Boot (Debian Phosh)**.
6. Confirme o diálogo. A One UI será encerrada e o Phosh assumirá a tela.

## Retorno ao Android

- Segure Volume + e Volume − por 5 segundos.
- Ou encerre a sessão do Phosh; o `exit_phosh.sh` restaura `hwcomposer`, `surfaceflinger` e `zygote`.

## Segurança

- `/system` e `/vendor` não são modificados.
- As montagens são rastreadas e desmontadas em ordem reversa.
- SELinux permanece Enforcing; regras temporárias via `ksud sepolicy patch` são aplicadas apenas se necessário.
- O compartilhamento `/sdcard/Download` é feito por bind-mount em `/home/user/AndroidDownloads`.

## Log

O log do boot fica em `/data/local/linux/boot.log`. O app exibe as últimas linhas em **Ver log**.

Logs da sessão (seatd, phosh-session, tentativa gles2/pixman) ficam em `/data/local/linux/run/`.

## Logs e privacidade

O app não se conecta a nenhum servidor remoto. Não há envio de logs, agente remoto nem canal de comando. Todos os logs ficam no aparelho, em `/data/local/linux/`:

- `boot.log`: saída do boot;
- `last_wifi_session.log`: quedas e recuperação do Wi-Fi;
- `hardware_report.txt`: relatório de hardware, drivers, CPU e GPU (gravado no primeiro boot de cada dispositivo);
- `run/`: logs da sessão (seatd, phosh-session, gles2/pixman, Wi-Fi).

O cartão **Logs** do app copia todo esse relatório para a área de transferência. Nada sai do aparelho.

## Renderizador (GLES2 ou Pixman)

No primeiro boot em cada dispositivo, `hardware_diag.sh` coleta modelo, Android, CPU, memória, kernel, GPU/DRM, input, áudio, Wi-Fi e verifica se o chroot tem `/dev/dri/renderD*`, `libEGL`, `libGLESv2` e driver Mesa. Com isso escolhe:

- `gles2`: quando há render node e bibliotecas GLES2/Mesa;
- `pixman`: caso contrário.

A escolha fica em `hardware_report.txt` (`recommended_renderer=`). O script tenta o renderer escolhido e usa o outro como fallback se falhar. Para forçar: `PHOSH_RENDERER=gles2` ou `PHOSH_RENDERER=pixman` no ambiente do `enter_phosh.sh`.

## Novidades da v1.1.25

- Base de renderização voltou para pixman (mais estável, evita chuviscos) com direct scanout desligado; gles2 só como fallback.
- Wi-Fi: interface dinâmica, NM gerenciando, wpa_supplicant nl80211, rfkill.
- Áudio: permissões ALSA para grupo audio, PulseAudio com sink padrão.
- Desativa phantom process killer para evitar congelamento.

## Novidades da v1.1.40

- Corrige o relógio do painel que ficava sob o notch: `padding-top` 56px e `min-height` 32px no CSS do Phosh.

## Novidades da v1.1.39

- Renderização pixman com AFBC/direct-scanout desligados, GSK cairo e 720x1560@60 scale 1.5 (fallback 1080x2340@60 scale 1.75).
- phoc fixado em cpu6/7 com renice -15; CSS do painel 26px/52px.
- Wi-Fi: acorda wmtWifi no host, rfkill/ip up e log dmesg; chroot com wpa_supplicant nl80211 e NetworkManager.
- Áudio: backup/restore do mixer ALSA, UCM HiFi Speaker e logs do PipeWire.
- Saída limpa: mata sessão e fds de DRM/input; HWC -> 2s -> SurfaceFlinger -> 2s -> ctl.restart zygote.
- UI Dark OLED de alto contraste e telemetria em grid 2x2.

## Novidades da v1.1.38

- Áudio com PipeWire (imagem não tem PulseAudio).
- phoc.ini no caminho correto; logs de Wi-Fi/áudio em `/data/local/linux/run`.
- `remote_agent.sh` instalado junto com os scripts.

## Novidades da v1.1.37

- Execução automática em segundo plano após a primeira confirmação (funciona também no Phosh).

## Novidades da v1.1.36

- Confirmação remota única: após aceitar, os próximos comandos rodam automaticamente.

## Novidades da v1.1.35

- Renderização em 60 Hz e escala 2.0 para reduzir carga de software (pixman).
- NetworkManager configurado com backend wpa_supplicant para Wi-Fi.

## Novidades da v1.1.34

- Botão power controla a tela via watcher no lado Android (getevent disponível), porque dentro do chroot o getevent não existe.

## Novidades da v1.1.33

- Usa o renderizador pixman por padrão (mais estável neste hardware) em vez do gles2; gles2 vira fallback.
- Wi-Fi: NetworkManager gerencia a interface sozinho (sem wpa_supplicant duplicado).

## Novidades da v1.1.32

- Corrige erro ao abrir o app: adiciona a permissão `FOREGROUND_SERVICE_DATA_SYNC` exigida no Android 14+ para o serviço de diagnóstico remoto; inicialização do serviço protegida contra falha.

## Novidades da v1.1.31

- Renderização: pixman padrão, 720x1560@60 scale 1.5 (fallback 1080x2340@60 scale 1.75), AFBC/direct-scanout desligados, GSK cairo e phoc em cpu6/7.
- Notch: CSS com padding superior no phosh-top-panel para relógio/ícones abaixo da câmera.
- Botão power: controle via backlight sysfs (sem wlr-randr), bloqueio de touchscreen, wakelock e /dev/shm tmpfs 512M.
- Wi-Fi: não para Connsys/WMT, apenas wpa_supplicant; sockets limpos; bind de firmware; NM gerenciando wlan0.
- Áudio: UCM mt6789-mt6366 (HiFi/Speaker), /dev/snd 0666, sink ALSA real como padrão.
- Diagnóstico remoto: endpoints /remote/*, scripts/vps_remote_cli.sh, RemoteDiagService no app com notificação e confirmação.
- Versão 1.1.31 (versionCode 43).

## Novidades da v1.1.30

- Renderização: tenta gles2 (GPU) primeiro para reduzir o atraso da UI; cai para pixman se falhar.
- Botão power: reativação da saída DSI-1 com múltiplas tentativas (wlr-randr) + fallback de backlight e wakelock.
- Wi-Fi: retry de detecção de interface, driver nl80211,wext, bind de firmware adicional (/lib/firmware, /system/vendor/firmware).
- Áudio: log de cartões ALSA, tentativa de UCM mt6789-mt6366, bind de firmware adicional.
- Firmware Android bind-mounted também em /lib/firmware e /system/vendor/firmware.

## Novidades da v1.1.29

- Watchdog de panic button usa `getevent` em vez de loops `dd`/`od`, com estado global para Volume Up e Volume Down em dispositivos diferentes.
- Correção da leitura de capabilities de 64 bits para as teclas de volume e power.
- Watcher do botão power usa `getevent` e alterna a saída DSI-1 via `wlr-randr`, sem suspender a tela.
- Canal remoto VPS -> aparelho: a VPS enfileira comandos e o agente no aparelho executa e envia a saída.
- Wi-Fi, áudio e governor de performance mantidos na inicialização do Phosh.
- Versão atualizada para 1.1.29 (versionCode 41).

## Novidades da v1.1.28

- Power: toggle de tela mais robusto (retry, modo explicito), watcher não morre em leitura curta.
- Retorno ao Android: segurar Volume+ e Volume- por 3 segundos.
- Áudio: UCM MT6789/MT6366 para alto-falante; firmware Android bind-mounted.
- Wi-Fi: firmware/vendor bind-mounted no chroot.
- Artefatos: base pixman + GSK_RENDERER=cairo.

## Novidades da v1.1.17

- Wi-Fi: libera mais serviços Android (wificond/wifi), derruba wlan0 antes do chroot, NM gerencia wlan0, firmware MediaTek/non-free no prepare_rootfs.
- Áudio: libera audioserver/media, aplica backup do mixer ALSA, UCM HiFi Speaker e inicia PipeWire.
- Fluidez: renderer gles2 (GPU) primeiro, direct scanout habilitado.

## Novidades da v1.1.16

- Rebrand: app e repositório renomeados para PhantomBOOT; codinome Phantom.
- Novo ícone: metade robô Android, metade pinguim Linux.
- Animação de entrada (splash) e tema PhantomBOOT (ciano/âmbar).
- Atualização continua com progresso (%).

## Novidades da v1.1.15

- Atualização voltou a mostrar progresso (%) no app: download com barra e bytes; instalação desanexada ao final.
- Resultado da instalação anterior é exibido ao abrir o app (sucesso ou falha).
- Otimizações: CPU em modo performance no Phosh, `WLR_DEBUG=error`, `nice` no phosh-session, `noatime` no `/dev/shm`.
- Codinome do projeto: **Phantom**.

## Novidades da v1.1.14

- **Tela não trava ao desligar com o botão power**: o botão power não tenta mais suspender/blankar a tela (que ficava presa ao reacender). No Phosh a tela permanece acesa (consistente com o wakelock e o `idle-delay=0`). O console blanking do kernel também é desligado.

## Novidades da v1.1.13

- **Toque/artefatos**: o watchdog de botões (Volume Up/Down) agora só monitora dispositivos que tenham as teclas de volume. Antes ele lia todos os `/dev/input/event*` (inclusive o touchscreen) com `dd`/`od` para cada evento, gerando centenas de processos por segundo durante o toque e causando travamento/artefatos. Isso reduz a carga de CPU durante o uso do toque.
- **Renderizador**: a sessão tenta o `pixman` (software, mais estável para toque) antes do `gles2`, para evitar os artefatos de renderização deste hardware.
- **Wi-Fi**: a `wlan0` é desbloqueada (rfkill), reiniciada (down/up), o `wpa_supplicant` e o `NetworkManager` são iniciados com configuração que força o gerenciamento da interface, e os binários necessários são instalados pelo `prepare_rootfs.sh`.
- **Áudio**: o PipeWire (`pipewire`, `wireplumber`, `pipewire-pulse`) é iniciado dentro do chroot antes da sessão; o grupo `audio` e a membership do usuário são garantidos no `prepare_rootfs.sh`.

## Novidades da v1.1.10

- **Segundo boot travar**: o script só checava se o arquivo `/run/dbus/system_bus_socket` existia. Como `/run` fica na imagem (não é tmpfs), o socket sobrava da sessão anterior sem daemon vivo; o script pulava o `dbus-daemon`, o `gnome-session` abortava com `Failed to connect to system bus: Connection refused` e o Phosh morria em ~4 s (a tela ficava no spinner). Agora o script testa se o bus responde (`dbus-send ... GetId`); se não responder, remove socket/pid velhos, encerra um daemon antigo se houver e inicia um novo.

## Novidades da v1.1.9

- **Toque na tela**: corrigido o caso em que o Phosh abria sem entrada nenhuma (`tags_input=0` nos logs: o udevd do chroot não gerou `/run/udev/data/c13:*`). Agora, se o banco do udev continuar vazio, o script classifica cada `/dev/input/event*` com o próprio `udevadm test-builtin input_id` e grava o banco manualmente; também libera o acesso do usuário aos eventos (com restauração das permissões originais no `exit_phosh.sh`).
- **Tela não apaga mais por inatividade**: antes da sessão, o `gsettings` do usuário é ajustado com `idle-delay=0`, sem bloqueio de tela e sem suspensão por ociosidade.
- Diagnóstico de entrada no relatório: nome, `dev` e capacidades de cada `/dev/input/event*`, log do `udevd` e propriedades `ID_INPUT*`.

## Novidades da v1.1.8

- Tela cheia de log no boot: ao tocar em "Iniciar Dual-Boot", o app troca para uma tela preta estilo console Linux com o `boot.log` ao vivo (linhas em verde/amarelo/vermelho por tipo). Ela fica até o Phosh assumir o display; depois o carregamento é desenhado pelo próprio Phosh.
- Atualização mais confiável: o `pm install` roda em um script desanexado (`setsid`/`nohup`), fora do processo do app. O Android mata o processo do app durante a atualização; antes o shell morria no meio e a instalação falhava no final (inclusive com o app minimizado). O resultado do `pm install` é gravado em `/data/local/tmp/phoshdualboot-update-result.txt` e mostrado na próxima abertura.
- Download com progresso detalhado: percentual, MB baixados, MB totais e MB restantes.

## Novidades da v1.1.7

- O `enter_phosh.sh` inicia o D-Bus do sistema dentro do chroot (`dbus-daemon --system`) antes do `phosh-session`. Sem ele, o `gnome-session` abortava com `Failed to connect to system bus: No such file or directory` logo depois que o `phoc` ligava a tela.

## Novidades da v1.1.6

- Envio de log para a VPS protegido por token (`X-Upload-Token`): sem o token a VPS recusa (403). Os logs ficam fora da pasta pública do servidor, sem listagem e sem download público.
- Servidor de downloads somente leitura (GET/HEAD de arquivos permitidos); upload anônimo desativado.
- Releases antigas removidas do GitHub; somente a 1.1.6 é publicada.

## Novidades da v1.1.5

- Atualização pelo próprio app: **Verificar atualização** consulta a última release no GitHub (`SysArchX/PhoshDualBoot`), baixa o APK e instala com root (`pm install -r -d`).
- Envio automático do log ao ligar o aparelho: o `BootReceiver` espera a internet (até 15 min) e envia o relatório do último boot para a VPS, mesmo depois de um reboot forçado.
- A versão atual aparece na tela inicial, ao lado do crédito.

## Correções da v1.1.4

- `WLR_LIBINPUT_NO_DEVICES=1`: o `phoc` não morre mais quando o libinput não acha dispositivos de entrada. O log da v1.1.1 mostrou o porquê da tela preta: o display DRM ligava (DSI-1, 1080x2340@90Hz) e o Phosh caía em seguida com `libinput initialization failed, no input devices`.
- Inicia o `systemd-udevd` dentro do chroot e dispara `udevadm trigger` para `/dev/input`, para o libinput enxergar o toque. Regra udev mantém o grupo 1004 (input do Android).
- Relatório remoto inclui as propriedades udev dos eventos de entrada e o log do udevd.

## Correções da v1.1.3

- Remove a varredura de `/proc/*/fd` do diagnóstico (ela ficava bloqueada em alguns processos do Android, travando o script antes de parar a tela). O diagnóstico agora usa só leitura direta de propriedades, `/dev/dri` e `/sys/class/drm`.
- `exit.lock` de processo morto é removido na hora, sem esperar 20 s.

## Correções da v1.1.2

- O redirecionamento `>> /var/log/phosh-session.log` estava dentro do `su user`, que não pode escrever em `/var/log`. Resultado: `Permission denied` e o `phosh-session` nunca executava. Agora o redirecionamento é feito pelo root, fora do `su`.

## Correções da v1.1.1

- Remove testes com `dd count=0` nos dispositivos DRM/input: no toybox do Android `count=0` significa "sem limite", então o diagnóstico ficava bloqueado em `/dev/input/event0` e o script nunca continuava.
- O lock de sessão só considera ativo um processo cujo cmdline contenha `enter_phosh.sh` ou `oneos_switch.sh` (antes qualquer processo com "phosh" no nome, inclusive o app, bloqueava um novo boot).

## Correções da v1.1.0

- `phosh-session` usa `systemd-cat` quando o binário existe; no chroot não há journald e o `systemd-cat` falhava com `Failed to create stream fd`, então o `phoc` nunca iniciava. O `enter_phosh.sh` agora instala um substituto em `/usr/local/bin/systemd-cat` que executa o comando direto.
- `WLR_BACKENDS` agora é `drm,libinput` (antes era só `drm`, deixando toque e teclado sem entrada).
- `WLR_RENDERER_ALLOW_SOFTWARE=1` e nova tentativa com `WLR_RENDERER=pixman` se o GLES2 falhar rápido.
- Diagnóstico de `/dev/dri`, `/dev/input`, SELinux e processos com DRM aberto é gravado no boot log.
- `exit_phosh.sh` tenta reiniciar o Android duas vezes e faz reboot de emergência se `surfaceflinger`/`zygote` não voltarem.
- Watchdog de início: se o compositor não criar o socket Wayland em 45 s (`PHOSH_START_TIMEOUT`), a sessão é abortada e o Android é restaurado sozinho.

## Compilação exata

```bash
./build_apk.sh
```
