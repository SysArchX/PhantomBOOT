package com.sysarchx.phoshdualboot

import android.content.Context
import android.net.Uri
import android.os.Build
import com.topjohnwu.superuser.Shell
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Future

data class DeviceStatus(
    val rootGranted: Boolean = false,
    val imageFound: Boolean = false,
    val imageBytes: Long = 0L,
    val drmAvailable: Boolean = false,
    val inputDevices: Int = 0,
    val scriptsInstalled: Boolean = false,
    val binariesInstalled: Boolean = false,
    val scriptVersion: String? = null,
    val freeDataBytes: Long = 0L,
    val rootChecked: Boolean = false,
    val error: String? = null,
) {
    val ready: Boolean
        get() = rootGranted && imageFound && drmAvailable && inputDevices > 0 &&
            scriptsInstalled && binariesInstalled
}

object RootManager {
    const val BASE_DIR = "/data/local/linux"
    const val IMAGE_PATH = "$BASE_DIR/debian-phosh.img"
    const val SCRIPTS_DIR = "$BASE_DIR/scripts"
    const val BIN_DIR = "$BASE_DIR/bin"
    const val RUN_DIR = "$BASE_DIR/run"
    const val LOG_PATH = "$BASE_DIR/boot.log"
    const val SELECTED_DE_PATH = "$BASE_DIR/selected_de.conf"
    const val WIFI_CONFIG_PATH = "$BASE_DIR/wifi.conf"

    private const val DEVICE_SCRIPTS_MARKER = "PHOSHDUALBOOT_SCRIPTS_OK"
    private const val LAUNCH_MARKER = "PHOSHDUALBOOT_LAUNCHED"
    private const val LAUNCH_FAIL_MARKER = "PHOSHDUALBOOT_LAUNCH_FAIL"

    private val DEVICE_SCRIPTS = listOf("enter_phosh.sh", "exit_phosh.sh", "panic_button.sh", "remote_agent.sh", "phosh_diag.sh")
    private val ALL_SCRIPTS = DEVICE_SCRIPTS + "prepare_rootfs.sh"
    private val BINARIES = listOf("e2fsck", "resize2fs", "zstd")

    init {
        Shell.enableVerboseLogging = false
    }

    private fun q(value: String): String = "'" + value.replace("'", "'\\''") + "'"

    fun requestRoot(): Boolean {
        return try {
            Shell.getShell()
            Shell.isAppGrantedRoot() == true &&
                Shell.cmd("id -u").exec().getOut().any { it.trim() == "0" }
        } catch (_: Throwable) {
            false
        }
    }

    fun inspect(context: Context, reinstallScripts: Boolean): DeviceStatus {
        val root = requestRoot()
        if (!root) {
            return DeviceStatus(rootChecked = true, error = "Root não concedido pelo KernelSU.")
        }

        var scriptsOk = false
        var binariesOk = false
        var error: String? = null

        if (reinstallScripts) {
            val scriptResult = installScriptsLatest(context)
            scriptsOk = scriptResult.first
            if (!scriptsOk) error = scriptResult.second

            val binaryResult = installBinaries(context)
            binariesOk = binaryResult.first
            if (!binariesOk && error == null) error = binaryResult.second
        } else {
            scriptsOk = Shell.cmd(
                "[ -x ${q("$SCRIPTS_DIR/enter_phosh.sh")} ] && " +
                    "[ -x ${q("$SCRIPTS_DIR/exit_phosh.sh")} ] && " +
                    "[ -x ${q("$SCRIPTS_DIR/panic_button.sh")} ] && echo yes"
            ).exec().getOut().any { it.trim() == "yes" }

            binariesOk = Shell.cmd(
                "[ -x ${q("$BIN_DIR/e2fsck")} ] && " +
                    "[ -x ${q("$BIN_DIR/resize2fs")} ] && " +
                    "[ -x ${q("$BIN_DIR/zstd")} ] && echo yes"
            ).exec().getOut().any { it.trim() == "yes" }
        }

        val imageBytes = readImageSize()
        val drm = Shell.cmd("[ -c /dev/dri/card0 ] && echo yes")
            .exec().getOut().any { it.trim() == "yes" }
        val inputCount = countInputDevices()
        val freeBytes = readFreeDataBytes()
        val installedScriptVersion = readInstalledScriptVersion()

        return DeviceStatus(
            rootGranted = true,
            rootChecked = true,
            imageFound = imageBytes >= 0L,
            imageBytes = imageBytes.coerceAtLeast(0L),
            drmAvailable = drm,
            inputDevices = inputCount,
            scriptsInstalled = scriptsOk,
            binariesInstalled = binariesOk,
            freeDataBytes = freeBytes,
            scriptVersion = installedScriptVersion,
            error = error,
        )
    }

    fun saveWifiNetwork(ssid: String, password: String): Pair<Boolean, String> {
        if (!requestRoot()) return Pair(false, "Root não concedido.")
        val line = "$ssid|$password"
        val cmd = "printf '%s\\n' ${q(line)} >> ${q(WIFI_CONFIG_PATH)} && chmod 0600 ${q(WIFI_CONFIG_PATH)} && echo WIFI_OK"
        val result = Shell.cmd(cmd).exec()
        val output = (result.out + result.err).joinToString("\n")
        return if (result.isSuccess && output.contains("WIFI_OK")) {
            Pair(true, "Rede salva.")
        } else {
            Pair(false, output.ifBlank { "Falha ao salvar rede." })
        }
    }

    fun clearWifiNetworks(): Pair<Boolean, String> {
        if (!requestRoot()) return Pair(false, "Root não concedido.")
        val result = Shell.cmd("rm -f ${q(WIFI_CONFIG_PATH)} && echo WIFI_CLEARED").exec()
        val output = (result.out + result.err).joinToString("\n")
        return if (result.isSuccess && output.contains("WIFI_CLEARED")) {
            Pair(true, "Redes limpas.")
        } else {
            Pair(false, output.ifBlank { "Falha ao limpar redes." })
        }
    }

    fun readWifiNetworks(): List<Pair<String, String>> {
        return try {
            val out = Shell.cmd("cat ${q(WIFI_CONFIG_PATH)} 2>/dev/null || true").exec().getOut()
            out.mapNotNull { line ->
                val parts = line.split("|", limit = 2)
                if (parts.size == 2 && parts[0].isNotBlank()) {
                    Pair(parts[0].trim(), parts[1])
                } else null
            }
        } catch (_: Throwable) {
            emptyList()
        }
    }

