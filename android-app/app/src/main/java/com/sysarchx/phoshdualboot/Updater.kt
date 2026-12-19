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

/** Consulta a ultima release no GitHub, baixa o APK e instala com root. */
object Updater {
    private const val API = "https://api.github.com/repos/SysArchX/PhoshDualBoot/releases/latest"

    fun currentVersion(context: Context): String {
        return try {
            context.packageManager.getPackageInfo(context.packageName, 0).versionName ?: "0"
        } catch (_: Throwable) {
            "0"
        }
    }

    /** Retorna a atualizacao disponivel, ou null se ja esta na ultima versao. */
    fun check(context: Context): UpdateInfo? {
        var conn: HttpURLConnection? = null
        return try {
            conn = (URL(API).openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = 8000
                readTimeout = 12000
                setRequestProperty("User-Agent", "PhoshDualBoot")
                setRequestProperty("Accept", "application/vnd.github+json")
            }
            if (conn.responseCode !in 200..299) return null
            val json = JSONObject(conn.inputStream.use { it.readBytes().toString(Charsets.UTF_8) })
            val version = json.optString("tag_name").trim().removePrefix("v").removePrefix("V")
            if (version.isBlank()) return null
            if (!isNewer(version, currentVersion(context))) return null
            val assets = json.optJSONArray("assets") ?: return null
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
            val url = apkUrl ?: return null
            if (url.isBlank()) return null
            UpdateInfo(version, url, size, json.optString("body"))
        } catch (_: Throwable) {
            null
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

    /** Baixa o APK para o cache do app. onProgress recebe 0..100 (ou -1). */
    fun download(context: Context, info: UpdateInfo, onProgress: (Int) -> Unit): File? {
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
                                onProgress(pct)
                            }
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

    /** Instala o APK baixado via root (pm install). Retorna (ok, mensagem). */
    fun installAsRoot(apk: File): Pair<Boolean, String> {
        return try {
            val target = "/data/local/tmp/phoshdualboot-update.apk"
            val cmd = buildString {
                append("cp -f '${apk.absolutePath}' '$target' || exit 2\n")
                append("chmod 0644 '$target'\n")
                append("pm install -r -d '$target' 2>&1\n")
            }
            val result = Shell.cmd(cmd).exec()
            val output = (result.out + result.err).joinToString("\n").trim()
            val ok = output.contains("Success", ignoreCase = true)
            Pair(ok, output.ifBlank { if (ok) "Sucesso" else "Sem resposta do instalador" })
        } catch (e: Throwable) {
            Pair(false, e.message ?: "Falha ao instalar")
        }
    }
}
