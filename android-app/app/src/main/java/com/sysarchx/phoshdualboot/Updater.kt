package com.sysarchx.phoshdualboot

import android.content.Context
import com.topjohnwu.superuser.Shell
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL

data class UpdateInfo(
    val version: String,
    val apkUrl: String,
    val size: Long,
    val notes: String,
)

sealed class UpdateCheckResult {
    data class Available(val info: UpdateInfo) : UpdateCheckResult()
    object UpToDate : UpdateCheckResult()
    object NoNetwork : UpdateCheckResult()
}

/** Consulta a ultima release no GitHub, baixa o APK e instala com root. */
object Updater {
    private const val API = "https://api.github.com/repos/SysArchX/PhantomBOOT/releases/latest"

    fun currentVersion(context: Context): String {
        return try {
            context.packageManager.getPackageInfo(context.packageName, 0).versionName ?: "0"
        } catch (_: Throwable) {
            "0"
        }
    }

    /** Verifica atualizacao; distingue up-to-date de sem rede. */
    fun check(context: Context): UpdateCheckResult {
        var conn: HttpURLConnection? = null
        return try {
            conn = (URL(API).openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = 8000
                readTimeout = 12000
                setRequestProperty("User-Agent", "PhoshDualBoot")
                setRequestProperty("Accept", "application/vnd.github+json")
            }
            if (conn.responseCode !in 200..299) return UpdateCheckResult.NoNetwork
            val json = JSONObject(conn.inputStream.use { it.readBytes().toString(Charsets.UTF_8) })
            val version = json.optString("tag_name").trim().removePrefix("v").removePrefix("V")
            if (version.isBlank()) return UpdateCheckResult.NoNetwork
            if (!isNewer(version, currentVersion(context))) return UpdateCheckResult.UpToDate
            val assets = json.optJSONArray("assets") ?: return UpdateCheckResult.UpToDate
            var apkUrl: String? = null
            var size = 0L
            for (i in 0 until assets.length()) {
                val a = assets.optJSONObject(i) ?: continue
                val name = a.optString("name")
                if (name.endsWith(".apk", ignoreCase = true)) {
                    apkUrl = a.optString("browser_download_url")
                    size = a.optLong("size")
                    break
                }
            }
            val url = apkUrl ?: return UpdateCheckResult.UpToDate
            if (url.isBlank()) return UpdateCheckResult.UpToDate
            UpdateCheckResult.Available(UpdateInfo(version, url, size, json.optString("body")))
        } catch (_: Throwable) {
            UpdateCheckResult.NoNetwork
        } finally {
            try {
                conn?.disconnect()
            } catch (_: Throwable) {
            }
        }
    }

    private fun isNewer(remote: String, local: String): Boolean {
        val r = remote.split(".", "-").mapNotNull { it.toIntOrNull() }
        val l = local.split(".", "-").mapNotNull { it.toIntOrNull() }
        if (r.isEmpty()) return false
        for (i in 0 until maxOf(r.size, l.size)) {
            val a = r.getOrElse(i) { 0 }
            val b = l.getOrElse(i) { 0 }
            if (a != b) return a > b
        }
        return false
    }

    /** Baixa o APK para o cache do app. onProgress recebe (pct 0..100, bytes baixados, bytes totais). */
    fun download(context: Context, info: UpdateInfo, onProgress: (Int, Long, Long) -> Unit): File? {
        val out = File(context.cacheDir, "update-${info.version}.apk")
        var conn: HttpURLConnection? = null
        return try {
            conn = (URL(info.apkUrl).openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                instanceFollowRedirects = true
                connectTimeout = 10000
                readTimeout = 30000
                setRequestProperty("User-Agent", "PhoshDualBoot")
            }
            if (conn.responseCode !in 200..299) return null
            val total = if (info.size > 0) info.size else conn.contentLengthLong
            conn.inputStream.use { input ->
                out.outputStream().use { output ->
                    val buf = ByteArray(64 * 1024)
                    var done = 0L
                    var lastPct = -2
                    while (true) {
                        val n = input.read(buf)
                        if (n < 0) break
                        output.write(buf, 0, n)
                        done += n
                        if (total > 0) {
                            val pct = ((done * 100) / total).toInt()
                            if (pct != lastPct) {
                                lastPct = pct
                                onProgress(pct, done, total)
                            }
                        } else {
                            onProgress(-1, done, 0L)
                        }
                    }
                }
            }
            if (out.length() < 1024 * 1024) return null
            out
        } catch (_: Throwable) {
            out.delete()
            null
        } finally {
            try {
                conn?.disconnect()
            } catch (_: Throwable) {
            }
        }
    }

    const val INSTALL_RESULT = "/data/local/tmp/phoshdualboot-update-result.txt"
    private const val INSTALL_SCRIPT = "/data/local/tmp/phoshdualboot-install.sh"
    private const val INSTALL_TARGET = "/data/local/tmp/phoshdualboot-update.apk"

