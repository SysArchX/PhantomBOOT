package com.sysarchx.phoshdualboot

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch
import java.io.File
import java.net.HttpURLConnection
import java.net.URL

data class DownloadProgress(
    val running: Boolean = false,
    val pct: Int = -1,
    val done: Long = 0L,
    val total: Long = 0L,
    val error: String? = null,
    val file: File? = null,
    val installed: Boolean = false,
)

class DownloadService : Service() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private var job: Job? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val url = intent?.getStringExtra(EXTRA_URL) ?: return START_NOT_STICKY
        val version = intent.getStringExtra(EXTRA_VERSION) ?: ""
        startForeground(NOTIF_ID, buildNotification("Baixando atualização…", 0, true))
        job = scope.launch {
            download(url, version)
        }
        return START_NOT_STICKY
    }

    private suspend fun download(url: String, version: String) {
        val out = File(cacheDir, "update-$version.apk")
        var conn: HttpURLConnection? = null
        try {
            _progress.value = DownloadProgress(running = true, pct = 0)
            conn = (URL(url).openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                instanceFollowRedirects = true
                connectTimeout = 10000
                readTimeout = 30000
                setRequestProperty("User-Agent", "PhoshDualBoot")
            }
            if (conn.responseCode !in 200..299) {
                _progress.value = DownloadProgress(running = false, error = "HTTP ${conn.responseCode}")
                stopSelf()
                return
            }
            val total = conn.contentLengthLong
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
                                _progress.value = DownloadProgress(running = true, pct = pct, done = done, total = total)
                                updateNotification("Baixando atualização…", pct, false)
                            }
                        } else {
                            _progress.value = DownloadProgress(running = true, pct = -1, done = done, total = 0)
                        }
                    }
                }
            }
            if (out.length() < 1024 * 1024) {
                out.delete()
                _progress.value = DownloadProgress(running = false, error = "Download incompleto")
                stopSelf()
                return
            }
            _progress.value = DownloadProgress(running = true, pct = 100, done = out.length(), total = out.length(), file = out)
            updateNotification("Instalando…", 100, false)
            // Instala via root
            val (ok, msg) = Updater.installAsRoot(out)
            _progress.value = DownloadProgress(running = false, pct = 100, done = out.length(), total = out.length(), file = out, installed = ok, error = if (ok) null else msg)
            updateNotification(if (ok) "Instalação iniciada" else "Falha: $msg", 100, true)
        } catch (t: Throwable) {
            out.delete()
            _progress.value = DownloadProgress(running = false, error = t.message ?: "Falha no download")
            updateNotification("Falha no download", 0, true)
        } finally {
            try { conn?.disconnect() } catch (_: Throwable) { }
            stopSelf()
        }
    }

    private fun buildNotification(text: String, pct: Int, indeterminate: Boolean): Notification {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val ch = NotificationChannel(CHANNEL_ID, "Download", NotificationManager.IMPORTANCE_LOW)
            nm.createNotificationChannel(ch)
        }
        val builder = NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("PhantomBOOT")
            .setContentText(text)
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setOngoing(true)
        if (indeterminate) {
            builder.setProgress(0, 0, true)
        } else {
            builder.setProgress(100, pct.coerceIn(0, 100), false)
        }
        return builder.build()
    }

    private fun updateNotification(text: String, pct: Int, done: Boolean) {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val n = buildNotification(text, pct, false).apply {
            if (done) flags = flags or Notification.FLAG_AUTO_CANCEL
        }
        nm.notify(NOTIF_ID, n)
    }

    override fun onDestroy() {
        scope.cancel()
        super.onDestroy()
    }

    companion object {
        const val EXTRA_URL = "url"
        const val EXTRA_VERSION = "version"
        private const val CHANNEL_ID = "phoshdualboot_download"
        private const val NOTIF_ID = 4242

        private val _progress = MutableStateFlow(DownloadProgress())
        val progress: StateFlow<DownloadProgress> = _progress

        fun start(context: Context, url: String, version: String) {
            val intent = Intent(context, DownloadService::class.java).apply {
                putExtra(EXTRA_URL, url)
                putExtra(EXTRA_VERSION, version)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }
    }
}