    /** Importa redes Wi-Fi salvas no Android (via root). */
    fun importAndroidWifiNetworks(): Pair<Boolean, String> {
        if (!requestRoot()) return Pair(false, "Root não concedido.")
        val networks = mutableListOf<Pair<String, String>>()
        val seenSsids = mutableSetOf<String>()
        val debug = mutableListOf<String>()

        fun decodeXml(raw: String): String {
            var s = raw.trim()
            // Remove surrounding &quot; if present
            while (s.startsWith("&quot;") && s.endsWith("&quot;")) {
                s = s.removePrefix("&quot;").removeSuffix("&quot;")
            }
            s = s.replace("&quot;", "\"")
                .replace("&amp;", "&")
                .replace("&lt;", "<")
                .replace("&gt;", ">")
                .replace("&apos;", "'")
            s = s.trim()
            // Remove surrounding quotes
            if (s.length >= 2 && s.startsWith("\"") && s.endsWith("\"")) {
                s = s.substring(1, s.length - 1)
            }
            return s
        }

        fun addNetwork(ssid: String, psk: String) {
            val cleanSsid = ssid.trim()
            if (cleanSsid.isBlank()) return
            if (cleanSsid in seenSsids) return
            // Skip SSIDs with pipe (breaks wifi.conf format)
            if (cleanSsid.contains("|")) return
            networks.add(Pair(cleanSsid, psk.trim()))
            seenSsids.add(cleanSsid)
        }

        // 1. Find all WifiConfigStore.xml files
        val xmlPaths = mutableListOf<String>()
        xmlPaths.addAll(listOf(
            "/data/misc/apexdata/com.android.wifi/WifiConfigStore.xml",
            "/data/misc/wifi/WifiConfigStore.xml",
            "/data/misc_ce/0/wifi/WifiConfigStore.xml",
            "/data/user/0/com.android.providers.settings/databases/wifi.db",
        ))
        try {
            val findOut = Shell.cmd("find /data -name 'WifiConfigStore.xml' 2>/dev/null || true").exec().getOut()
            for (line in findOut) {
                val p = line.trim()
                if (p.isNotBlank() && p !in xmlPaths) xmlPaths.add(p)
            }
        } catch (_: Throwable) { }
        debug.add("xmlPaths=${xmlPaths.size}")

        var filesFound = 0
        for (xmlPath in xmlPaths) {
            val exists = Shell.cmd("[ -f ${q(xmlPath)} ] && echo yes").exec().getOut().any { it.trim() == "yes" }
            if (!exists) continue
            filesFound++
            val content = Shell.cmd("cat ${q(xmlPath)} 2>/dev/null || true").exec().getOut().joinToString("\n")
            if (content.isBlank()) continue
            debug.add("$xmlPath size=${content.length}")

            // Parse per <Network> block
            val networkBlocks = Regex("""<Network>(.*?)</Network>""", RegexOption.DOT_MATCHES_ALL).findAll(content)
            var parsedAny = false
            for (netBlock in networkBlocks) {
                val block = netBlock.groupValues[1]
                val ssidMatch = Regex("""<string name="SSID">\s*(.*?)\s*</string>""", RegexOption.DOT_MATCHES_ALL).find(block)
                val rawSsid = ssidMatch?.groupValues?.get(1)?.trim()
                if (rawSsid.isNullOrBlank()) continue
                // Check for null SSID
                if (rawSsid.contains("<null")) continue
                val ssid = decodeXml(rawSsid)
                if (ssid.isBlank()) continue

                val pskMatch = Regex("""<string name="PreSharedKey">\s*(.*?)\s*</string>""", RegexOption.DOT_MATCHES_ALL).find(block)
                val rawPsk = pskMatch?.groupValues?.get(1)?.trim()
                val psk = if (rawPsk.isNullOrBlank() || rawPsk.contains("<null")) "" else decodeXml(rawPsk)

                addNetwork(ssid, psk)
                parsedAny = true
            }

            // If no <Network> blocks, try <WifiConfiguration> blocks
            if (!parsedAny) {
                val cfgBlocks = Regex("""<WifiConfiguration>(.*?)</WifiConfiguration>""", RegexOption.DOT_MATCHES_ALL).findAll(content)
                for (cfgBlock in cfgBlocks) {
                    val block = cfgBlock.groupValues[1]
                    val ssidMatch = Regex("""<string name="SSID">\s*(.*?)\s*</string>""", RegexOption.DOT_MATCHES_ALL).find(block)
                    val rawSsid = ssidMatch?.groupValues?.get(1)?.trim()
                    if (rawSsid.isNullOrBlank() || rawSsid.contains("<null")) continue
                    val ssid = decodeXml(rawSsid)
                    if (ssid.isBlank()) continue

                    val pskMatch = Regex("""<string name="PreSharedKey">\s*(.*?)\s*</string>""", RegexOption.DOT_MATCHES_ALL).find(block)
                    val rawPsk = pskMatch?.groupValues?.get(1)?.trim()
                    val psk = if (rawPsk.isNullOrBlank() || rawPsk.contains("<null")) "" else decodeXml(rawPsk)

                    addNetwork(ssid, psk)
                    parsedAny = true
                }
            }

            // Last resort: global regex on entire content (old behavior but per-pair)
            if (!parsedAny) {
                val ssidRegex = Regex("""<string name="SSID">\s*(.*?)\s*</string>""", RegexOption.DOT_MATCHES_ALL)
                val pskRegex = Regex("""<string name="PreSharedKey">\s*(.*?)\s*</string>""", RegexOption.DOT_MATCHES_ALL)
                val ssids = ssidRegex.findAll(content).map { it.groupValues[1].trim() }.toList()
                val psks = pskRegex.findAll(content).map { it.groupValues[1].trim() }.toList()
                for (i in ssids.indices) {
                    val rawSsid = ssids[i]
                    if (rawSsid.contains("<null")) continue
                    val ssid = decodeXml(rawSsid)
                    if (ssid.isBlank()) continue
                    val rawPsk = psks.getOrElse(i) { "" }
                    val psk = if (rawPsk.contains("<null") || rawPsk.isBlank()) "" else decodeXml(rawPsk)
                    addNetwork(ssid, psk)
                }
            }
        }
        debug.add("networks after xml=$networks.size")

        // 2. Fallback: wpa_supplicant.conf
        if (networks.isEmpty()) {
            val wpaPaths = mutableListOf(
                "/data/misc/wifi/wpa_supplicant.conf",
                "/data/misc/wifi/sockets/wpa_supplicant.conf",
            )
            try {
                val findOut = Shell.cmd("find /data -name 'wpa_supplicant.conf' 2>/dev/null || true").exec().getOut()
                for (line in findOut) {
                    val p = line.trim()
                    if (p.isNotBlank() && p !in wpaPaths) wpaPaths.add(p)
                }
            } catch (_: Throwable) { }
            for (wpaPath in wpaPaths) {
                val exists = Shell.cmd("[ -f ${q(wpaPath)} ] && echo yes").exec().getOut().any { it.trim() == "yes" }
                if (!exists) continue
                val content = Shell.cmd("cat ${q(wpaPath)} 2>/dev/null || true").exec().getOut().joinToString("\n")
                val networkBlocks = Regex("""network=\{[^}]*\}""", RegexOption.DOT_MATCHES_ALL).findAll(content)
                for (block in networkBlocks) {
                    val text = block.value
                    val ssidMatch = Regex("""ssid="([^"]*)""").find(text)
                    val pskMatch = Regex("""psk="([^"]*)""").find(text)
                    val ssid = ssidMatch?.groupValues?.get(1) ?: ""
                    val psk = pskMatch?.groupValues?.get(1) ?: ""
                    addNetwork(ssid, psk)
                }
                if (networks.isNotEmpty()) break
            }
        }
        debug.add("networks after wpa=$networks.size")

        // 3. Try dumpsys wifi (may contain SSIDs but usually not passwords)
        if (networks.isEmpty()) {
            try {
                val dump = Shell.cmd("dumpsys wifi 2>/dev/null | grep -i 'SSID:' | head -50 || true").exec().getOut().joinToString("\n")
                val ssidRegex = Regex("""SSID:\s*"?([^"]+)"?""")
                for (m in ssidRegex.findAll(dump)) {
                    val ssid = m.groupValues[1].trim()
                    if (ssid.isNotBlank() && ssid != "<unknown ssid>") {
                        addNetwork(ssid, "")
                    }
                }
            } catch (_: Throwable) { }
        }
        debug.add("networks after dumpsys=$networks.size")

        if (networks.isEmpty()) {
            return Pair(false, "Nenhuma rede encontrada. Debug: ${debug.joinToString("; ")}")
        }

        // Escreve as redes no wifi.conf
        val builder = StringBuilder()
        for ((ssid, psk) in networks) {
            builder.append("$ssid|$psk\n")
        }
        val cmd = "printf '%s' ${q(builder.toString())} > ${q(WIFI_CONFIG_PATH)} && chmod 0600 ${q(WIFI_CONFIG_PATH)} && echo WIFI_IMPORTED"
        val result = Shell.cmd(cmd).exec()
        val output = (result.out + result.err).joinToString("\n")
        return if (result.isSuccess && output.contains("WIFI_IMPORTED")) {
            Pair(true, "${networks.size} rede(s) importada(s). Debug: ${debug.joinToString("; ")}")
        } else {
            Pair(false, output.ifBlank { "Falha ao salvar redes importadas." })
        }
    }