    /**
     * Instala o APK baixado via root (pm install).
     * O pm install roda em um script desanexado do processo do app (setsid/nohup),
     * porque o Android mata o processo do app durante a atualizacao. Sem isso, o
     * shell morria no meio do pm install e a instalacao falhava no final.
     * O resultado fica em INSTALL_RESULT e e lido na proxima abertura do app.
     */
    fun installAsRoot(apk: File): Pair<Boolean, String> {
        return try {
            val script = "#!/system/bin/sh\n" +
                "rm -f '$INSTALL_RESULT'\n" +
                "pm install -r -d '$INSTALL_TARGET' > '$INSTALL_RESULT' 2>&1\n" +
                "echo \"EXIT:\$?\" >> '$INSTALL_RESULT'\n" +
                "rm -f '$INSTALL_TARGET' '$INSTALL_SCRIPT'\n"
            val cmd = buildString {
                append("cp -f '${apk.absolutePath}' '$INSTALL_TARGET' || exit 2\n")
                append("chmod 0644 '$INSTALL_TARGET' || exit 3\n")
                append("rm -f '$INSTALL_RESULT'\n")
                append("cat > '$INSTALL_SCRIPT' <<'EOF_UPDATE'\n")
                append(script)
                append("EOF_UPDATE\n")
                append("chmod 0755 '$INSTALL_SCRIPT'\n")
                append("if command -v setsid >/dev/null 2>&1; then\n")
                append("  setsid /system/bin/sh '$INSTALL_SCRIPT' >/dev/null 2>&1 < /dev/null &\n")
                append("else\n")
                append("  nohup /system/bin/sh '$INSTALL_SCRIPT' >/dev/null 2>&1 < /dev/null &\n")
                append("fi\n")
                append("sleep 1\n")
                append("if [ -f '$INSTALL_RESULT' ]; then echo INSTALL_ALREADY_DONE; else echo INSTALL_STARTED; fi\n")
            }
            val result = Shell.cmd(cmd).exec()
            val output = (result.out + result.err).joinToString("\n").trim()
            if (output.contains("INSTALL_STARTED") || output.contains("INSTALL_ALREADY_DONE")) {
                Pair(true, "Instalação iniciada")
            } else {
                Pair(false, output.ifBlank { "Falha ao iniciar a instalação" })
            }
        } catch (e: Throwable) {
            Pair(false, e.message ?: "Falha ao instalar")
        }
    }

    /**
     * Inicia a atualizacao em segundo plano (download + install) em um shell
     * desanexado, para que o app possa ser fechado durante o processo.
     * O resultado fica em INSTALL_RESULT e e lido na proxima abertura.
     */
    fun startBackgroundUpdate(version: String): Pair<Boolean, String> {
        val url = "https://github.com/SysArchX/PhantomBOOT/releases/download/v$version/PhantomBOOT-$version.apk"
        val scriptPath = "/data/local/tmp/phoshdualboot-bg-update.sh"
        return try {
            val script = buildString {
                append("#!/system/bin/sh\n")
                append("rm -f '$INSTALL_TARGET' '$INSTALL_RESULT'\n")
                append("if command -v wget >/dev/null 2>&1; then\n")
                append("  wget -O '$INSTALL_TARGET' '$url' >/data/local/tmp/phoshdualboot-bg-download.log 2>&1\n")
                append("elif command -v curl >/dev/null 2>&1; then\n")
                append("  curl -L -o '$INSTALL_TARGET' '$url' >/data/local/tmp/phoshdualboot-bg-download.log 2>&1\n")
                append("else\n")
                append("  echo 'sem wget/curl para baixar' > '$INSTALL_RESULT'\n")
                append("  exit 1\n")
                append("fi\n")
                append("if [ ! -s '$INSTALL_TARGET' ]; then echo 'falha ao baixar o APK' > '$INSTALL_RESULT'; exit 1; fi\n")
                append("pm install -r -d '$INSTALL_TARGET' > '$INSTALL_RESULT' 2>&1\n")
                append("echo \"EXIT:\$?\" >> '$INSTALL_RESULT'\n")
                append("rm -f '$INSTALL_TARGET' '$scriptPath'\n")
            }
            val cmd = buildString {
                append("cat > '$scriptPath' <<'EOF_BG'\n")
                append(script)
                append("EOF_BG\n")
                append("chmod 0755 '$scriptPath'\n")
                append("nohup /system/bin/sh '$scriptPath' >/dev/null 2>&1 < /dev/null &\n")
                append("sleep 1\n")
                append("echo BG_STARTED\n")
            }
            val result = Shell.cmd(cmd).exec()
            val output = (result.out + result.err).joinToString("\n").trim()
            if (output.contains("BG_STARTED")) Pair(true, "Atualização iniciada em segundo plano. Você pode fechar o app.")
            else Pair(false, output.ifBlank { "Falha ao iniciar a atualização" })
        } catch (e: Throwable) {
            Pair(false, e.message ?: "Falha ao iniciar a atualização")
        }
    }

    /** Resultado do ultimo pm install (texto do pm install + linha EXIT:n), ou null. */
    fun readInstallResult(): String? {
        return try {
            Shell.cmd("cat '$INSTALL_RESULT' 2>/dev/null || true").exec().getOut()
                .joinToString("\n").trim().ifBlank { null }
        } catch (_: Throwable) {
            null
        }
    }

    fun clearInstallResult() {
        try {
            Shell.cmd("rm -f '$INSTALL_RESULT' '$INSTALL_TARGET' 2>/dev/null || true").exec()
        } catch (_: Throwable) {
        }
    }
}
