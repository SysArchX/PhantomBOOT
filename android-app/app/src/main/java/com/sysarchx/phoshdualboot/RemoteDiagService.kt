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
import com.topjohnwu.superuser.Shell
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.net.HttpURLConnection
import java.net.URL

data class RemoteCommand(val id: String, val description: String, val command: String)

class RemoteDiagService : Service() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private var job: Job? = null

    companion object {
        const val CHANNEL_ID = "phosh_remote_diag"
        const val NOTIF_ID = 4242
        const val VPS_URL = "http://163.176.170.31:8080/"
        const val TOKEN = "49ae688e43baec746d5e939d7667bdef"

        @Volatile var pending: RemoteCommand? = null
        @Volatile var lastResult: String? = null
        @Volatile var autoRun: Boolean = false
        @Volatile var executing: Boolean = false

        fun start(context: Context) {
            val i = Intent(context, RemoteDiagService::class.java)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(i)
            } else {
                context.startService(i)
            }
        }

        fun reportResult(id: String, output: String) {
            try {
                val url = URL(VPS_URL.trimEnd('/') + "/remote/result/$id")
                val conn = (url.openConnection() as HttpURLConnection).apply {
                    requestMethod = "POST"
                    connectTimeout = 10000
                    readTimeout = 20000
                    setRequestProperty("X-Upload-Token", TOKEN)
                    doOutput = true
                }
                conn.outputStream.use { it.write(output.toByteArray(Charsets.UTF_8)) }
                conn.responseCode
                conn.disconnect()
            } catch (_: Throwable) {
            }
        }
    }

    override fun onCreate() {
        super.onCreate()
        createChannel()
        try {
            startForeground(NOTIF_ID, buildNotification("Ponte Remota VPS: Ativa", "Aguardando comandos…"))
        } catch (_: Throwable) {
            stopSelf()
            return
        }
        job = scope.launch {
            while (isActive) {
                try {
                    poll()
                } catch (_: Throwable) {
                }
                delay(4000)
            }
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        return START_STICKY
    }

    override fun onDestroy() {
        job?.cancel()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun createChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val ch = NotificationChannel(CHANNEL_ID, "Ponte Remota VPS", NotificationManager.IMPORTANCE_HIGH)
            nm.createNotificationChannel(ch)
        }
    }

    private fun buildNotification(title: String, text: String): Notification {
        val pi = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle(title)
            .setContentText(text)
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setContentIntent(pi)
            .setOngoing(true)
            .build()
    }

    private fun poll() {
        if (pending != null) return
        if (executing) return
        val device = (android.os.Build.MODEL + "_" + android.os.Build.SERIAL).replace(Regex("[^A-Za-z0-9._-]"), "_")
        val url = URL(VPS_URL.trimEnd('/') + "/remote/pending?device=$device")
        val conn = (url.openConnection() as HttpURLConnection).apply {
            requestMethod = "GET"
            connectTimeout = 8000
            readTimeout = 8000
            setRequestProperty("X-Upload-Token", TOKEN)
        }
        val code = conn.responseCode
        if (code !in 200..299) { conn.disconnect(); return }
        val text = conn.inputStream.use { it.readBytes().toString(Charsets.UTF_8) }
        conn.disconnect()
        if (text.isBlank()) return
        val lines = text.split("\n")
        val id = lines.firstOrNull()?.trim().orEmpty().ifBlank { "cmd" }
        val cmd = lines.drop(1).joinToString("\n").trim()
        if (cmd.isBlank()) return
        val rc = RemoteCommand(id, "Comando remoto", cmd)
        if (autoRun) {
            executing = true
            scope.launch {
                val out = withContext(Dispatchers.IO) {
                    try {
                        val r = Shell.cmd(rc.command).exec()
                        (r.out + r.err).joinToString("\n")
                    } catch (e: Throwable) {
                        e.message ?: "erro"
                    }
                }
                reportResult(rc.id, out)
                executing = false
            }
        } else {
            pending = rc
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            nm.notify(NOTIF_ID + 1, buildNotification("Ponte Remota VPS: Comando pendente", rc.description))
        }
    }

    fun sendResult(id: String, output: String) {
        try {
            val url = URL(VPS_URL.trimEnd('/') + "/remote/result/$id")
            val conn = (url.openConnection() as HttpURLConnection).apply {
                requestMethod = "POST"
                connectTimeout = 10000
                readTimeout = 20000
                setRequestProperty("X-Upload-Token", TOKEN)
                doOutput = true
            }
            conn.outputStream.use { it.write(output.toByteArray(Charsets.UTF_8)) }
            conn.responseCode
            conn.disconnect()
        } catch (_: Throwable) {
        }
    }
}