    fun readInstalledScriptVersion(): String? {
        return try {
            val out = Shell.cmd(
                "grep -E '^[#[:space:]]*SCRIPT_VERSION=' ${q("$SCRIPTS_DIR/enter_phosh.sh")} 2>/dev/null | head -1"
            ).exec().getOut()
            val line = out.firstOrNull { it.isNotBlank() }?.trim() ?: return null
            val value = line.substringAfter("SCRIPT_VERSION=").trim().trim('"', '\'')
            if (value.isBlank()) null else value
        } catch (_: Throwable) {
            null
        }
    }

    private fun readImageSize(): Long {
        val out = Shell.cmd(
            "if [ -f ${q(IMAGE_PATH)} ]; then " +
                "stat -c %s ${q(IMAGE_PATH)} 2>/dev/null || echo 0; " +
                "else echo MISSING; fi"
        ).exec().getOut()
        val token = out.firstOrNull { it.isNotBlank() }?.trim()
        return token?.toLongOrNull() ?: -1L
    }

    private fun countInputDevices(): Int {
        val out = Shell.cmd("ls /dev/input/event* 2>/dev/null | wc -l")
            .exec().getOut()
        return out.firstOrNull { it.isNotBlank() }?.trim()?.toIntOrNull() ?: 0
    }

    private fun readFreeDataBytes(): Long {
        val out = Shell.cmd("stat -f -c '%a %S' /data 2>/dev/null || echo '0 0'")
            .exec().getOut()
        val parts = out.firstOrNull { it.isNotBlank() }?.trim()?.split(Regex("\\s+")) ?: emptyList()
        if (parts.size >= 2) {
            val blocks = parts[0].toLongOrNull()
            val blockSize = parts[1].toLongOrNull()
            if (blocks != null && blockSize != null) return blocks * blockSize
        }
        val dfOut = Shell.cmd("df -k /data 2>/dev/null | tail -n 1").exec().getOut()
        val columns = dfOut.firstOrNull { it.isNotBlank() }?.trim()?.split(Regex("\\s+")) ?: emptyList()
        val availableKb = columns.getOrNull(3)?.toLongOrNull()
        return availableKb?.times(1024L) ?: 0L
    }

    private fun installScripts(context: Context): Pair<Boolean, String?> {
        return try {
            val delimiter = "PHOSHDUALBOOT_EOF_${System.nanoTime()}"
            val builder = StringBuilder()
            builder.append("mkdir -p ${q(BASE_DIR)} ${q(SCRIPTS_DIR)} ${q(RUN_DIR)} || exit 1\n")
            for (name in ALL_SCRIPTS) {
                val raw = context.assets.open(name).bufferedReader(Charsets.UTF_8)
                    .use { it.readText() }.replace("\r\n", "\n")
                if (raw.contains(delimiter)) {
                    return Pair(false, "Delimitador de script inválido.")
                }
                builder.append("cat > ${q("$SCRIPTS_DIR/$name")} <<'$delimiter'\n")
                builder.append(raw)
                if (!raw.endsWith("\n")) builder.append('\n')
                builder.append("$delimiter\n")
                builder.append("chmod 0755 ${q("$SCRIPTS_DIR/$name")} || exit 1\n")
                builder.append("chown 0:0 ${q("$SCRIPTS_DIR/$name")} 2>/dev/null || true\n")
            }
            builder.append("echo $DEVICE_SCRIPTS_MARKER\n")

            val result = Shell.cmd(builder.toString()).exec()
            val output = (result.out + result.err).joinToString("\n")
            if (result.isSuccess && output.contains(DEVICE_SCRIPTS_MARKER)) {
                Pair(true, null)
            } else {
                Pair(false, output.ifBlank { "Falha ao instalar scripts." })
            }
        } catch (t: Throwable) {
            Pair(false, t.message ?: "Falha ao ler assets de scripts.")
        }
    }

