package com.sysarchx.phoshdualboot

import android.content.Context
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * Envia o log do boot para a VPS:
 *  - durante a troca de tela (mesmo com a tela preta, o app continua vivo);
 *  - ao terminar a sessao;
 *  - na proxima abertura do app, se o log final mudou (ex.: reboot forcado).
 */
object LogReporter {
    private const val PREFS = "phosh_remote_log"
    private const val KEY_LAST_HASH = "last_hash"

    @Volatile
    private var running = false

    fun start(context: Context) {
        if (running) return
        running = true
        val app = context.applicationContext
        Thread({
            try {
                val session = SimpleDateFormat("yyyyMMdd-HHmmss", Locale.US).format(Date())
                val prefs = app.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                var seq = 0
                var lastHash = ""
                var report = RootManager.collectReport()
                if (report.isNotBlank()) {
                    RemoteLog.upload("phoshdualboot-$session-start.log", report)
                    lastHash = report.hashCode().toString()
                }

                val startedAt = System.currentTimeMillis()
                val maxDurationMs = 15 * 60 * 1000L
                while (System.currentTimeMillis() - startedAt < maxDurationMs) {
                    Thread.sleep(2000)
                    val alive = RootManager.isSessionActive()
                    report = RootManager.collectReport()
                    val hash = report.hashCode().toString()
                    if (report.isNotBlank() && hash != lastHash) {
                        seq++
                        if (RemoteLog.upload("phoshdualboot-$session-$seq.log", report)) {
                            lastHash = hash
                        }
                    }
                    if (!alive) {
                        if (report.isNotBlank()) {
                            RemoteLog.upload("phoshdualboot-$session-final.log", report)
                            lastHash = hash
                        }
                        prefs.edit().putString(KEY_LAST_HASH, lastHash).apply()
                        break
                    }
                }
            } catch (_: Throwable) {
            } finally {
                running = false
            }
        }, "PhoshLogReporter").apply { isDaemon = true }.start()
    }

    /** Chamado ao abrir o app: envia o ultimo log se ainda nao foi enviado. */
    fun uploadPendingIfChanged(context: Context) {
        val app = context.applicationContext
        Thread({
            try {
                val report = RootManager.collectReport()
                if (report.isBlank()) return@Thread
                val hash = report.hashCode().toString()
                val prefs = app.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                if (prefs.getString(KEY_LAST_HASH, null) == hash) return@Thread
                val ts = SimpleDateFormat("yyyyMMdd-HHmmss", Locale.US).format(Date())
                if (RemoteLog.upload("phoshdualboot-startup-$ts.log", report)) {
                    prefs.edit().putString(KEY_LAST_HASH, hash).apply()
                }
            } catch (_: Throwable) {
            }
        }, "PhoshLogPending").apply { isDaemon = true }.start()
    }
}
