# android-app/ — documentação completa (PhoshDualBoot)

Aplicativo Android nativo em **Kotlin + Jetpack Compose + Material 3 (Dynamic Color)** com root via **libsu (KernelSU)**. É a interface do projeto PhoshDualBoot: instala os scripts e binários no aparelho, importa/redimensiona a imagem Debian, inicia o dual-boot, mostra status/logs, envia logs para a VPS e se atualiza pelo GitHub.

Versão atual: `1.1.31` / `versionCode = 43` (em `app/build.gradle.kts`). `applicationId` e namespace: `com.sysarchx.phoshdualboot`. `minSdk = 28`, `compileSdk/targetSdk = 35`, Java/Kotlin 17.

## Build

Use o script da raiz:

```bash
./build_apk.sh
```

- Verifica/instala OpenJDK 17+ (aqui é OpenJDK 25) e Android SDK em `$HOME/Android/Sdk` (`platforms;android-35`, `build-tools;35.0.0`, `platform-tools`).
- Em ARM64 os binários do SDK são x86_64; este host tem `box64` com `binfmt_misc`.
- Gera `android-app/app/build/outputs/apk/debug/app-debug.apk` e copia para `PhoshDualBoot-debug.apk` na raiz.
- `local.properties` é gerado pelo script e está no `.gitignore`.
- Ferramentas: AGP 8.7.3, Kotlin 2.0.21, Compose BOM 2024.12.01, libsu `6.0.0` (JitPack).

## Estrutura

```
android-app/
├── app/
│   ├── build.gradle.kts                 # versão, SDK, deps, assets
│   └── src/main/
│       ├── AndroidManifest.xml          # permissões, activity, receiver
│       ├── assets/                      # e2fsck, resize2fs, zstd (binários Linux ARM64)
│       ├── res/                         # ícone, cores, strings, tema
│       └── java/com/sysarchx/phoshdualboot/
│           ├── MainActivity.kt          # UI completa (Compose)
│           ├── RootManager.kt           # todas as operações com root
│           ├── Updater.kt               # verificação/baixar/instalar atualização
│           ├── BootReceiver.kt          # envio de log ao ligar
│           ├── LogReporter.kt           # envio contínuo de logs para a VPS
│           ├── RemoteLog.kt             # HTTP POST para a VPS
│           └── ui/Theme.kt              # Material 3 + Dynamic Color
├── build.gradle.kts / settings.gradle.kts / gradle.properties
└── gradlew / gradlew.bat / gradle/wrapper
```

Importante: `app/build.gradle.kts` define `sourceSets.main.assets.srcDirs("../../scripts")`. Os quatro arquivos de `scripts/` viram assets do APK junto com `e2fsck`, `resize2fs` e `zstd`. **Alterar `scripts/*.sh` exige recompilar o APK.**

## AndroidManifest.xml

- Permissões: `INTERNET`, `ACCESS_NETWORK_STATE`, `RECEIVE_BOOT_COMPLETED`.
- `android:usesCleartextTraffic="true"` (HTTP para a VPS, porta 8080).
- `MainActivity`: launcher, `exported=true`, `screenOrientation="portrait"`, `configChanges` para não recriar em rotação/tema.
- `BootReceiver` (`exported=true`): recebe `BOOT_COMPLETED` e `MY_PACKAGE_REPLACED` e chama `LogReporter.uploadOnBoot(context)`.

## Caminhos no aparelho (`RootManager`)

- `BASE_DIR = /data/local/linux`
- `IMAGE_PATH = /data/local/linux/debian-phosh.img`
- `SCRIPTS_DIR = /data/local/linux/scripts` (`enter_phosh.sh`, `exit_phosh.sh`, `panic_button.sh`, `prepare_rootfs.sh`)
- `BIN_DIR = /data/local/linux/bin` (`e2fsck`, `resize2fs`, `zstd`)
- `RUN_DIR = /data/local/linux/run` (`app-enter.pid`, `exit.lock`, `loop`, logs...)
- `LOG_PATH = /data/local/linux/boot.log`

## `RootManager.kt` (412 linhas)