    /** Instala os scripts mais recentes baixados do GitHub (raw), com fallback para assets. */
    fun installScriptsLatest(context: Context): Pair<Boolean, String?> {
        return try {
            val delimiter = "PHOSHDUALBOOT_EOF_${System.nanoTime()}"
            val builder = StringBuilder()
            builder.append("mkdir -p ${q(BASE_DIR)} ${q(SCRIPTS_DIR)} ${q(RUN_DIR)} || exit 1\n")
            for (name in ALL_SCRIPTS) {
                val raw = fetchRemoteScript(name) ?: context.assets.open(name).bufferedReader(Charsets.UTF_8)
                    .use { it.readText() }.replace("\r\n", "\n")
                if (raw.contains(delimiter)) {
                    return Pair(false, "Delimitador de script inválido.")
                }
                builder.append("cat > ${q("$SCRIPTS_DIR/$name")} <<'$delimiter'\n")
                builder.append(raw)
                if (!raw.endsWith("\n")) builder.append('\n')
                builder.append("$delimiter\n")
                builder.append("chmod 0755 ${q("$SCRIPTS_DIR/$name")} || exit 1\n")
                builder.append("chown 0:0 ${q("$SCRIPTS_DIR/$name")} 2>/dev/null || true\n")
            }
            builder.append("echo $DEVICE_SCRIPTS_MARKER\n")

            val result = Shell.cmd(builder.toString()).exec()
            val output = (result.out + result.err).joinToString("\n")
            if (result.isSuccess && output.contains(DEVICE_SCRIPTS_MARKER)) {
                Pair(true, null)
            } else {
                Pair(false, output.ifBlank { "Falha ao instalar scripts." })
            }
        } catch (t: Throwable) {
            Pair(false, t.message ?: "Falha ao instalar scripts.")
        }
    }

    private fun fetchRemoteScript(name: String): String? {
        return try {
            val url = java.net.URL("https://raw.githubusercontent.com/SysArchX/PhantomBOOT/main/scripts/$name")
            val conn = (url.openConnection() as java.net.HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = 8000
                readTimeout = 12000
                setRequestProperty("User-Agent", "PhoshDualBoot")
            }
            if (conn.responseCode !in 200..299) return null
            conn.inputStream.use { it.readBytes().toString(Charsets.UTF_8).replace("\r\n", "\n") }
        } catch (_: Throwable) {
            null
        }
    }

    private fun installBinaries(context: Context): Pair<Boolean, String?> {
        return try {
            val builder = StringBuilder()
            builder.append("mkdir -p ${q(BIN_DIR)} || exit 1\n")
            for (name in BINARIES) {
                // O binario e copiado pelo app para o cache; o root o move para BIN_DIR.
                val cacheFile = File(context.cacheDir, name)
                if (!cacheFile.exists()) {
                    context.assets.open(name).use { input ->
                        FileOutputStream(cacheFile).use { output -> input.copyTo(output) }
                    }
                }
                builder.append("cp ${q(cacheFile.absolutePath)} ${q("$BIN_DIR/$name")} || exit 1\n")
                builder.append("chmod 0755 ${q("$BIN_DIR/$name")} || exit 1\n")
                builder.append("chown 0:0 ${q("$BIN_DIR/$name")} 2>/dev/null || true\n")
            }
            builder.append("echo PHOSHDUALBOOT_BINARIES_OK\n")

            val result = Shell.cmd(builder.toString()).exec()
            val output = (result.out + result.err).joinToString("\n")
            if (result.isSuccess && output.contains("PHOSHDUALBOOT_BINARIES_OK")) {
                Pair(true, null)
            } else {
                Pair(false, output.ifBlank { "Falha ao instalar binários auxiliares." })
            }
        } catch (t: Throwable) {
            Pair(false, t.message ?: "Falha ao preparar binários auxiliares.")
        }
    }

