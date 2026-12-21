# scripts/ — documentação completa (PhoshDualBoot)

Esta pasta contém os scripts de shell que fazem a troca de tela entre Android (One UI) e Debian 13 Trixie ARM64 com Phosh, em um Samsung Galaxy A17 com root via KernelSU e bootloader trancado.

Nada aqui é instalado por pacote: o app Android lê estes arquivos como **assets** (veja `android-app/app/build.gradle.kts`, `assets.srcDirs("../../scripts")`) e os grava em `/data/local/linux/scripts/` com `chmod 0755` e `chown 0:0`. Portanto, **editar um `.sh` aqui exige recompilar o APK** para chegar ao aparelho — a menos que o copy em `/data/local/linux/scripts/` seja atualizado manualmente via root. O app também reescreve os scripts sempre que `inspect(reinstall=true)` ou `importImage` roda, e o usuário pode forçar isso com "Reinstalar scripts".

O `prepare_rootfs.sh` é a exceção: **não roda no aparelho**. Ele é executado na VPS ARM64 (como root/sudo) para preparar a imagem ext4 `debian-phosh.img` que depois é baixada/importada no aparelho.

## Arquitetura da troca de tela (visão geral)

1. O app chama `enter_phosh.sh` em background (via `nohup`/sem SIGHUP), com saída em `/data/local/linux/boot.log`.
2. `enter_phosh.sh` valida pré-requisitos, monta a imagem ext4 em loop, faz bind-mounts de `/dev`, `/dev/pts`, `/proc`, `/sys` e `/sdcard/Download` → `/home/user/AndroidDownloads`.
3. Para os serviços gráficos do Android (`surfaceflinger`, `hwcomposer`/services `vendor.hwcomposer-*`, e `zygote` só se `PHOSH_STOP_ZYGOTE=1`) para liberar o DRM Master (`/dev/dri/card0`).
4. Inicia `panic_button.sh` em background (watchdog).
5. Entra no chroot (com `unshare` de PID quando disponível), inicia `systemd-udevd`, `seatd`, e roda `phosh-session` como usuário `user` (UID 1000) com `WLR_BACKENDS=drm,libinput`.
6. Se o compositor não subir em `PHOSH_START_TIMEOUT` (45 s), aborta sozinho.
7. Ao sair a sessão, `enter_phosh.sh` chama `exit_phosh.sh natural`; o `panic_button.sh` chama `exit_phosh.sh panic-button` quando Volume+ + Volume− são segurados por 5 s.
8. `exit_phosh.sh` mata watchdog e processos do chroot, desmonta em ordem reversa, libera o loop device, religa HWC → SurfaceFlinger → zygote (com 2 tentativas) e, se o Android não voltar, pede reboot de emergência (`setprop sys.powerctl reboot`).

## Caminhos e estado compartilhado

Todos vêm de variáveis com padrão (o app não passa nada; usa os padrões):

- `PHOSH_BASE` → `/data/local/linux` (usa `BASE`)
- `PHOSH_IMG` → `$BASE/debian-phosh.img` (imagem ext4; 6 GiB base, pode ser redimensionada pelo app)
- `PHOSH_MNT` → `$BASE/mnt` (ponto de montagem do chroot)
- `RUN_DIR` → `$BASE/run`
- Scripts → `$BASE/scripts/` (`enter_phosh.sh`, `exit_phosh.sh`, `panic_button.sh`, `prepare_rootfs.sh`)
- Binários auxiliares → `$BASE/bin/` (`e2fsck`, `resize2fs`, `zstd`; vêm de `android-app/app/src/main/assets/`)
- Log principal → `$BASE/boot.log` (o app trunca antes de iniciar)
- Logs da sessão → `$RUN_DIR/seatd.log`, `phosh-session.log`, `phosh-session.gles2.log`, `phosh-session.pixman.log` (copiados de `/var/log/` do chroot ao final)
- Estado em `$RUN_DIR`:
  - `app-enter.pid` — PID do `enter_phosh.sh` (escrito pelo app; usado por `isSessionActive()`)
  - `loop` — loop device usado
  - `exit.lock` — serializa encerramentos concorrentes (sessão + panic)
  - `needs_zygote`, `needs_zygote_secondary`, `needs_surfaceflinger`, `stopped_hwc` — o que foi parado, para o exit religar
  - `trigger` — pedido de saída gravado pelo watchdog (`panic-button`)
  - `panic-*.state`, `panic-*.state.tmp` — estado das teclas por dispositivo de entrada
  - `.phoshdualboot.lock` (em `$BASE`) — lock de sessão única (contém PID)