Todas as chamadas usam `com.topjohnwu.superuser.Shell` (root do KernelSU). `q()` faz escape de aspas simples para shell.

- `DeviceStatus` (data class): `rootGranted`, `imageFound`, `imageBytes`, `drmAvailable`, `inputDevices`, `scriptsInstalled`, `binariesInstalled`, `freeDataBytes`, `rootChecked`, `error`. `ready` = root + imagem + `/dev/dri/card0` + pelo menos 1 `/dev/input/event*` + scripts + binários.
- `requestRoot()`: pede shell root e confirma `id -u` == 0.
- `inspect(context, reinstallScripts)`:
  - sem root → status com erro "Root não concedido pelo KernelSU.";
  - com `reinstallScripts=true` → regrava scripts (`installScripts`) e binários (`installBinaries`);
  - senão checa executabilidade dos scripts e binários;
  - lê tamanho da imagem (`stat -c %s`), presença de `/dev/dri/card0`, contagem de `/dev/input/event*`, espaço livre em `/data` (`stat -f -c '%a %S'` com fallback `df -k`).
- `installScripts(context)`: lê os 4 scripts dos assets, remove `\r`, grava via heredoc com delimitador único (`PHOSHDUALBOOT_EOF_<nanoTime>`) em `$SCRIPTS_DIR`, `chmod 0755`, `chown 0:0`; confirma com marcador `PHOSHDUALBOOT_SCRIPTS_OK`.
- `installBinaries(context)`: copia `e2fsck`, `resize2fs`, `zstd` dos assets para o cache do app e o root copia para `$BIN_DIR` com `chmod 0755`; confirma `PHOSHDUALBOOT_BINARIES_OK`.
- `importImage(context, sourceUri, allocatedBytes, onProgress)`:
  - garante root, binários e scripts;
  - copia o `content://` escolhido para `cacheDir/phoshdualboot-import` e detecta zstd pelo nome/`.zst` ou magic `28 B5 2F FD`;
  - se zstd: `$BIN_DIR/zstd -d -f` para `$BASE/.debian-phosh.img.import` e apaga o cache (reduz pico de uso em `/data`); senão `cp` para o mesmo arquivo temporário;
  - se `allocatedBytes > tamanho base`: checa espaço livre em `/data` (precisa de folga de 256 MB), `truncate -s` (fallback `dd ... count=0`? — o fallback usa `dd of=... seek=... count=0 conv=notrunc`, que no toybox pode travar; evitar depender dele), `e2fsck -fy` (retorno 1 = corrigiu, não é falha; `>1` é falha), `resize2fs`;
  - `mv` para `$IMAGE_PATH`, `chmod 0600`; erros apagam o temporário e o cache.
- `removeImage()`: apaga a imagem e o temporário de importação.
- `launchDualBoot()`: limpa `boot.log`, roda `enter_phosh.sh` em background com `nohup` (ou `trap '' HUP`), salva `$!` em `$RUN_DIR/app-enter.pid`, espera 1 s e confirma se o PID vive (`PHOSHDUALBOOT_LAUNCHED` / `PHOSHDUALBOOT_LAUNCH_FAIL`).
- `isLaunchAlive()` / `isSessionActive()`: PID de `app-enter.pid` vivo ou processo com `[e]nter_phosh.sh` em `ps -A`.
- `readLogTail(lines)`: `tail -n 1..200` de `boot.log`.
- `collectReport()`: relatório texto com `boot.log` (últimas 400 linhas), `$RUN_DIR/{seatd.log, phosh-session.log, phosh-session.gles2.log, phosh-session.pixman.log}` (últimas 250), e `dmesg` (últimas 100).

## `MainActivity.kt` (834 linhas)

UI única em Compose (`PhoshApp`). Estado principal:

- `phase: Phase` (`CHECKING`, `READY`, `LAUNCHING`, `LAUNCHED`, `IMPORTING`).
- `status: DeviceStatus`, `showConfirm`, `showLog`, `logText`, `launchError`, `launchLog`.
- Importação: `showImport`, `selectedUri/Name/Size`, `allocatedGb` (padrão 16, chips/step 8 GB, mínimo 8, máximo 128), `importing`, `importStage`, `importProgress`, `importError`, `importSuccess`.
- Atualização: `version = Updater.currentVersion(context)`, `updateInfo`, `updateChecked`, `updateChecking`, `showUpdate`, `updateProgress`, `updateBusy`, `updateDone`.