    fun importImage(
        context: Context,
        sourceUri: Uri,
        allocatedBytes: Long,
        onProgress: (String, Float) -> Unit,
    ): Pair<Boolean, String> {
        if (!requestRoot()) return Pair(false, "Root não concedido pelo KernelSU.")

        val binaries = installBinaries(context)
        if (!binaries.first) return Pair(false, binaries.second ?: "Falha nos binários auxiliares.")

        val installScriptsResult = installScriptsLatest(context)
        if (!installScriptsResult.first) {
            return Pair(false, installScriptsResult.second ?: "Falha nos scripts.")
        }

        val cacheFile = File(context.cacheDir, "phoshdualboot-import")
        val tempImage = "$BASE_DIR/.debian-phosh.img.import"
        val finalImage = IMAGE_PATH

        return try {
            onProgress("Copiando imagem selecionada…", 0f)
            context.contentResolver.openInputStream(sourceUri)?.use { input ->
                FileOutputStream(cacheFile).use { output ->
                    val buffer = ByteArray(1024 * 1024)
                    var total = 0L
                    var read: Int
                    while (true) {
                        read = input.read(buffer)
                        if (read < 0) break
                        if (read == 0) continue
                        output.write(buffer, 0, read)
                        total += read
                        if (total % (8 * 1024 * 1024) == 0L) {
                            onProgress("Copiando imagem selecionada…", -1f)
                        }
                    }
                    output.flush()
                }
            } ?: return Pair(false, "Não foi possível abrir o arquivo selecionado.")

            val isZstd = cacheFile.name.endsWith(".zst", ignoreCase = true) ||
                run {
                    val bytes = cacheFile.inputStream().use { it.readNBytes(4) }
                    bytes.size >= 4 && bytes[0] == 0x28.toByte() &&
                        bytes[1] == 0xB5.toByte() && bytes[2] == 0x2F.toByte() &&
                        bytes[3] == 0xFD.toByte()
                }

            Shell.cmd("rm -f ${q(tempImage)}").exec()

            if (isZstd) {
                onProgress("Descompactando imagem (zstd)…", -1f)
                val result = Shell.cmd(
                    "${q("$BIN_DIR/zstd")} -d -f ${q(cacheFile.absolutePath)} -o ${q(tempImage)} && sync"
                ).exec()
                if (!result.isSuccess) {
                    Shell.cmd("rm -f ${q(tempImage)}").exec()
                    return Pair(false, (result.out + result.err).joinToString("\n")
                        .ifBlank { "Falha na descompactação zstd." })
                }
                // Libera cache antes do resize para reduzir pico de uso em /data.
                cacheFile.delete()
            } else {
                onProgress("Copiando imagem para o armazenamento Linux…", -1f)
                val result = Shell.cmd(
                    "cp ${q(cacheFile.absolutePath)} ${q(tempImage)} && sync || exit 1"
                ).exec()
                if (!result.isSuccess) {
                    Shell.cmd("rm -f ${q(tempImage)}").exec()
                    return Pair(false, (result.out + result.err).joinToString("\n")
                        .ifBlank { "Falha ao copiar a imagem." })
                }
                cacheFile.delete()
            }

            // Redimensiona apenas se o tamanho alocado for maior que a imagem base.
            if (allocatedBytes > 0L) {
                onProgress("Verificando tamanho da partição ext4…", -1f)
                val baseSize = Shell.cmd("stat -c %s ${q(tempImage)} 2>/dev/null || echo 0")
                    .exec().getOut().firstOrNull()?.trim()?.toLongOrNull() ?: 0L
                if (allocatedBytes > baseSize) {
                    val freeBefore = readFreeDataBytes()
                    val needed = allocatedBytes - baseSize
                    if (freeBefore > 0 && needed > (freeBefore - (256L * 1024L * 1024L))) {
                        Shell.cmd("rm -f ${q(tempImage)}").exec()
                        return Pair(false, "Espaço insuficiente em /data para alocar ${allocatedBytes / (1024L * 1024L * 1024L)} GB (livre agora: ${freeBefore / (1024L * 1024L)} MB).")
                    }
                    onProgress("Redimensionando partição ext4…", -1f)
                    val truncate = Shell.cmd(
                        "truncate -s $allocatedBytes ${q(tempImage)} 2>/dev/null || " +
                            "dd if=/dev/zero of=${q(tempImage)} bs=1M " +
                            "seek=${allocatedBytes / (1024 * 1024)} count=0 conv=notrunc 2>/dev/null"
                    ).exec()
                    if (!truncate.isSuccess) {
                        Shell.cmd("rm -f ${q(tempImage)}").exec()
                        return Pair(false, (truncate.out + truncate.err).joinToString("\n")
                            .ifBlank { "Falha ao alocar espaço em disco." })
                    }

                    val fsck = Shell.cmd("${q("$BIN_DIR/e2fsck")} -fy ${q(tempImage)}")
                        .exec()
                    // e2fsck retorna 1 quando corrige erros; isso não é falha fatal.
                    if (fsck.code > 1) {
                        Shell.cmd("rm -f ${q(tempImage)}").exec()
                        return Pair(false, (fsck.out + fsck.err).joinToString("\n")
                            .ifBlank { "Falha no e2fsck." })
                    }

                    val resize = Shell.cmd("${q("$BIN_DIR/resize2fs")} ${q(tempImage)}")
                        .exec()
                    if (!resize.isSuccess) {
                        Shell.cmd("rm -f ${q(tempImage)}").exec()
                        return Pair(false, (resize.out + resize.err).joinToString("\n")
                            .ifBlank { "Falha no resize2fs." })
                    }
                }
            }

            onProgress("Finalizando instalação…", -1f)
            val move = Shell.cmd("mv -f ${q(tempImage)} ${q(finalImage)}").exec()
            if (!move.isSuccess) {
                Shell.cmd("rm -f ${q(tempImage)}").exec()
                return Pair(false, (move.out + move.err).joinToString("\n")
                    .ifBlank { "Falha ao mover a imagem final." })
            }
            Shell.cmd("chmod 0600 ${q(finalImage)} 2>/dev/null || true").exec()

            cacheFile.delete()
            onProgress("Pronto!", 1f)
            Pair(true, "Imagem instalada com sucesso.")
        } catch (t: Throwable) {
            Shell.cmd("rm -f ${q(tempImage)}").exec()
            cacheFile.delete()
            Pair(false, t.message ?: "Falha inesperada na importação.")
        }
    }

    fun removeImage(): Pair<Boolean, String> {
        if (!requestRoot()) return Pair(false, "Root não concedido pelo KernelSU.")
        val result = Shell.cmd("rm -f ${q(IMAGE_PATH)} ${q("$BASE_DIR/.debian-phosh.img.import")}").exec()
        return if (result.isSuccess) {
            Pair(true, "Imagem removida.")
        } else {
            Pair(false, (result.out + result.err).joinToString("\n").ifBlank { "Falha ao remover a imagem." })
        }
    }

    fun setSelectedEnvironment(env: String): Pair<Boolean, String> {
        if (!requestRoot()) return Pair(false, "Root não concedido pelo KernelSU.")
        val allowed = setOf("phosh")
        if (env !in allowed) return Pair(false, "Ambiente inválido: $env")
        val cmd = "mkdir -p ${q(BASE_DIR)} && printf '%s\\n' ${q(env)} > ${q(SELECTED_DE_PATH)} && chmod 0644 ${q(SELECTED_DE_PATH)} && echo PHOSHDUALBOOT_DE_OK"
        val result = Shell.cmd(cmd).exec()
        val output = (result.out + result.err).joinToString("\n")
        return if (result.isSuccess && output.contains("PHOSHDUALBOOT_DE_OK")) {
            Pair(true, env)
        } else {
            Pair(false, output.ifBlank { "Falha ao salvar ambiente." })
        }
    }

    fun checkEnvironmentBinary(env: String): Boolean {
        if (!requestRoot()) return false
        val checkCmd = "command -v phosh-session >/dev/null 2>&1"
        val cmd = "if [ -f ${q(IMAGE_PATH)} ]; then " +
            "MNT=${q(BASE_DIR)}/mnt; " +
            "mkdir -p \$MNT; " +
            "if ! mountpoint -q \$MNT 2>/dev/null; then losetup -f --show ${q(IMAGE_PATH)} >/tmp/loop 2>/dev/null; L=\$(cat /tmp/loop 2>/dev/null); mount -t ext4 -o rw,noatime \$L \$MNT 2>/dev/null || true; fi; " +
            "chroot \$MNT /usr/bin/env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin /bin/sh -c '$checkCmd' && echo yes; " +
            "umount \$MNT 2>/dev/null || true; " +
            "fi"
        val out = Shell.cmd(cmd).exec().getOut()
        return out.any { it.trim() == "yes" }
    }