- Dentro do chroot: `/tmp/phosh-inner.sh` (script interno), `/tmp/phosh-diag.txt` (diagnóstico), `/tmp/phosh-report/` (relatórios), `/usr/local/bin/systemd-cat` (wrapper), `/etc/udev/rules.d/99-android-input.rules`.

## Relatório remoto (VPS)

- URL: `http://163.176.170.31:8080/` (variável `PHOSH_REPORT_URL`). O servidor aceita POST/PUT somente com o cabeçalho `X-Upload-Token` (token embutido em `REPORT_TOKEN`, o mesmo de `RemoteLog.TOKEN`; variável `PHOSH_REPORT_TOKEN` sobrescreve) e grava os logs fora da pasta pública, em `/home/lazaro/phosh-private/uploads/<timestamp>-<X-Filename>`. O GET serve somente arquivos permitidos (APK, imagens, scripts), sem listagem.
- Cabeçalhos: `X-Upload-Token` e `X-Filename: <nome>.log`.
- `REPORT_ID` = `phoshdualboot-<modelo>_<data-hora>` (`PHOSH_REPORT_ID` sobrescreve).
- `enter_phosh.sh` envia relatório do chroot ao final (`$MNT/tmp/phosh-report/android-session-end.txt`, tag `session-end`) tentando `curl` e depois `busybox wget` dentro do chroot.
- O app Android (`RemoteLog.kt` / `LogReporter.kt`) também envia `boot.log` + logs + `dmesg`. O script faz upload próprio para funcionar mesmo se o app morrer.

## `enter_phosh.sh` (830 linhas)

Ponto de entrada no aparelho. Uso: `/system/bin/sh /data/local/linux/scripts/enter_phosh.sh` (saída redirecionada pelo chamador).

Ordem do fluxo:

1. `PATH` inclui `/data/adb/ksu/bin:/data/adb/ap/bin:/data/adb/magisk:/system/bin:/system/xbin:/vendor/bin`.
2. Funções de limpeza: `is_mounted`, `umount_one`, `detach_loop`, `unmount_own_mounts`, `cleanup` (trap em EXIT/INT/TERM). `cleanup` desmonta só o que foi montado e, se ainda houver serviços parados, chama `exit_phosh.sh` para restaurar.
3. Pré-requisitos antes de parar qualquer coisa do Android: imagem existe, `/dev/dri/card0`, root, etc.
4. **Lock de sessão** (`$BASE/.phoshdualboot.lock`): impede duas sessões simultâneas; lock de processo morto é reciclado; confere que o PID tem `enter_phosh.sh` ou `oneos_switch.sh` no cmdline (evita falso positivo com o app). Também espera um `exit_phosh.sh` anterior terminar de desmontar.
5. Monta `$IMG` em loop (`losetup -f --show`, salva em `$RUN_DIR/loop`), `mount -t ext4 -o rw,noatime,nodiratime`.
6. Bind-mounts: `/dev`, `/dev/pts`, `/proc`, `/sys`; garante `/etc/resolv.conf` (1.1.1.1/8.8.8.8) e `/etc/hosts` com localhost; cria `/run/user/1000` (1000:1000, 0700), `/tmp` 1777; remove `seatd.sock` e sockets Wayland antigos.
7. Valida a imagem **antes** de parar a UI: `id user` no chroot com `PATH` limpo de Debian; presença de `/usr/sbin/seatd`, `/usr/bin/phosh-session`, `/usr/bin/phoc` (também via `chroot` + `command -v` com PATH Debian — o PATH do Android não tem `/usr/sbin`).
8. Grava diagnóstico em `$MNT/tmp/phosh-diag.txt` (modelo, device, Android/SDK, hardware, SELinux, `/dev/dri`, contagem de `/dev/input/event*`, uevent DRM, status dos conectores em `/sys/class/drm/card0-*/status`). **Não usa** varredura de `/proc/*/fd` (trava em alguns processos Android) nem `dd count=0` (toybox interpreta como sem limite e trava).
9. Bind de `/sdcard/Download` → `$MNT/home/user/AndroidDownloads` (se existir).
10. Para o Android: `stop_and_wait` em `surfaceflinger` e nos serviços de HWComposer descobertos dinamicamente (procura por `hwcomposer`/`composer` em `init.svc.*`), grava `stopped_hwc` e `needs_surfaceflinger`. **Zygote é mantido** por padrão (parar o framework pode causar reboot em Samsung/One UI); `PHOSH_STOP_ZYGOTE=1` só para teste. Espera os FDs de DRM fecharem.
11. Inicia `panic_button.sh` em background (grava `RUN_DIR/trigger` se o combo for detectado; `enter_phosh.sh` também monitora o trigger? — o watchdog dispara `exit_phosh.sh` diretamente).
12. Funções `upload_file` / `send_report` para enviar relatórios à VPS.
13a. Inicia `dbus-daemon --system` no chroot e espera `/run/dbus/system_bus_socket` antes do `phosh-session` (v1.1.7). Sem isso o `gnome-session` aborta com `Failed to connect to system bus`.
13. Gera `/usr/local/bin/systemd-cat` wrapper no chroot: sem journald, o `systemd-cat -t phoc phoc ...` do `phosh-session` falhava com `Failed to create stream fd` e o `phoc` nunca iniciava. O wrapper descarta flags e executa o comando.
14. Monta o script interno `$MNT/tmp/phosh-inner.sh` (executado dentro do chroot):
    - exporta `PHOSH_IN_PIDNS`; se não houver `--mount-proc`, remonta `proc` em `/proc`.
    - checa `/dev/dri` e `/dev/input/event*` visíveis.
    - `rm -f /run/seatd.sock*`, sockets Wayland antigos.
    - inicia `SEATD_VTBOUND=0 seatd -u user -g video` (Android não tem VTs; socket fixo `/run/seatd.sock`); espera até 5 s pelo socket; `chown user:video`, `chmod 0660`. Se falhar, envia relatório `seatd-falhou` e sai.
    - inicia `systemd-udevd --daemon` (procura em PATH, `/lib/systemd/systemd-udevd`, `/usr/lib/systemd/systemd-udevd`), espera `/run/udev/control`, escreve a regra `SUBSYSTEM=="input", KERNEL=="event*", GROUP="1004", MODE="0660"` (grupo 1004 é o `input` do Android — não quebrar o toque do Android depois), roda `udevadm trigger --subsystem-match=input --action=add` e `udevadm settle --timeout=4`. O libinput só enxerga `/dev/input/event*` com o banco `/run/udev/data` (`ID_INPUT*`).
    - **Fallback do udev (v1.1.9)**: se `/run/udev/data/c13:*` continuar vazio, `seed_udev_db` usa `udevadm test-builtin input_id /sys/class/input/eventN` (ou heurística por capacidades) para gravar o banco manualmente com `ID_INPUT*` e `ID_SEAT=seat0`; depois confere `udevadm info -q property` e, se o `user` não consegue ler/escrever o evento, aplica `chmod 0666` (o dono/modo original é salvo em `$RUN_DIR/input_modes` e restaurado pelo `exit_phosh.sh`).
    - **D-Bus do sistema (v1.1.10)**: o socket `/run/dbus/system_bus_socket` fica na imagem persistente e pode sobrar de uma sessão anterior sem daemon. O script testa o bus com `dbus-send --system ... org.freedesktop.DBus.GetId`; se não responder, remove socket/pid velhos, encerra um `dbus-daemon` antigo (pid em `/run/dbus/pid`) e inicia um novo. Só aceita o bus se o teste passar.
    - **Tela sempre ligada (v1.1.9)**: `_prepare_user_settings` roda `gsettings` como `user` (`dbus-run-session`) para `idle-delay=0`, `lock-enabled=false`, `idle-activation-enabled=false`, `idle-dim=false`, `sleep-inactive-ac-timeout=0`.
    - `run_session <renderer>`:
      - `su -s /bin/bash user -c '...'` com `HOME=/home/user`, `XDG_RUNTIME_DIR=/run/user/1000`, `XDG_SESSION_TYPE=wayland`, `XDG_CURRENT_DESKTOP=Phosh:GNOME`, `LIBSEAT_BACKEND=seatd`, `WLR_BACKENDS=drm,libinput`, `WLR_DRM_DEVICES=/dev/dri/card0`, `WLR_RENDERER=<renderer>`, `WLR_LIBINPUT_NO_DEVICES=1`, `WLR_RENDERER_ALLOW_SOFTWARE=1`.
      - O redirecionamento do log (`>> /var/log/phosh-session.log`) é feito **pelo root, fora do `su`** (v1.1.2 corrigiu `Permission denied` que impedia a sessão de iniciar).
      - Log: gles2 → `/var/log/phosh-session.log`; pixman → `/var/log/phosh-session.pixman.log` (e cópia em `gles2`).
      - Watchdog de início: se o socket Wayland não aparecer em `PHOSH_START_TIMEOUT` (padrão 45 s), mata os processos do usuário (`_kill_user_procs`) e aborta.
      - Tenta `gles2`; se retornar rápido (falha de render), tenta `pixman`. Se ambos falham, envia relatório.
    - copia logs de `/var/log/` do chroot para `$RUN_DIR/` e envia relatório via chroot (`curl` ou `busybox wget`).