Funções internas:

- `checkUpdate(openIfFound)`: chama `Updater.check` em `Dispatchers.IO`; se houver versão nova e `openIfFound=true`, abre o diálogo.
- `runUpdate()`: baixa o APK (`Updater.download`, progresso 0..100) e instala com `Updater.installAsRoot`; mostra resultado em `updateDone`.
- `runImport()`: chama `RootManager.importImage` com o tamanho alocado; atualiza estágio/progresso e `status`.
- `LaunchedEffect(Unit)` inicial: `refresh(true)` (inspect + reinstalar scripts/binários), `LogReporter.uploadPendingIfChanged(context)` e `checkUpdate(false)` (checagem silenciosa ao abrir).

Componentes/telas:

- Cabeçalho com nome, "by SysArchX · v$version".
- Card de status (`StatusCard`/`StatusRow`): root, imagem (tamanho/GB), DRM, entrada, scripts, binários, espaço livre; botão de refresh.
- Botão principal "Iniciar Dual-Boot (Debian Phosh)" → diálogo de confirmação → `launchDualBoot()`; acompanha `isLaunchAlive` e mostra log/erro.
- "Ver log": `AlertDialog` com `boot.log`.
- Importação/Configuração (`ImportDialog`): seleciona `.img`/`.img.zst`, escolhe espaço, instala e aloca disco; botão "Remover imagem" (com confirmação).
- "Verificar atualização": card com checagem manual; diálogo mostra versão nova, notas (body da release), barra de progresso e botão "Atualizar agora" (ou resultado).
- `EmergencyHint` (combo Volume+ + Volume− por 5 s).
- Helpers: `rememberStatusRefresh` (reconsulta status periodicamente conforme fase), `queryDisplayName`, `querySize`, `formatBytes`.

## `Updater.kt` (146 linhas)

- API: `https://api.github.com/repos/SysArchX/PhoshDualBoot/releases/latest` (User-Agent `PhoshDualBoot`).
- `currentVersion(context)`: `PackageManager.getPackageInfo(...).versionName`.
- `check(context): UpdateInfo?`: lê `tag_name` (remove `v`/`V`), compara com a versão local (`isNewer`, comparação numérica por partes `.`/`-`); procura o primeiro asset com nome terminando em `.apk` (ignora maiúsculas/minúsculas) e monta `UpdateInfo(version, apkUrl, size, notes=body)`. Retorna `null` para "já atualizado", erro de rede ou release sem APK.
- `download(context, info, onProgress)`: baixa para `cacheDir/update-<versão>.apk`, segue redirect, progresso em %; rejeita arquivo < 1 MB.
- `installAsRoot(apk)`: copia para `/data/local/tmp/phoshdualboot-update.apk`, `chmod 0644`, `pm install -r -d`, e considera sucesso se a saída contiver `Success`.

**Requisito para o updater funcionar:** publicar uma release no GitHub com tag `vX.Y.Z` (> versão instalada) e um asset `.apk`. As notas do diálogo vêm do `body` da release.

## `LogReporter.kt` e `RemoteLog.kt`