    fun launchDualBoot(context: Context, environment: String = "phosh"): Pair<Boolean, String> {
        if (!requestRoot()) return Pair(false, "Root não concedido pelo KernelSU.")
        // Sempre regrava os scripts mais recentes (GitHub, com fallback para assets).
        val scripts = installScriptsLatest(context)
        if (!scripts.first) return Pair(false, scripts.second ?: "Falha ao instalar scripts.")
        // Garante que o pacote 'iw' exista na imagem (evita Wi-Fi morrer em ~1 min).
        ensureIw(context)
        val binaries = installBinaries(context)
        if (!binaries.first) return Pair(false, binaries.second ?: "Falha ao instalar binários.")
        setSelectedEnvironment(environment)
        val command = buildString {
            append("mkdir -p ${q(RUN_DIR)} || exit 1\n")
            append(": > ${q(LOG_PATH)} 2>/dev/null || true\n")
            append("if command -v nohup >/dev/null 2>&1; then\n")
            append("  nohup /system/bin/sh ${q("$SCRIPTS_DIR/enter_phosh.sh")} >> ${q(LOG_PATH)} 2>&1 < /dev/null &\n")
            append("else\n")
            append("  ( trap '' HUP; exec /system/bin/sh ${q("$SCRIPTS_DIR/enter_phosh.sh")} >> ${q(LOG_PATH)} 2>&1 ) < /dev/null &\n")
            append("fi\n")
            append("echo \$! > ${q("$RUN_DIR/app-enter.pid")}\n")
            append("sleep 1\n")
            append("pid=\$(cat ${q("$RUN_DIR/app-enter.pid")} 2>/dev/null)\n")
            append("if [ -n \"\$pid\" ] && kill -0 \"\$pid\" 2>/dev/null; then echo $LAUNCH_MARKER; else echo $LAUNCH_FAIL_MARKER; fi\n")
        }
        val result = Shell.cmd(command).exec()
        val output = (result.out + result.err).joinToString("\n")
        return if (output.contains(LAUNCH_MARKER) && result.isSuccess) {
            Pair(true, "Transferência iniciada.")
        } else {
            Pair(false, output.ifBlank { "Falha ao iniciar o script de entrada." })
        }
    }

    fun installEnvironmentPackages(
        context: Context,
        environment: String,
        onProgress: (String, Float) -> Unit,
    ): Pair<Boolean, String> {
        if (!requestRoot()) return Pair(false, "Root não concedido pelo KernelSU.")
        val packages = "phosh-core phoc squeekboard iw fastfetch htop btop neofetch vim nano curl wget git tmux"
        val mountPoint = "$BASE_DIR/mnt"
        val progressFile = "$mountPoint/tmp/pkg-progress.txt"
        val script = buildString {
            append("set -e\n")
            append("mkdir -p $mountPoint\n")
            append("if ! mountpoint -q $mountPoint 2>/dev/null; then\n")
            append("  L=\$(losetup -f --show $IMAGE_PATH) || exit 1\n")
            append("  echo \$L > /tmp/phoshdualboot-loop\n")
            append("  mount -t ext4 -o rw,noatime \$L $mountPoint || exit 1\n")
            append("fi\n")
            append("mkdir -p $mountPoint/tmp\n")
            append(": > $progressFile\n")
            append("printf 'STAGE:updating\\nTOTAL:0\\nDONE:0\\n' > $progressFile\n")
            append("chroot $mountPoint /usr/bin/env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin /bin/sh -c 'apt-get update'\n")
            append("PLAN=\$(chroot $mountPoint /usr/bin/env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin /bin/sh -c 'apt-get install -s --no-install-recommends $packages' | awk '\''/^Inst /{n++} END{print n+0}'\'')\n")
            append("printf 'STAGE:planning\\nTOTAL:%s\\nDONE:0\\n' \"\$PLAN\" > $progressFile\n")
            append("printf 'STAGE:installing\\nTOTAL:%s\\nDONE:0\\n' \"\$PLAN\" > $progressFile\n")
            append("chroot $mountPoint /usr/bin/env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin DEBIAN_FRONTEND=noninteractive /bin/sh -c 'apt-get install -y --no-install-recommends $packages > /tmp/pkg-install.log 2>&1' &\n")
            append("APTPID=\$!\n")
            append("while kill -0 \$APTPID 2>/dev/null; do\n")
            append("  DONE=\$(awk '/^Unpacking /{n++} END{print n+0}' $mountPoint/tmp/pkg-install.log 2>/dev/null)\n")
            append("  printf 'STAGE:installing\\nTOTAL:%s\\nDONE:%s\\n' \"\$PLAN\" \"\$DONE\" > $progressFile\n")
            append("  sleep 1\n")
            append("done\n")
            append("wait \$APTPID\n")
            append("APTEXIT=\$?\n")
            append("DONE=\$(awk '/^Unpacking /{n++} END{print n+0}' $mountPoint/tmp/pkg-install.log 2>/dev/null)\n")
            append("printf 'STAGE:done\\nTOTAL:%s\\nDONE:%s\\nEXIT:%s\\n' \"\$PLAN\" \"\$DONE\" \"\$APTEXIT\" > $progressFile\n")
            append("if [ \"\$APTEXIT\" -ne 0 ]; then cat $mountPoint/tmp/pkg-install.log >&2 || true; exit 1; fi\n")
            append("sync\n")
            append("umount $mountPoint 2>/dev/null || true\n")
            append("if [ -f /tmp/phoshdualboot-loop ]; then losetup -d \$(cat /tmp/phoshdualboot-loop) 2>/dev/null || true; rm -f /tmp/phoshdualboot-loop; fi\n")
            append("echo PHOSHDUALBOOT_PKG_OK\n")
        }
        onProgress("Montando imagem…", -1f)
        val future = Shell.cmd(script).enqueue()
        var lastText = "Montando imagem…"
        while (!future.isDone) {
            Thread.sleep(1000)
            val lines = Shell.cmd("cat ${q(progressFile)} 2>/dev/null || true").exec().getOut()
            val stage = lines.firstOrNull { it.startsWith("STAGE:") }?.substringAfter("STAGE:")?.trim() ?: ""
            val total = lines.firstOrNull { it.startsWith("TOTAL:") }?.substringAfter("TOTAL:")?.trim()?.toIntOrNull() ?: 0
            val done = lines.firstOrNull { it.startsWith("DONE:") }?.substringAfter("DONE:")?.trim()?.toIntOrNull() ?: 0
            val text = when (stage) {
                "updating" -> "Atualizando lista de pacotes…"
                "planning" -> "Planejando instalação… ($total pacotes)"
                "installing" -> {
                    val remaining = (total - done).coerceAtLeast(0)
                    "Instalando pacotes… $done/$total ($remaining restantes)"
                }
                "done" -> "Finalizando…"
                else -> lastText
            }
            val progress = if (total > 0 && stage == "installing") done.toFloat() / total.toFloat() else -1f
            onProgress(text, progress)
            lastText = text
        }
        val result = try {
            future.get()
        } catch (t: Throwable) {
            return Pair(false, t.message ?: "Falha ao instalar pacotes.")
        }
        val output = (result.out + result.err).joinToString("\n")
        // Leitura final do progresso
        val finalLines = Shell.cmd("cat ${q(progressFile)} 2>/dev/null || true").exec().getOut()
        val finalTotal = finalLines.firstOrNull { it.startsWith("TOTAL:") }?.substringAfter("TOTAL:")?.trim()?.toIntOrNull() ?: 0
        val finalDone = finalLines.firstOrNull { it.startsWith("DONE:") }?.substringAfter("DONE:")?.trim()?.toIntOrNull() ?: 0
        if (finalTotal > 0) onProgress("Finalizando…", finalDone.toFloat() / finalTotal.toFloat())
        return if (result.isSuccess && output.contains("PHOSHDUALBOOT_PKG_OK")) {
            Pair(true, "Pacotes instalados.")
        } else {
            Pair(false, output.ifBlank { "Falha ao instalar pacotes." })
        }
    }