15. Escolha do `unshare` (compatibilidade Android — toybox/busybox/util-linux mudam):
    - prefere `busybox unshare` se `busybox unshare --help` funcionar; senão `unshare`.
    - testa em ordem: `--pid --fork --mount-proc`, `--pid --fork`, `-p -f`, `--pid`, `-p`; se nada funcionar, roda sem PID namespace (`PHOSH_IN_PIDNS=0`).
16. Roda `chroot $MNT /bin/bash /tmp/phosh-inner.sh` conforme o modo escolhido.
17. Ao final copia logs do chroot, envia relatório `session-end`, remove `/tmp/phosh-inner.sh` e chama `exit_phosh.sh natural` (se der certo, zera flags de montagem/serviços para o `cleanup` não repetir).
18. `exit $SESSION_RC`.

Variáveis úteis: `PHOSH_IMG`, `PHOSH_BASE`, `PHOSH_MNT`, `PHOSH_STOP_ZYGOTE`, `PHOSH_START_TIMEOUT`, `PHOSH_REPORT_URL`, `PHOSH_REPORT_ID`, `PHOSH_REBOOT_FALLBACK` (lido pelo exit).

## `exit_phosh.sh` (326 linhas)

Uso: `/system/bin/sh /data/local/linux/scripts/exit_phosh.sh [motivo]` (motivo padrão `manual`; `enter` usa `natural`; panic usa `panic-button`).