- `RemoteLog.URL = "http://163.176.170.31:8080/"`; `upload(remoteName, content)` faz POST com os cabeçalhos `X-Upload-Token` (token fixo em `RemoteLog.TOKEN`, igual ao usado nos scripts) e `X-Filename: remoteName`, corpo texto UTF-8, timeouts 5 s/12 s; o servidor grava fora da pasta pública, em `/home/lazaro/phosh-private/uploads/<timestamp>-<X-Filename>` (sem listagem e sem GET público). Sem o token a VPS responde 403.
- `LogReporter.start(context)` (chamado durante a sessão pelo app): envia relatório inicial `phoshdualboot-<sessão>-start.log`, depois a cada 2 s coleta o relatório e envia quando o hash muda (`-1..N.log`), por até 15 min; quando `isSessionActive()` fica falso, envia `-final.log` e guarda o hash em `SharedPreferences("phosh_remote_log", "last_hash")`.
- `LogReporter.uploadPendingIfChanged(context)`: ao abrir o app, se o relatório atual tem hash diferente do salvo, envia `phoshdualboot-startup-<timestamp>.log` e atualiza o hash.
- `LogReporter.uploadOnBoot(context)`: chamado pelo `BootReceiver`; espera até 15 min por rede ativa (`ConnectivityManager.activeNetwork`), tenta enviar `phoshdualboot-boot-<timestamp>.log` a cada 8 s, para ao conseguir.

## Permissões e pontos de atenção

- O app usa root (KernelSU) para tudo em `RootManager`. Sem root concedido, `inspect` retorna erro e nada roda.
- `usesCleartextTraffic` é necessário para o HTTP da VPS.
- `BootReceiver` precisa que o usuário abra o app ao menos uma vez após instalar (Android só entrega o broadcast depois que o app saiu do estado "stopped").
- `Updater.check`/`download` são síncronos; sempre chamar em thread IO (como a UI já faz).
- `collectReport()`/`inspect` executam comandos root; não chamar na thread principal.
- Não testar em aparelho neste host (não há Galaxy A17 conectado); validação aqui é apenas compilação (`./build_apk.sh`) e leitura de código.

## Procedimento para lançar uma nova versão

1. Editar `scripts/*.sh` na raiz (entram como assets).
2. Ajustar `versionName` e somar `versionCode` em `app/build.gradle.kts`.
3. Atualizar a seção de novidades no `README.md` da raiz.
4. Rodar `./build_apk.sh` e confirmar `BUILD SUCCESSFUL`.
5. Publicar a release no GitHub com tag `vX.Y.Z` (ex.: `v1.1.6`) e anexar o `.apk` — o updater interno depende disso.
6. Copiar o APK para a VPS: `cp PhoshDualBoot-debug.apk /home/lazaro/phosh-build/PhoshDualBoot-X.Y.Z.apk` (o servidor `:8080` serve só o APK permitido; mova os antigos para `/home/lazaro/phosh-private/old-apks/`).

## Histórico (resumo)

- v1.0.x: base, UI, importação da imagem, correções de `unshare` e tema.
- v1.1.0: log remoto, watchdog de 45 s, fallback pixman, reboot de emergência.
- v1.1.1: remove `dd count=0`; lock de sessão.
- v1.1.2: log da sessão como root.
- v1.1.3: remove `/proc/*/fd`; lock de exit reciclado.
- v1.1.4: `WLR_LIBINPUT_NO_DEVICES=1`; udevd no chroot; relatório com udev.
- v1.1.5: updater interno (`Updater.kt` + UI), `BootReceiver` (log no boot), versão na tela.
- v1.1.6: log remoto com token `X-Upload-Token`; servidor da VPS somente leitura no GET e com logs fora da pasta pública.
- v1.1.7: inicia o D-Bus do sistema no chroot antes do `phosh-session` (corrige o aborto do `gnome-session`).
- v1.1.8: tela cheia de log no boot (`BootConsole`, `boot.log` ao vivo, barras do sistema ocultas) até o Phosh assumir o display; `pm install` desanexado via script (`setsid`/`nohup`) com resultado em `/data/local/tmp/phoshdualboot-update-result.txt`; download com % e MB baixados/totais/restantes.
- v1.1.10: `enter_phosh.sh` testa se o D-Bus do sistema responde e reinicia o `dbus-daemon --system` quando o socket em `/run/dbus` é só um resto de sessão anterior. O APK não mudou de código Kotlin.
- v1.1.9: scripts `enter_phosh.sh`/`exit_phosh.sh` atualizados (banco udev semeado à mão quando vazio, acesso do user a `/dev/input/event*` com restauração no exit, `idle-delay=0` no `gsettings` e diagnóstico de input). O APK não mudou de código Kotlin; os scripts entram como assets.