    /** Instala ferramentas de terminal escolhidas na imagem Debian. */
    fun installTools(context: Context, packages: List<String>, onProgress: (String, Float) -> Unit): Pair<Boolean, String> {
        if (!requestRoot()) return Pair(false, "Root não concedido pelo KernelSU.")
        if (packages.isEmpty()) return Pair(false, "Nenhuma ferramenta selecionada.")
        val pkgStr = packages.joinToString(" ")
        val mountPoint = "$BASE_DIR/mnt"
        val progressFile = "$mountPoint/tmp/tools-progress.txt"
        val script = buildString {
            append("set -e\n")
            append("mkdir -p $mountPoint\n")
            append("if ! mountpoint -q $mountPoint 2>/dev/null; then\n")
            append("  L=\$(losetup -f --show $IMAGE_PATH) || exit 1\n")
            append("  echo \$L > /tmp/phoshdualboot-loop\n")
            append("  mount -t ext4 -o rw,noatime \$L $mountPoint || exit 1\n")
            append("fi\n")
            append("mkdir -p $mountPoint/tmp\n")
            append(": > $progressFile\n")
            append("printf 'STAGE:updating\\nTOTAL:0\\nDONE:0\\n' > $progressFile\n")
            append("chroot $mountPoint /usr/bin/env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin /bin/sh -c 'apt-get update' 2>&1 | tail -2 || true\n")
            append("printf 'STAGE:installing\\nTOTAL:${packages.size}\\nDONE:0\\n' > $progressFile\n")
            append(": > $mountPoint/tmp/tools-install.log\n")
            append("_ok=0\n")
            append("for _p in $pkgStr; do\n")
            append("  printf 'PKG:%s\\n' \"\$_p\" >> $mountPoint/tmp/tools-install.log\n")
            append("  if chroot $mountPoint /usr/bin/env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin DEBIAN_FRONTEND=noninteractive /bin/sh -c \"apt-get install -y --no-install-recommends \$_p\" >> $mountPoint/tmp/tools-install.log 2>&1; then\n")
            append("    echo \"OK: \$_p\" >> $mountPoint/tmp/tools-install.log\n")
            append("    _ok=\$((_ok + 1))\n")
            append("  else\n")
            append("    echo \"FAIL: \$_p\" >> $mountPoint/tmp/tools-install.log\n")
            append("  fi\n")
            append("  printf 'STAGE:installing\\nTOTAL:${packages.size}\\nDONE:%s\\n' \"\$_ok\" > $progressFile\n")
            append("done\n")
            append("printf 'STAGE:done\\nTOTAL:${packages.size}\\nDONE:%s\\nEXIT:0\\n' \"\$_ok\" > $progressFile\n")
            append("if [ \"\$_ok\" -eq 0 ]; then cat $mountPoint/tmp/tools-install.log >&2 || true; exit 1; fi\n")
            append("sync\n")
            append("umount $mountPoint 2>/dev/null || true\n")
            append("if [ -f /tmp/phoshdualboot-loop ]; then losetup -d \$(cat /tmp/phoshdualboot-loop) 2>/dev/null || true; rm -f /tmp/phoshdualboot-loop; fi\n")
            append("echo PHOSHDUALBOOT_TOOLS_OK\n")
        }
        onProgress("Montando imagem…", -1f)
        val future = Shell.cmd(script).enqueue()
        var lastText = "Montando imagem…"
        while (!future.isDone) {
            Thread.sleep(1000)
            val lines = Shell.cmd("cat ${q(progressFile)} 2>/dev/null || true").exec().getOut()
            val stage = lines.firstOrNull { it.startsWith("STAGE:") }?.substringAfter("STAGE:")?.trim() ?: ""
            val total = lines.firstOrNull { it.startsWith("TOTAL:") }?.substringAfter("TOTAL:")?.trim()?.toIntOrNull() ?: 0
            val done = lines.firstOrNull { it.startsWith("DONE:") }?.substringAfter("DONE:")?.trim()?.toIntOrNull() ?: 0
            val text = when (stage) {
                "updating" -> "Atualizando lista de pacotes…"
                "planning" -> "Planejando instalação… ($total pacotes)"
                "installing" -> {
                    val remaining = (total - done).coerceAtLeast(0)
                    "Instalando ferramentas… $done/$total ($remaining restantes)"
                }
                "done" -> "Finalizando…"
                else -> lastText
            }
            val progress = if (total > 0 && stage == "installing") done.toFloat() / total.toFloat() else -1f
            onProgress(text, progress)
            lastText = text
        }
        val result = try { future.get() } catch (t: Throwable) {
            return Pair(false, t.message ?: "Falha ao instalar ferramentas.")
        }
        val output = (result.out + result.err).joinToString("\n")
        return if (result.isSuccess && output.contains("PHOSHDUALBOOT_TOOLS_OK")) {
            Pair(true, "Ferramentas instaladas.")
        } else {
            Pair(false, output.ifBlank { "Falha ao instalar ferramentas." })
        }
    }

