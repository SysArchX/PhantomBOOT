package com.sysarchx.phoshdualboot

import java.net.HttpURLConnection
import java.net.URL

/**
 * Envia logs do aparelho para a VPS. O servidor da VPS aceita POST/PUT e
 * grava o corpo em uploads/<timestamp>-<X-Filename>.
 */
object RemoteLog {
    const val URL = "http://163.176.170.31:8080/"
    private const val TOKEN = "49ae688e43baec746d5e939d7667bdef"

    fun upload(remoteName: String, content: String): Boolean {
        if (content.isBlank()) return false
        var conn: HttpURLConnection? = null
        return try {
            val body = content.toByteArray(Charsets.UTF_8)
            conn = (URL(URL).openConnection() as HttpURLConnection).apply {
                requestMethod = "POST"
                doOutput = true
                connectTimeout = 5000
                readTimeout = 12000
                setRequestProperty("X-Upload-Token", TOKEN)
                setRequestProperty("X-Filename", remoteName)
                setRequestProperty("Content-Type", "text/plain; charset=utf-8")
                setFixedLengthStreamingMode(body.size)
            }
            conn.outputStream.use { it.write(body) }
            val code = conn.responseCode
            try {
                conn.inputStream?.close()
            } catch (_: Throwable) {
            }
            code in 200..299
        } catch (_: Throwable) {
            false
        } finally {
            try {
                conn?.disconnect()
            } catch (_: Throwable) {
            }
        }
    }
}
