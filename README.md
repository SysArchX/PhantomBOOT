# PhoshDualBoot

Dual-boot real de usuário (soft-reboot) entre Android (One UI) e Debian 13 (Trixie) ARM64 com Phosh em um Samsung Galaxy A17 com root via KernelSU e bootloader trancado.

O Phosh assume diretamente `/dev/dri/card0` via `WLR_BACKENDS=drm`, enquanto a One UI é parada (`zygote`, `surfaceflinger` e `hwcomposer`) para liberar o DRM Master. O retorno ao Android é feito pelo `exit_phosh.sh` ou segurando Volume + e Volume − por 5 segundos.

## Estrutura

- `scripts/prepare_rootfs.sh`: prepara a imagem Debian na VPS ARM64 (seatd, Mesa, evtest, grupos).
- `scripts/enter_phosh.sh`: para o Android gráfico, monta a imagem, inicia `seatd` e lança `phosh-session`.
- `scripts/exit_phosh.sh`: encerra o Phosh, desmonta tudo e devolve o controle à One UI.
- `scripts/panic_button.sh`: watchdog de retorno por botões físicos.
- `android-app/`: aplicativo Kotlin + Jetpack Compose + Material 3 (Dynamic Color) + libsu.
- `build_apk.sh`: compila o APK debug.

## Requisitos

- Galaxy A17 (Android 16) com KernelSU ativo.
- Imagem Debian ARM64 em `/data/local/linux/debian-phosh.img` (ou importada pelo app).
- Acesso root no app (KernelSU).
- VPS ARM64 para preparar a imagem, se necessário.

## 1. Preparar a imagem (VPS ARM64)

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

O script verifica/instala o OpenJDK 17, baixa o Android SDK se necessário, instala `platforms;android-35` e `build-tools;35.0.0`, compila e gera `PhoshDualBoot-debug.apk`.

Em arquitetura ARM64, os binários do Android SDK são x86_64; é necessário ter o `box64` com `binfmt_misc` habilitado.

## 3. Instalar e usar o app

1. Instale `PhoshDualBoot-debug.apk`.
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

## Compilação exata

```bash
./build_apk.sh
```
