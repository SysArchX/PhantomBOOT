#!/usr/bin/env bash
# build_apk.sh
# Verifica/instala Java 17 e Android SDK, compila o PhoshDualBoot e copia o APK.
#
# Uso:
#   ./build_apk.sh
#   ANDROID_SDK_ROOT=/caminho/sdk ./build_apk.sh
#   PHOSH_APK_OUT=/caminho PhoshDualBoot-debug.apk ./build_apk.sh

set -Eeuo pipefail

log()  { printf '[build_apk] %s\n' "$*"; }
die()  { printf '[build_apk] ERRO: %s\n' "$*" >&2; exit 1; }

PROJECT_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ANDROID_APP_DIR="$PROJECT_ROOT/android-app"
SDK_ROOT="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-$HOME/Android/Sdk}}"
CMDLINE_TOOLS_URL="${CMDLINE_TOOLS_URL:-https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip}"

# ---------------------------------------------------------------------------
# 1. Java 17
# ---------------------------------------------------------------------------
java_major() {
    "$1/bin/java" -version 2>&1 | sed -n 's/.*version "\([0-9][0-9]*\).*/\1/p' | head -n 1
}

find_java() {
    local candidate major
    if [ -n "${JAVA_HOME:-}" ] && [ -x "${JAVA_HOME}/bin/java" ]; then
        major="$(java_major "$JAVA_HOME")"
        if [ "${major:-0}" -ge 17 ] 2>/dev/null; then
            printf '%s\n' "$JAVA_HOME"
            return 0
        fi
    fi
    for candidate in \
        /usr/lib/jvm/java-17-openjdk-* \
        /usr/lib/jvm/temurin-17-jdk-* \
        /usr/lib/jvm/jdk-17* \
        /usr/lib/jvm/java-21-openjdk-* \
        /usr/lib/jvm/temurin-21-jdk-* \
        /usr/lib/jvm/jdk-21* \
        "$HOME"/jdk* \
        "$HOME"/*jdk* \
        /opt/*jdk*; do
        [ -x "$candidate/bin/java" ] || continue
        major="$(java_major "$candidate")"
        if [ "${major:-0}" -ge 17 ] 2>/dev/null; then
            printf '%s\n' "$candidate"
            return 0
        fi
    done
    return 1
}

if ! JAVA_HOME_FOUND="$(find_java)"; then
    if [ "$(id -u)" -eq 0 ]; then
        log "Java 17 nao encontrado; instalando via apt"
        if command -v apt-get >/dev/null 2>&1; then
            apt-get update
            DEBIAN_FRONTEND=noninteractive apt-get install -y openjdk-17-jdk unzip curl
        else
            die "apt-get indisponivel; instale o OpenJDK 17 manualmente"
        fi
        JAVA_HOME_FOUND="$(find_java)" || die "OpenJDK 17 nao foi instalado corretamente"
    else
        die "Java 17 nao encontrado. Instale openjdk-17-jdk ou rode como root."
    fi
fi

export JAVA_HOME="$JAVA_HOME_FOUND"
export PATH="$JAVA_HOME/bin:$PATH"
log "JAVA_HOME=$JAVA_HOME"
java -version 2>&1 | head -1

# ---------------------------------------------------------------------------
# 2. Android SDK / command line tools
# ---------------------------------------------------------------------------
mkdir -p "$SDK_ROOT"

if [ ! -x "$SDK_ROOT/cmdline-tools/latest/bin/sdkmanager" ]; then
    log "Android command line tools ausentes; baixando"
    command -v curl >/dev/null 2>&1 || die "curl ausente"
    command -v unzip >/dev/null 2>&1 || die "unzip ausente"
    _tmp="$(mktemp -d)"
    curl -L --fail --max-time 300 -o "$_tmp/cmdline.zip" "$CMDLINE_TOOLS_URL"
    rm -rf "$SDK_ROOT/cmdline-tools/latest"
    mkdir -p "$SDK_ROOT/cmdline-tools"
    unzip -q "$_tmp/cmdline.zip" -d "$_tmp/ct"
    mv "$_tmp/ct/cmdline-tools" "$SDK_ROOT/cmdline-tools/latest"
    rm -rf "$_tmp"
fi

export ANDROID_SDK_ROOT="$SDK_ROOT"
export ANDROID_HOME="$SDK_ROOT"
SDKMANAGER="$SDK_ROOT/cmdline-tools/latest/bin/sdkmanager"

# Aceita licencas (idempotente).
yes | "$SDKMANAGER" --sdk_root="$SDK_ROOT" --licenses >/dev/null 2>&1 || true

log "instalando/verificando Android SDK (platforms;android-35, build-tools;35.0.0)"
"$SDKMANAGER" --sdk_root="$SDK_ROOT" \
    "platform-tools" \
    "platforms;android-35" \
    "build-tools;35.0.0" >/tmp/phoshdualboot-sdk-install.log 2>&1
tail -3 /tmp/phoshdualboot-sdk-install.log

# ---------------------------------------------------------------------------
# 3. Compila o APK
# ---------------------------------------------------------------------------
cd "$ANDROID_APP_DIR"

# Garante local.properties apontando para o SDK usado.
printf 'sdk.dir=%s\n' "$SDK_ROOT" > local.properties

log "compilando assembleDebug (pode levar alguns minutos na primeira vez)"
chmod +x ./gradlew
./gradlew --offline assembleDebug 2>&1 | tail -30 || ./gradlew assembleDebug 2>&1 | tail -40

APK_SRC="$ANDROID_APP_DIR/app/build/outputs/apk/debug/app-debug.apk"
[ -f "$APK_SRC" ] || die "APK nao foi gerado em $APK_SRC"

APK_OUT="${PHOSH_APK_OUT:-$PROJECT_ROOT/PhoshDualBoot-1.1.14.apk}"
cp -f "$APK_SRC" "$APK_OUT"
log "APK gerado com sucesso: $APK_OUT"
ls -lh "$APK_OUT"