    /** Garante que o pacote 'iw' esteja instalado na imagem (necessario para o Wi-Fi nao morrer). */
    fun ensureIw(context: Context): Pair<Boolean, String> {
        if (!requestRoot()) return Pair(false, "Root não concedido pelo KernelSU.")
        // Verifica se ja existe.
        val check = Shell.cmd("chroot $BASE_DIR/mnt /usr/bin/env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin /bin/sh -c 'command -v iw' 2>/dev/null || true").exec()
        // Se o chroot nao esta montado, monta.
        val mountPoint = "$BASE_DIR/mnt"
        val alreadyMounted = Shell.cmd("mountpoint -q $mountPoint 2>/dev/null && echo yes || echo no").exec().getOut().firstOrNull() == "yes"
        if (!alreadyMounted) {
            val loop = Shell.cmd("losetup -f --show $IMAGE_PATH").exec().getOut().firstOrNull() ?: return Pair(false, "Sem loop device.")
            Shell.cmd("mkdir -p $mountPoint; mount -t ext4 -o rw,noatime $loop $mountPoint").exec()
            Shell.cmd("echo $loop > /tmp/phoshdualboot-loop").exec()
        }
        val iwPath = Shell.cmd("chroot $mountPoint /usr/bin/env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin /bin/sh -c 'command -v iw' 2>/dev/null || true").exec().getOut().firstOrNull()?.trim() ?: ""
        if (iwPath.isNotEmpty()) {
            if (!alreadyMounted) { Shell.cmd("umount $mountPoint 2>/dev/null || true").exec(); Shell.cmd("losetup -d \$(cat /tmp/phoshdualboot-loop) 2>/dev/null || true; rm -f /tmp/phoshdualboot-loop").exec() }
            return Pair(true, "iw ja instalado.")
        }
        // Instala iw.
        Shell.cmd("chroot $mountPoint /usr/bin/env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin /bin/sh -c 'apt-get update' 2>&1 | tail -3").exec()
        val r = Shell.cmd("chroot $mountPoint /usr/bin/env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin DEBIAN_FRONTEND=noninteractive /bin/sh -c 'apt-get install -y --no-install-recommends iw' 2>&1 | tail -5").exec()
        val ok = r.isSuccess
        if (!alreadyMounted) { Shell.cmd("sync; umount $mountPoint 2>/dev/null || true").exec(); Shell.cmd("losetup -d \$(cat /tmp/phoshdualboot-loop) 2>/dev/null || true; rm -f /tmp/phoshdualboot-loop").exec() }
        return if (ok) Pair(true, "iw instalado.") else Pair(false, (r.out + r.err).joinToString("\n"))
    }

    /** Pesquisa pacotes disponiveis no repositorio Debian da imagem. */
    fun searchPackages(context: Context, query: String): List<String> {
        if (!requestRoot()) return emptyList()
        val mountPoint = "$BASE_DIR/mnt"
        val alreadyMounted = Shell.cmd("mountpoint -q $mountPoint 2>/dev/null && echo yes || echo no").exec().getOut().firstOrNull() == "yes"
        if (!alreadyMounted) {
            val loop = Shell.cmd("losetup -f --show $IMAGE_PATH").exec().getOut().firstOrNull() ?: return emptyList()
            Shell.cmd("mkdir -p $mountPoint; mount -t ext4 -o rw,noatime $loop $mountPoint").exec()
            Shell.cmd("echo $loop > /tmp/phoshdualboot-loop").exec()
        }
        val q = query.trim()
        val cmd = if (q.isEmpty()) "apt-cache search . 2>/dev/null | head -n 200" else "apt-cache search $q 2>/dev/null | head -n 200"
        val out = Shell.cmd("chroot $mountPoint /usr/bin/env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin /bin/sh -c '$cmd'").exec().getOut()
        if (!alreadyMounted) {
            Shell.cmd("umount $mountPoint 2>/dev/null || true").exec()
            Shell.cmd("losetup -d \$(cat /tmp/phoshdualboot-loop) 2>/dev/null || true; rm -f /tmp/phoshdualboot-loop").exec()
        }
        return out.map { it.trim() }.filter { it.isNotEmpty() }
    }

    fun isLaunchAlive(): Boolean {
        val output = Shell.cmd(
            "pid=\$(cat ${q("$RUN_DIR/app-enter.pid")} 2>/dev/null); " +
                "if [ -n \"\$pid\" ] && kill -0 \"\$pid\" 2>/dev/null; then echo alive; else echo dead; fi"
        ).exec().getOut()
        return output.any { it.trim() == "alive" }
    }

    fun readLogTail(lines: Int): List<String> {
        val safe = lines.coerceIn(1, 200)
        return Shell.cmd("tail -n $safe ${q(LOG_PATH)} 2>/dev/null || true").exec().getOut()
    }

    /** Relatorio completo para diagnostico remoto (boot.log + logs da sessao + dmesg). */
    fun collectReport(): String {
        val cmd = buildString {
            append("echo '===== boot.log ====='\n")
            append("cat ${q(LOG_PATH)} 2>/dev/null || echo '(sem boot.log)'\n")
            append("for f in seatd.log phosh-session.log phosh-session.gles2.log phosh-session.pixman.log phosh-diag.txt nm.log wpa.log wifi-diag.txt ucm.log pipewire.log wireplumber.log; do\n")
            append("  if [ -f ${q(RUN_DIR)}/\$f ]; then echo \"===== run/\$f =====\"; cat ${q(RUN_DIR)}/\$f; fi\n")
            append("done\n")
            append("echo '===== dmesg ====='\n")
            append("dmesg 2>/dev/null | tail -n 500 || true\n")
            append("echo '===== logcat (app/android) ====='\n")
            append("/system/bin/logcat -d -t 400 2>/dev/null || true\n")
        }
        return Shell.cmd(cmd).exec().getOut().joinToString("\n")
    }

    /** true enquanto o enter_phosh.sh (ou a sessao) ainda esta em execucao. */
    fun isSessionActive(): Boolean {
        val out = Shell.cmd(
            "pid=\$(cat ${q("$RUN_DIR/app-enter.pid")} 2>/dev/null); " +
                "if [ -n \"\$pid\" ] && kill -0 \"\$pid\" 2>/dev/null; then echo alive; " +
                "elif /system/bin/ps -A 2>/dev/null | grep -q '[e]nter_phosh.sh'; then echo alive; " +
                "else echo dead; fi"
        ).exec().getOut()
        return out.any { it.trim() == "alive" }
    }
}