1. Lock `$RUN_DIR/exit.lock` para serializar encerramentos; lock de processo morto é removido na hora (v1.1.3).
2. `kill_watchdog` (mata `panic_button.sh` e leitores de `/dev/input`) e `kill_chroot_processes` (mata processos com root do chroot em `$MNT`).
3. Desmonta em ordem reversa: `AndroidDownloads` → `/sys` → `/proc` → `/dev/pts` → `/dev` → `$MNT`, com retry (`unmount_with_retry`); `sync`.
4. Libera loop device lido de `$RUN_DIR/loop`; fallback varre `losetup -a` procurando `($IMG)`; remove `$RUN_DIR/loop`.
5. Religa os serviços gráficos do Android (antes, restaura dono/modo originais de `/dev/input/event*` a partir de `$RUN_DIR/input_modes`, gravado pelo `enter_phosh.sh` na v1.1.9):
   - os HWC anotados em `$RUN_DIR/stopped_hwc` (ordem do arquivo);
   - `surfaceflinger` se `needs_surfaceflinger` existir, ou se não houver estado salvo e ele não estiver `running`;
   - `zygote_secondary` se `needs_zygote_secondary`; `zygote` se `needs_zygote` ou se não estiver `running` e não houver `needs_surfaceflinger`.
   - `start_and_wait` usa `start <svc>` e espera `init.svc.<svc> == running`.
6. Confere `surfaceflinger` e `zygote` com `getprop init.svc.*`; se algum não estiver `running`, tenta de novo após 2 s.
7. Se ainda não voltou: se `PHOSH_REBOOT_FALLBACK=1` (padrão), executa `setprop sys.powerctl reboot`.
8. Remove arquivos de estado (`needs_*`, `stopped_hwc`, `trigger`, `panic-*.state*`) e sai 0.

Ponto importante: **não existe Desligar do Android** aqui; só religa serviços e, em último caso, reboot de emergência. O `exit.lock` fica no `$RUN_DIR`.

## `panic_button.sh` (156 linhas)

Watchdog de retorno de emergência, iniciado em background por `enter_phosh.sh`.

- Lê diretamente `/dev/input/event*` (não usa `getevent`): `struct input_event` de 24 bytes em ARM64 (timeval 16 bytes + type/u16 + code/u16 + value/s32).
- Teclas: `KEY_VOLUMEUP=115`, `KEY_VOLUMEDOWN=114`, `HOLD_SECONDS=5`.
- Um worker (`watch_device`) por dispositivo de entrada, com arquivo de estado próprio (`$RUN_DIR/panic-*.state`) porque as duas teclas costumam estar no mesmo `gpio-keys`.
- Quando as duas ficam pressionadas juntas, agenda `check_hold_timer`; se continuarem após 5 s, chama `exit_phosh.sh panic-button` e grava `$RUN_DIR/trigger`.
- Encerrado pelo `exit_phosh.sh` ao final da sessão.

## `prepare_rootfs.sh` (186 linhas)

Executado **na VPS ARM64** (root/sudo), com a imagem desmontada ou já montada.

- Padrões: `IMG=$HOME/phosh-build/debian-phosh.img`, `MNT=$HOME/phosh-build/mnt` (sobrescreva com `PHOSH_IMG`/`PHOSH_MNT`).
- Monta a imagem em loop e faz bind de `/dev`, `/dev/pts`, `/proc`, `/sys` e `/etc/resolv.conf` para rodar `apt-get` dentro do chroot; registra montagens (`MOUNTS`, `track_mount`, `ensure_bind`) e desmonta tudo em `cleanup` (trap).
- Instala pacotes Debian necessários ao Phosh/DRM: `seatd`, `libseat1`, `libgl1-mesa-dri`, `mesa-vulkan-drivers`, `evtest`, `mesa-utils`, `xwayland` (além de dependências do `phosh-session`/`phoc`).
- Garante DNS funcional durante o apt e garante os grupos usados por DRM (`/dev/dri`) e entrada (`/dev/input`).
- Garante o usuário `user` (UID/GID 1000) e o adiciona a `video`, `input`, `render`.
- Garante `/run` (para `/run/seatd.sock`).
- O `enter_phosh.sh` também reaplica DNS, `/run/user/1000` e a regra udev no boot.

## Armadilhas conhecidas (já causaram bug)

- **toybox `dd count=0`**: significa "sem limite" e trava para sempre. Nunca use `count=0` em diagnóstico. (v1.1.1)
- **Varredura `/proc/*/fd`**: trava em alguns processos Android. Não usar. (v1.1.3)
- **`systemd-cat` sem journald**: falha com `Failed to create stream fd`; por isso o wrapper em `/usr/local/bin/systemd-cat`. (v1.1.0)
- **Redirecionamento de log do `phosh-session`**: precisa ser feito pelo root fora do `su user`. (v1.1.2)
- **PATH do Android no chroot**: não tem `/usr/sbin`; sempre validar com `env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin`.
- **libinput sem dispositivos**: `phoc` morre com `libinput initialization failed, no input devices`. Solução: `WLR_LIBINPUT_NO_DEVICES=1` + `systemd-udevd` no chroot com `/run/udev/data` (`ID_INPUT*`). (v1.1.4)
- **DRM preso**: se SurfaceFlinger/HWC não param, o DRM Master não é liberado e o Phosh não abre o display.
- **`unshare` varia por Android**: toybox às vezes rejeita flags; testar modos em ordem (feito no `enter_phosh.sh`).
- **`su` travando**: processos do usuário `user` ainda vivos podem segurar o `su`; `_kill_user_procs` resolve no timeout.
- **Reboot ao parar zygote**: em Samsung/One UI, parar o framework pode reiniciar; manter zygote por padrão.

## Histórico de versões (raiz do repo)

- v1.0.x: criação do fluxo, UI, correções de `unshare`, lock, importação da imagem.
- v1.1.0: wrapper `systemd-cat`, `WLR_BACKENDS=drm,libinput`, `WLR_RENDERER_ALLOW_SOFTWARE=1` + fallback pixman, diagnóstico DRM/SELinux, 2 tentativas no exit + reboot de emergência, watchdog de 45 s, log remoto VPS.
- v1.1.1: remove `dd count=0`; lock de sessão mais restrito.
- v1.1.2: redirecionamento do log do `phosh-session` como root.
- v1.1.3: remove varredura `/proc/*/fd`; lock de exit morto reciclado na hora.
- v1.1.4: `WLR_LIBINPUT_NO_DEVICES=1`; `systemd-udevd` no chroot + regra udev grupo 1004; relatório com propriedades udev e log do udevd.
- v1.1.5: atualizador interno no app (GitHub releases) + envio automático do log no boot (`BootReceiver`).
- v1.1.6: envio remoto com token `X-Upload-Token`; logs fora da pasta pública; servidor somente leitura no GET.
- v1.1.7: inicia o D-Bus do sistema (`dbus-daemon --system`) no chroot antes do `phosh-session`; corrige o aborto do `gnome-session` por falta de system bus.
- v1.1.8: tela cheia de log no boot (mostrada pelo app antes do Phosh assumir o DRM); atualização do app com `pm install` desanexado e progresso em %/MB.
- v1.1.9: banco udev semeado manualmente quando o udevd do chroot não gera `/run/udev/data` (corrige o Phosh sem toque); libera acesso do user a `/dev/input/event*` com restauração no exit; `idle-delay=0` e bloqueio/suspensão desligados; diagnóstico de input no relatório.
- v1.1.10: verifica se o D-Bus do sistema responde antes de aceitar o socket existente; limpa socket/pid velhos em `/run/dbus` e reinicia o `dbus-daemon --system` (corrige o aborto do `gnome-session` no segundo boot).
- v1.1.13: watchdog de panic button monitora só dispositivos com teclas de volume (evita ler o touchscreen a cada toque, que causava artefatos/travamento); renderizador pixman antes do gles2; Wi-Fi com rfkill + wlan0 up/down + NM gerenciando a interface; PulseAudio iniciado no chroot com grupo audio; prepare_rootfs instala pulseaudio, alsa-utils, network-manager, wpasupplicant, rfkill, iproute2 e adiciona user ao grupo audio.
- v1.1.29: watchdog usa `getevent`, estado global de Volume Up/Down e capabilities de 64 bits; watcher do power usa `getevent` e alterna DSI-1 via `wlr-randr`; canal remoto VPS -> aparelho com agente e fila de comandos.
- v1.1.38: áudio com PipeWire (imagem não tem PulseAudio); phoc.ini no caminho correto; logs de Wi-Fi/áudio em `/data/local/linux/run`; `remote_agent.sh` instalado no aparelho.
- v1.1.40: CSS do painel superior do Phosh com `padding-top: 56px` e `min-height: 32px` para o relógio sair de baixo do notch.
- v1.1.39: pixman com AFBC/direct-scanout desligados, GSK cairo, 720x1560@60 scale 1.5 (fallback 1080x2340@60 scale 1.75), phoc em cpu6/7 com renice -15; Wi-Fi acorda wmtWifi no host e inicia wpa_supplicant nl80211 + NM; backup/restore do mixer ALSA e UCM; saída mata sessão/fds de DRM/input e usa HWC -> SurfaceFlinger -> ctl.restart zygote.

## Como testar/validar aqui

Não há aparelho conectado neste host (aarch64 com box64). O que dá para validar localmente:

```bash
bash -n scripts/enter_phosh.sh scripts/exit_phosh.sh scripts/panic_button.sh scripts/prepare_rootfs.sh
```

e recompilar o APK com `./build_apk.sh` (os scripts entram como assets). Testes reais de tela/DRM só no Galaxy A17.

## Regras para futuras alterações

- Não usar `dd count=0`, não varrer `/proc/*/fd`, não depender de `systemd-cat`/journald no chroot.
- Qualquer nova montagem deve ser rastreada e desmontada no `cleanup` do enter e no `exit_phosh.sh` (ordem reversa).
- Qualquer novo log importante deve ir para `$BASE/boot.log` (via `log`/`log_inner`) e ser incluído em `collectReport()` do app.
- Ao mudar o formato de relatório, manter `RemoteLog`/`LogReporter` e `send_report`/`_upload_via_chroot` compatíveis.
- Antes de parar serviços Android, fazer toda validação possível.
- Sempre testar a sintaxe (`bash -n`) e recompilar o APK para atualizar os assets.
- Comandos no aparelho são executados como root (KernelSU); o app instala os scripts com `chown 0:0`.
- v1.1.58: phoc.ini gravado em `/etc/phosh/phoc.ini` (caminho real usado pelo phosh-session; antes ficava em `~/.config` e a resolução não era aplicada), `/tmp/run-out` gravável pelo user (PipeWire/WirePlumber agora iniciam), Wi-Fi desligado pelo framework (`svc wifi disable`) antes de parar HALs, NetworkManager.conf sem `ifupdown/managed=false`, `alsa-utils` instalado quando ausente (aplay/amixer/alsactl/alsaucm).
- v1.1.59: udev anuncia sound/net (escrita em `/sys/class/.../uevent`), regra de som com grupo 1005, taskset toybox (`-ap c0`) para o phoc, restrição do framework Android aos nucleos 0-5, NetworkManager com stdbuf e log unbuffered, script `phosh_diag.sh` que consolida os logs em `$BASE/run/phosh-diag.txt` e chama no final do inner.
- v1.1.60: resolucao padrao 720p (scale=1.5 sobre 1080x2340), backlight no maximo ao entrar, udev db semeado para todos os eventos + trigger uevent de input, permissao 0666 nos eventos de input, user adicionado aos grupos 1004/1005, sink de audio real preferido ao auto_null (UCM HiFi Speaker), nmcli device show corrigido.
