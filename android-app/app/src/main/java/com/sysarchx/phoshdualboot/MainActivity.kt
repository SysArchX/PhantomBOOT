package com.sysarchx.phoshdualboot

import android.net.Uri
import android.os.Bundle
import android.provider.OpenableColumns
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.fadeOut
import androidx.compose.animation.core.tween
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.VolumeUp
import androidx.compose.material.icons.rounded.Android
import androidx.compose.material.icons.rounded.ContentCopy
import androidx.compose.material.icons.rounded.Error
import androidx.compose.material.icons.rounded.Memory
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.SdStorage
import androidx.compose.material.icons.rounded.Storage
import androidx.compose.material.icons.rounded.Terminal
import androidx.compose.material.icons.rounded.Update
import androidx.compose.material.icons.rounded.Visibility
import androidx.compose.material.icons.rounded.Wifi
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Checkbox
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.setValue
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.sysarchx.phoshdualboot.ui.PhantomBootTheme
import com.sysarchx.phoshdualboot.ui.StatusGreen
import com.sysarchx.phoshdualboot.ui.StatusRed
import com.topjohnwu.superuser.Shell
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.Locale

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent { PhantomBootTheme { PhoshApp() } }
    }
}

private enum class Phase { CHECKING, READY, LAUNCHING, LAUNCHED, IMPORTING }

@Composable
private fun PhoshApp() {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()

    var phase by remember { mutableStateOf(Phase.CHECKING) }
    var selectedEnv by remember { mutableStateOf("phosh") }
    var status by remember { mutableStateOf(DeviceStatus()) }
    var showConfirm by remember { mutableStateOf(false) }
    var showLog by remember { mutableStateOf(false) }
    var logText by remember { mutableStateOf("") }
    var launchError by remember { mutableStateOf<String?>(null) }
    var launchLog by remember { mutableStateOf("") }
    var updateResultMsg by remember { mutableStateOf<String?>(null) }
    var remoteCmd by remember { mutableStateOf<RemoteCommand?>(null) }
    var remoteRunning by remember { mutableStateOf(false) }
    var remoteResult by remember { mutableStateOf<String?>(null) }
    var remoteAutoRun by remember { mutableStateOf(true) }

    fun runRemote(rc: RemoteCommand) {
        remoteRunning = true
        scope.launch {
            val out = withContext(Dispatchers.IO) {
                try {
                    val r = Shell.cmd(rc.command).exec()
                    (r.out + r.err).joinToString("\n")
                } catch (e: Throwable) {
                    e.message ?: "erro"
                }
            }
            RemoteDiagService.reportResult(rc.id, out)
            RemoteDiagService.pending = null
            remoteResult = out
            remoteCmd = null
            remoteRunning = false
        }
    }

    var showInstallPkg by remember { mutableStateOf(false) }
    var installPkgStage by remember { mutableStateOf("") }
    var installPkgProgress by remember { mutableStateOf(-1f) }
    var installPkgError by remember { mutableStateOf<String?>(null) }
    var showInstallTools by remember { mutableStateOf(false) }
    var installToolsStage by remember { mutableStateOf("") }
    var installToolsProgress by remember { mutableStateOf(-1f) }
    var installToolsError by remember { mutableStateOf<String?>(null) }
    var showToolsPicker by remember { mutableStateOf(false) }
    var selectedTools by remember { mutableStateOf(setOf<String>()) }
    var toolsQuery by remember { mutableStateOf("") }
    var toolsResults by remember { mutableStateOf<List<String>>(emptyList()) }
    var toolsSearching by remember { mutableStateOf(false) }
    var showImport by remember { mutableStateOf(false) }
    var showWifi by remember { mutableStateOf(false) }
    var wifiSsid by remember { mutableStateOf("") }
    var wifiPassword by remember { mutableStateOf("") }
    var wifiMsg by remember { mutableStateOf<String?>(null) }
    var wifiImporting by remember { mutableStateOf(false) }
    var selectedUri by remember { mutableStateOf<Uri?>(null) }
    var selectedName by remember { mutableStateOf<String?>(null) }
    var selectedSize by remember { mutableStateOf<Long?>(null) }
    var allocatedGb by remember { mutableStateOf(16) }
    var importing by remember { mutableStateOf(false) }
    var importStage by remember { mutableStateOf("") }
    var importProgress by remember { mutableStateOf(-1f) }
    var importError by remember { mutableStateOf<String?>(null) }
    var importSuccess by remember { mutableStateOf<String?>(null) }

    val version = remember { Updater.currentVersion(context) }
    var updateInfo by remember { mutableStateOf<UpdateInfo?>(null) }
    var updateChecked by remember { mutableStateOf(false) }
    var updateChecking by remember { mutableStateOf(false) }
    var showUpdate by remember { mutableStateOf(false) }
    var updateProgress by remember { mutableStateOf(-1) }
    var updateDoneBytes by remember { mutableStateOf(0L) }
    var updateTotalBytes by remember { mutableStateOf(0L) }
    var updateBusy by remember { mutableStateOf(false) }
    var updateDone by remember { mutableStateOf<String?>(null) }
    val downloadProgress by DownloadService.progress.collectAsState()
    var consoleMode by remember { mutableStateOf(false) }
    var consoleLines by remember { mutableStateOf<List<String>>(emptyList()) }
    var splash by remember { mutableStateOf(true) }
    val view = LocalView.current

    val refresh = rememberStatusRefresh(context, phase, importing, { status = it }, { phase = it })

    fun checkUpdate(openIfFound: Boolean) {
        if (updateChecking) return
        updateChecking = true
        scope.launch {
            val result = withContext(Dispatchers.IO) { Updater.check(context) }
            updateChecked = true
            updateChecking = false
            when (result) {
                is UpdateCheckResult.Available -> {
                    updateInfo = result.info
                    if (openIfFound) {
                        updateDone = null
                        updateProgress = -1
                        showUpdate = true
                    }
                }
                UpdateCheckResult.UpToDate -> {
                    updateInfo = null
                    if (openIfFound) {
                        withContext(Dispatchers.Main) {
                            android.widget.Toast.makeText(context, "Já está na última versão (v$version).", android.widget.Toast.LENGTH_SHORT).show()
                        }
                    }
                }
                UpdateCheckResult.NoNetwork -> {
                    updateInfo = null
                    if (openIfFound) {
                        withContext(Dispatchers.Main) {
                            android.widget.Toast.makeText(context, "Sem conexão para verificar atualização.", android.widget.Toast.LENGTH_SHORT).show()
                        }
                    }
                }
            }
        }
    }

    fun runUpdate() {
        val info = updateInfo ?: return
        updateBusy = true
        updateDone = null
        updateProgress = 0
        updateDoneBytes = 0L
        updateTotalBytes = info.size
        DownloadService.start(context, info.apkUrl, info.version)
    }

    LaunchedEffect(downloadProgress) {
        val dp = downloadProgress
        if (dp.running) {
            updateBusy = true
            if (dp.pct in 0..100) updateProgress = dp.pct
            updateDoneBytes = dp.done
            if (dp.total > 0) updateTotalBytes = dp.total
        } else {
            if (updateBusy) {
                updateBusy = false
                if (dp.error != null) {
                    updateDone = "Falha: ${dp.error}"
                } else if (dp.installed) {
                    updateDone = "Instalação iniciada"
                }
            }
        }
    }

    LaunchedEffect(Unit) {
        try { RemoteDiagService.start(context) } catch (_: Throwable) { }
        refresh(true)
        val installResult = withContext(Dispatchers.IO) { Updater.readInstallResult() }
        if (installResult != null) {
            withContext(Dispatchers.IO) { Updater.clearInstallResult() }
            if (installResult.contains("Success", ignoreCase = true)) {
                updateResultMsg = "Atualização instalada com sucesso."
            } else {
                launchError = "A atualização anterior falhou: " + installResult.take(400)
            }
        }
        withContext(Dispatchers.IO) { LogReporter.uploadPendingIfChanged(context) }
        checkUpdate(true)
    }

    LaunchedEffect(Unit) { delay(1500); splash = false }

    LaunchedEffect(Unit) {
        while (true) {
            val p = RemoteDiagService.pending
            if (p != null && remoteCmd == null && !remoteRunning) {
                if (remoteAutoRun) {
                    runRemote(p)
                } else {
                    remoteCmd = p
                }
            }
            delay(1000)
        }
    }

    // Tela cheia de log do boot: fica na tela enquanto o script prepara a sessão.
    LaunchedEffect(consoleMode, phase) {
        if (!consoleMode) return@LaunchedEffect
        var seenAlive = false
        val started = System.currentTimeMillis()
        try {
            while (consoleMode) {
                val lines = withContext(Dispatchers.IO) { RootManager.readLogTail(200) }
                val alive = withContext(Dispatchers.IO) { RootManager.isSessionActive() }
                consoleLines = lines
                if (alive) seenAlive = true
                if ((seenAlive && !alive) || (!seenAlive && !alive && System.currentTimeMillis() - started > 15000)) {
                    consoleMode = false
                    phase = Phase.READY
                    refresh(true)
                    break
                }
                delay(250)
            }
        } catch (_: Throwable) {
        }
    }

    // Esconde as barras do sistema durante a tela cheia de log.
    LaunchedEffect(consoleMode) {
        val window = (view.context as? android.app.Activity)?.window ?: return@LaunchedEffect
        val controller = WindowCompat.getInsetsController(window, view)
        if (consoleMode) {
            controller.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            controller.hide(WindowInsetsCompat.Type.systemBars())
        } else {
            controller.show(WindowInsetsCompat.Type.systemBars())
        }
    }

    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) {
            selectedUri = uri
            selectedName = queryDisplayName(context, uri)
            selectedSize = querySize(context, uri)
            val baseGb = ((selectedSize ?: 0L) + (1024L * 1024 * 1024 - 1)) / (1024L * 1024 * 1024)
            allocatedGb = maxOf(8, ((baseGb.toInt().coerceAtLeast(1) + 7) / 8 * 8)).coerceAtMost(128)
            importError = null
            importSuccess = null
            showImport = true
        }
    }

    fun runImport() {
        val uri = selectedUri ?: return
        val name = selectedName
        importing = true
        phase = Phase.IMPORTING
        importError = null
        importSuccess = null
        importProgress = -1f
        importStage = "Preparando…"
        scope.launch {
            val (ok, msg) = withContext(Dispatchers.IO) {
                RootManager.importImage(
                    context = context,
                    sourceUri = uri,
                    allocatedBytes = allocatedGb.toLong() * 1024L * 1024L * 1024L,
                ) { stage, progress ->
                    scope.launch(Dispatchers.Main) {
                        importStage = stage
                        importProgress = progress
                    }
                }
            }
            importing = false
            if (ok) {
                importProgress = 1f
                importStage = "Concluído"
                importSuccess = msg
                importError = null
            } else {
                importProgress = -1f
                importStage = "Falha"
                importError = msg
            }
            refresh(true)
        }
    }

    Box(modifier = Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background)) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .safeDrawingPadding()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp, vertical = 8.dp),
            horizontalAlignment = Alignment.Start,
            verticalArrangement = Arrangement.Top,
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Column {
                    Text(
                        "PhantomBOOT",
                        style = MaterialTheme.typography.headlineLarge,
                        color = MaterialTheme.colorScheme.onBackground,
                    )
                    Spacer(Modifier.height(2.dp))
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Box(Modifier.size(8.dp).clip(CircleShape).background(if (status.rootGranted) StatusGreen else StatusRed))
                        Spacer(Modifier.width(6.dp))
                        Text(
                            "v$version  ·  KernelSU  ·  Scripts: ${status.scriptVersion ?: "?"}",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                }
                FilledTonalIconButton(onClick = { refresh(true); checkUpdate(true) }, enabled = phase != Phase.CHECKING && !importing) {
                    Icon(Icons.Rounded.Refresh, contentDescription = "Atualizar")
                }
            }

            Spacer(Modifier.height(6.dp))
            StatusCard(status = status, phase = phase)



            if (phase == Phase.CHECKING) {
                Spacer(Modifier.height(4.dp))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    CircularProgressIndicator(modifier = Modifier.size(16.dp), strokeWidth = 2.dp, color = MaterialTheme.colorScheme.primary)
                    Spacer(Modifier.width(8.dp))
                    Text("Verificando…", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 13.sp)
                }
            }

            AnimatedVisibility(visible = launchError != null) {
                Spacer(Modifier.height(4.dp))
                BannerCard(Icons.Rounded.Error, "Atenção", launchError ?: "", MaterialTheme.colorScheme.errorContainer, MaterialTheme.colorScheme.onErrorContainer)
            }

            AnimatedVisibility(visible = phase == Phase.LAUNCHING) {
                Spacer(Modifier.height(4.dp))
                Surface(
                    modifier = Modifier.fillMaxWidth().animateContentSize(),
                    shape = RoundedCornerShape(16.dp),
                    color = MaterialTheme.colorScheme.surfaceVariant,
                    border = BorderStroke(1.dp, MaterialTheme.colorScheme.outline),
                ) {
                    Column(modifier = Modifier.padding(12.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            CircularProgressIndicator(modifier = Modifier.size(16.dp), strokeWidth = 2.dp, color = MaterialTheme.colorScheme.primary)
                            Spacer(Modifier.width(8.dp))
                            Text("Iniciando sessão…", fontWeight = FontWeight.Medium, color = MaterialTheme.colorScheme.onSurface, fontSize = 14.sp)
                        }
                        if (launchLog.isNotBlank()) {
                            Spacer(Modifier.height(4.dp))
                            Text(launchLog.takeLast(400), fontFamily = FontFamily.Monospace, fontSize = 10.sp, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 4, overflow = TextOverflow.Ellipsis)
                        }
                    }
                }
            }

            Spacer(Modifier.height(12.dp))

            Button(
                onClick = { showConfirm = true },
                enabled = status.ready && phase == Phase.READY && !importing,
                modifier = Modifier.fillMaxWidth().height(56.dp),
                shape = RoundedCornerShape(20.dp),
                colors = ButtonDefaults.buttonColors(
                    containerColor = MaterialTheme.colorScheme.primary,
                    contentColor = MaterialTheme.colorScheme.onPrimary,
                    disabledContainerColor = MaterialTheme.colorScheme.surfaceVariant,
                    disabledContentColor = MaterialTheme.colorScheme.onSurfaceVariant,
                ),
                elevation = ButtonDefaults.buttonElevation(defaultElevation = 2.dp),
            ) {
                Icon(Icons.Rounded.PlayArrow, contentDescription = null, modifier = Modifier.size(22.dp))
                Spacer(Modifier.width(8.dp))
                Text("Iniciar Debian Phosh", fontWeight = FontWeight.Bold, fontSize = 16.sp, textAlign = TextAlign.Center, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }

            Spacer(Modifier.height(16.dp))
            Text("Ações", style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.onBackground, fontWeight = FontWeight.SemiBold)
            Spacer(Modifier.height(8.dp))
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.fillMaxWidth()) {
                    ActionCard(
                        modifier = Modifier.weight(1f),
                        icon = Icons.Rounded.Wifi,
                        title = "Wi-Fi",
                        subtitle = "Redes salvas",
                        enabled = phase == Phase.READY && !importing,
                        onClick = {
                            wifiSsid = ""
                            wifiPassword = ""
                            wifiMsg = null
                            showWifi = true
                        },
                    )
                    ActionCard(
                        modifier = Modifier.weight(1f),
                        icon = Icons.Rounded.SdStorage,
                        title = "Importar",
                        subtitle = "Imagem Linux",
                        enabled = phase == Phase.READY && !importing,
                        onClick = { picker.launch(arrayOf("application/octet-stream", "application/zstd", "*/*")) },
                    )
                }
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.fillMaxWidth()) {
                    ActionCard(
                        modifier = Modifier.weight(1f),
                        icon = Icons.Rounded.Terminal,
                        title = "Logs",
                        subtitle = "Copiar relatório",
                        enabled = phase != Phase.LAUNCHING,
                        onClick = {
                            scope.launch {
                                val report = withContext(Dispatchers.IO) { RootManager.collectReport() }
                                val cm = context.getSystemService(android.content.Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager
                                cm.setPrimaryClip(android.content.ClipData.newPlainText("PhantomBOOT log", report))
                                android.widget.Toast.makeText(context, "Log copiado", android.widget.Toast.LENGTH_SHORT).show()
                            }
                        },
                    )
                    ActionCard(
                        modifier = Modifier.weight(1f),
                        icon = Icons.Rounded.Refresh,
                        title = "Scripts",
                        subtitle = "Atualizar",
                        enabled = phase == Phase.READY,
                        onClick = {
                            scope.launch {
                                val r = withContext(Dispatchers.IO) { RootManager.installScriptsLatest(context) }
                                android.widget.Toast.makeText(context, if (r.first) "Scripts atualizados" else (r.second ?: "Falha"), android.widget.Toast.LENGTH_SHORT).show()
                                if (r.first) {
                                    withContext(Dispatchers.IO) { refresh(false) }
                                }
                            }
                        },
                    )
                }
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.fillMaxWidth()) {
                    ActionCard(
                        modifier = Modifier.weight(1f),
                        icon = Icons.Rounded.Terminal,
                        title = "Ferramentas",
                        subtitle = "Pacotes Debian",
                        enabled = phase == Phase.READY && !importing,
                        onClick = {
                            toolsQuery = ""
                            toolsResults = emptyList()
                            toolsSearching = true
                            showToolsPicker = true
                            scope.launch {
                                val res = withContext(Dispatchers.IO) { RootManager.searchPackages(context, "") }
                                toolsResults = res
                                toolsSearching = false
                            }
                        },
                    )
                    ActionCard(
                        modifier = Modifier.weight(1f),
                        icon = Icons.Rounded.Update,
                        title = "Atualizar",
                        subtitle = "App",
                        enabled = true,
                        onClick = { checkUpdate(true) },
                    )
                }
            }


        }

        if (showConfirm) {
            AlertDialog(
                onDismissRequest = { if (phase != Phase.LAUNCHING) showConfirm = false },
                containerColor = MaterialTheme.colorScheme.surfaceVariant,
                shape = RoundedCornerShape(28.dp),
                title = { Text("Iniciar Dual-Boot?", fontWeight = FontWeight.SemiBold) },
                text = {
                    Text(
                        "A interface da One UI será interrompida para liberar o acesso direto ao display (DRM/KMS). " +
                            "O dispositivo mudará para o Debian Phosh.\n\n" +
                            "Para voltar ao Android, segure Volume + e Volume − por 5 segundos.\n\n" +
                            "Salve o que estiver aberto antes de continuar.",
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        lineHeight = 20.sp,
                    )
                },
                confirmButton = {
                    Button(
                        onClick = {
                            showConfirm = false
                            launchError = null
                            launchLog = ""
                            consoleLines = emptyList()
                            scope.launch {
                                val binaryOk = withContext(Dispatchers.IO) { RootManager.checkEnvironmentBinary(selectedEnv) }
                                if (!binaryOk) {
                                    showInstallPkg = true
                                    installPkgStage = "Preparando…"
                                    installPkgProgress = -1f
                                    installPkgError = null
                                    val (ok, msg) = withContext(Dispatchers.IO) {
                                        RootManager.installEnvironmentPackages(context, selectedEnv) { stage, progress ->
                                            scope.launch(Dispatchers.Main) {
                                                installPkgStage = stage
                                                installPkgProgress = progress
                                            }
                                        }
                                    }
                                    if (!ok) {
                                        installPkgError = msg
                                        return@launch
                                    }
                                    showInstallPkg = false
                                }
                                consoleMode = true
                                phase = Phase.LAUNCHING
                                LogReporter.start(context)
                                val (ok, msg) = withContext(Dispatchers.IO) {
                                    val result = RootManager.launchDualBoot(context, selectedEnv)
                                    Thread.sleep(1200)
                                    result
                                }
                                if (!ok) consoleMode = false
                                launchLog = withContext(Dispatchers.IO) {
                                    RootManager.readLogTail(120).joinToString("\n")
                                }
                                if (!ok) {
                                    launchError = msg
                                    refresh(true)
                                } else {
                                    val alive = withContext(Dispatchers.IO) { RootManager.isLaunchAlive() }
                                    phase = Phase.LAUNCHED
                                }
                            }
                        },
                        enabled = phase != Phase.LAUNCHING,
                        shape = RoundedCornerShape(20.dp),
                    ) { Text("Iniciar") }
                },
                dismissButton = {
                    TextButton(onClick = { showConfirm = false }, enabled = phase != Phase.LAUNCHING) { Text("Cancelar") }
                },
            )
        }

        if (showLog) {
            AlertDialog(
                onDismissRequest = { showLog = false },
                containerColor = MaterialTheme.colorScheme.surfaceVariant,
                shape = RoundedCornerShape(28.dp),
                title = { Text("Log do boot", fontWeight = FontWeight.SemiBold) },
                text = {
                    Box(modifier = Modifier.heightIn(max = 360.dp).verticalScroll(rememberScrollState())) {
                        Text(
                            logText.ifBlank { "(log vazio)" },
                            fontFamily = FontFamily.Monospace,
                            fontSize = 11.sp,
                            lineHeight = 15.sp,
                            color = MaterialTheme.colorScheme.onSurface,
                        )
                    }
                },
                confirmButton = { TextButton(onClick = { showLog = false }) { Text("Fechar") } },
            )
        }

        if (showUpdate) {
            val info = updateInfo
            AlertDialog(
                onDismissRequest = { if (!updateBusy) showUpdate = false },
                containerColor = MaterialTheme.colorScheme.surfaceVariant,
                shape = RoundedCornerShape(28.dp),
                title = { Text(if (info != null) "Atualizar para v${info.version}" else "Atualização", fontWeight = FontWeight.SemiBold) },
                text = {
                    Column {
                        Text("Versão atual: $version", fontSize = 13.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        if (info != null && info.notes.isNotBlank()) {
                            Spacer(Modifier.height(4.dp))
                            Box(modifier = Modifier.heightIn(max = 180.dp).verticalScroll(rememberScrollState())) {
                                Text(info.notes.take(1500), fontSize = 12.sp, lineHeight = 17.sp, color = MaterialTheme.colorScheme.onSurface)
                            }
                        }
                        if (info != null && info.size > 0) {
                            Spacer(Modifier.height(4.dp))
                            Text("Tamanho: ${formatBytes(info.size)}", fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                        if (updateBusy) {
                            Spacer(Modifier.height(14.dp))
                            LinearProgressIndicator(
                                progress = { if (updateProgress in 0..100) updateProgress / 100f else 0f },
                                modifier = Modifier.fillMaxWidth(),
                            )
                            Spacer(Modifier.height(6.dp))
                            val baixado = formatBytes(updateDoneBytes)
                            val total = if (updateTotalBytes > 0) formatBytes(updateTotalBytes) else "?"
                            val faltam = if (updateTotalBytes > 0) formatBytes((updateTotalBytes - updateDoneBytes).coerceAtLeast(0L)) else "?"
                            Text(
                                if (updateProgress >= 100) "Instalando…" else "Baixando… ${updateProgress.coerceAtLeast(0)}% · $baixado de $total · faltam $faltam",
                                fontSize = 12.sp,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                        updateDone?.let {
                            Spacer(Modifier.height(6.dp))
                            Text(
                                it,
                                fontSize = 13.sp,
                                lineHeight = 18.sp,
                                color = if (it.startsWith("Falha")) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.primary,
                            )
                        }
                    }
                },
                confirmButton = {
                    if (updateDone == null) {
                        Button(onClick = { runUpdate() }, enabled = info != null && !updateBusy, shape = RoundedCornerShape(20.dp)) {
                            Text(if (updateBusy) "Atualizando…" else "Baixar e instalar")
                        }
                    } else {
                        TextButton(onClick = { showUpdate = false }) { Text("Fechar") }
                    }
                },
                dismissButton = {
                    if (!updateBusy) TextButton(onClick = { showUpdate = false }) { Text("Depois") }
                },
            )
        }

        if (showWifi) {
            WifiDialog(
                ssid = wifiSsid,
                onSsidChange = { wifiSsid = it },
                password = wifiPassword,
                onPasswordChange = { wifiPassword = it },
                importing = wifiImporting,
                message = wifiMsg,
                onSave = {
                    scope.launch {
                        val (ok, msg) = withContext(Dispatchers.IO) {
                            RootManager.saveWifiNetwork(wifiSsid.trim(), wifiPassword)
                        }
                        wifiMsg = if (ok) "Rede salva: ${wifiSsid.trim()}" else msg
                        if (ok) {
                            wifiSsid = ""
                            wifiPassword = ""
                        }
                    }
                },
                onImport = {
                    wifiImporting = true
                    wifiMsg = null
                    scope.launch {
                        val (ok, msg) = withContext(Dispatchers.IO) {
                            RootManager.importAndroidWifiNetworks()
                        }
                        wifiImporting = false
                        wifiMsg = if (ok) msg else msg
                    }
                },
                onClear = {
                    scope.launch {
                        val (ok, msg) = withContext(Dispatchers.IO) {
                            RootManager.clearWifiNetworks()
                        }
                        wifiMsg = if (ok) "Redes limpas." else msg
                    }
                },
                onDismiss = {
                    if (!wifiImporting) {
                        showWifi = false
                        wifiMsg = null
                    }
                },
            )
        }

        if (showImport) {
            ImportDialog(
                selectedName = selectedName,
                selectedSize = selectedSize,
                allocatedGb = allocatedGb,
                onAllocatedChange = { allocatedGb = it },
                freeBytes = status.freeDataBytes,
                importing = importing,
                stage = importStage,
                progress = importProgress,
                error = importError,
                success = importSuccess,
                onPickAnother = { picker.launch(arrayOf("application/octet-stream", "application/zstd", "*/*")) },
                onInstall = { runImport() },
                onDismiss = {
                    if (!importing) {
                        showImport = false
                        importError = null
                        importSuccess = null
                    }
                },
            )
        }

        remoteCmd?.let { rc ->
            AlertDialog(
                onDismissRequest = { if (!remoteRunning) { RemoteDiagService.pending = null; remoteCmd = null } },
                containerColor = MaterialTheme.colorScheme.surfaceVariant,
                shape = RoundedCornerShape(28.dp),
                title = { Text("Conexão remota da VPS", fontWeight = FontWeight.SemiBold) },
                text = {
                    Column {
                        Text("Conexão remota da sua VPS solicitada. Confirmar?", fontSize = 14.sp, fontWeight = FontWeight.Medium)
                        Spacer(Modifier.height(4.dp))
                        Text(rc.description, fontSize = 13.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        Spacer(Modifier.height(4.dp))
                        Box(modifier = Modifier.heightIn(max = 180.dp).verticalScroll(rememberScrollState())) {
                            Text(rc.command, fontFamily = FontFamily.Monospace, fontSize = 11.sp, color = MaterialTheme.colorScheme.onSurface)
                        }
                        remoteResult?.let {
                            Spacer(Modifier.height(4.dp))
                            Text(it.take(500), fontSize = 12.sp, color = MaterialTheme.colorScheme.primary)
                        }
                    }
                },
                confirmButton = {
                    Button(onClick = {
                        remoteAutoRun = true
                        RemoteDiagService.autoRun = true
                        runRemote(rc)
                    }, enabled = !remoteRunning, shape = RoundedCornerShape(20.dp)) {
                        Text(if (remoteRunning) "Executando…" else "Confirmar e Executar (Root)")
                    }
                },
                dismissButton = {
                    TextButton(onClick = { RemoteDiagService.pending = null; remoteCmd = null }, enabled = !remoteRunning) { Text("Recusar") }
                },
            )
        }

        if (showToolsPicker) {
            AlertDialog(
                onDismissRequest = { showToolsPicker = false },
                containerColor = MaterialTheme.colorScheme.surfaceVariant,
                shape = RoundedCornerShape(28.dp),
                title = { Text("Escolha as ferramentas", fontWeight = FontWeight.SemiBold) },
                text = {
                    Column {
                        OutlinedTextField(
                            value = toolsQuery,
                            onValueChange = { q ->
                                toolsQuery = q
                                toolsSearching = true
                                scope.launch {
                                    kotlinx.coroutines.delay(400)
                                    if (toolsQuery == q) {
                                        val res = withContext(Dispatchers.IO) { RootManager.searchPackages(context, q) }
                                        toolsResults = res
                                        toolsSearching = false
                                    }
                                }
                            },
                            label = { Text("Pesquisar pacote") },
                            singleLine = true,
                            modifier = Modifier.fillMaxWidth(),
                        )
                        Spacer(Modifier.height(6.dp))
                        if (toolsSearching) {
                            LinearProgressIndicator(modifier = Modifier.fillMaxWidth())
                        }
                        Column(Modifier.heightIn(max = 260.dp).verticalScroll(rememberScrollState())) {
                            toolsResults.forEach { line ->
                                val name = line.substringBefore(" - ").trim().ifEmpty { line.substringBefore(' ').trim() }
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    Checkbox(checked = name in selectedTools, onCheckedChange = { checked ->
                                        selectedTools = if (checked) selectedTools + name else selectedTools - name
                                    })
                                    Text(line, fontSize = 12.sp)
                                }
                            }
                        }
                        if (selectedTools.isNotEmpty()) {
                            Spacer(Modifier.height(4.dp))
                            Text("Selecionados: ${selectedTools.size}", fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                        }
                    }
                },
                confirmButton = {
                    Button(onClick = {
                        showToolsPicker = false
                        val chosen = selectedTools.toList()
                        showInstallTools = true
                        installToolsStage = "Preparando…"
                        installToolsProgress = -1f
                        installToolsError = null
                        scope.launch {
                            val (ok, msg) = withContext(Dispatchers.IO) {
                                RootManager.installTools(context, chosen) { stage, progress ->
                                    scope.launch(Dispatchers.Main) {
                                        installToolsStage = stage
                                        installToolsProgress = progress
                                    }
                                }
                            }
                            if (!ok) installToolsError = msg
                            else {
                                installToolsStage = "Concluído"
                                installToolsProgress = 1f
                            }
                        }
                    }) { Text("Instalar") }
                },
                dismissButton = { TextButton(onClick = { showToolsPicker = false }) { Text("Cancelar") } },
            )
        }

        if (showInstallTools) {
            AlertDialog(
                onDismissRequest = { if (installToolsError != null || installToolsProgress >= 1f) showInstallTools = false },
                containerColor = MaterialTheme.colorScheme.surfaceVariant,
                shape = RoundedCornerShape(28.dp),
                title = { Text("Instalando ferramentas…", fontWeight = FontWeight.SemiBold) },
                text = {
                    Column {
                        Text(installToolsStage.ifBlank { "Processando…" }, fontSize = 13.sp)
                        Spacer(Modifier.height(4.dp))
                        if (installToolsProgress in 0f..1f) {
                            LinearProgressIndicator(progress = { installToolsProgress }, modifier = Modifier.fillMaxWidth())
                        } else {
                            LinearProgressIndicator(modifier = Modifier.fillMaxWidth())
                        }
                        installToolsError?.let {
                            Spacer(Modifier.height(4.dp))
                            Text(it, fontSize = 12.sp, color = MaterialTheme.colorScheme.error)
                        }
                    }
                },
                confirmButton = {
                    if (installToolsError != null || installToolsProgress >= 1f) TextButton(onClick = { showInstallTools = false }) { Text("Fechar") }
                },
            )
        }

        if (showInstallPkg) {
            AlertDialog(
                onDismissRequest = { if (installPkgError != null) showInstallPkg = false },
                containerColor = MaterialTheme.colorScheme.surfaceVariant,
                shape = RoundedCornerShape(28.dp),
                title = { Text("Instalando pacotes…", fontWeight = FontWeight.SemiBold) },
                text = {
                    Column {
                        Text(installPkgStage.ifBlank { "Processando…" }, fontSize = 13.sp)
                        Spacer(Modifier.height(4.dp))
                        if (installPkgProgress in 0f..1f) {
                            LinearProgressIndicator(progress = { installPkgProgress }, modifier = Modifier.fillMaxWidth())
                        } else {
                            LinearProgressIndicator(modifier = Modifier.fillMaxWidth())
                        }
                        installPkgError?.let {
                            Spacer(Modifier.height(4.dp))
                            Text(it, fontSize = 12.sp, color = MaterialTheme.colorScheme.error)
                        }
                    }
                },
                confirmButton = {
                    if (installPkgError != null) TextButton(onClick = { showInstallPkg = false }) { Text("Fechar") }
                },
            )
        }

        if (consoleMode) {
            BootConsole(lines = consoleLines)
        }

        AnimatedVisibility(visible = splash, exit = fadeOut(animationSpec = tween(500))) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .background(MaterialTheme.colorScheme.background),
                contentAlignment = Alignment.Center,
            ) {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(
                        "PhantomBOOT",
                        style = MaterialTheme.typography.headlineLarge.copy(fontWeight = FontWeight.Bold, fontSize = 40.sp),
                        color = MaterialTheme.colorScheme.primary,
                    )
                    Spacer(Modifier.height(4.dp))
                    Text(
                        "v$version",
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    Spacer(Modifier.height(6.dp))
                    CircularProgressIndicator(color = MaterialTheme.colorScheme.primary, strokeWidth = 2.dp, modifier = Modifier.size(28.dp))
                }
            }
        }
    }
}

@Composable
private fun BootConsole(lines: List<String>) {
    val scroll = rememberScrollState()
    LaunchedEffect(lines.size) {
        delay(60)
        scroll.scrollTo(scroll.maxValue)
    }
    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(Color.Black)
            .safeDrawingPadding()
            .padding(horizontal = 8.dp, vertical = 6.dp)
            .verticalScroll(scroll),
    ) {
        lines.forEach { line ->
            val color = when {
                line.contains("ERRO", ignoreCase = true) || line.contains("fail", ignoreCase = true) || line.contains("error", ignoreCase = true) -> Color(0xFFFF6B6B)
                line.contains("aviso", ignoreCase = true) || line.contains("WARN", ignoreCase = true) -> Color(0xFFFFD866)
                line.contains(" ok", ignoreCase = true) || line.contains("pronto", ignoreCase = true) || line.contains("validado", ignoreCase = true) -> Color(0xFF6BFF8F)
                else -> Color(0xFFE6E6E6)
            }
            Text(
                text = line,
                color = color,
                fontFamily = FontFamily.Monospace,
                fontSize = 11.sp,
                lineHeight = 15.sp,
            )
        }
        if (lines.isEmpty()) {
            Text(
                text = "PhoshDualBoot: iniciando o boot… aguarde.",
                color = Color(0xFFE6E6E6),
                fontFamily = FontFamily.Monospace,
                fontSize = 11.sp,
                lineHeight = 15.sp,
            )
        }
    }
}

@Composable
private fun SectionLabel(text: String) {
    Text(
        text = text,
        style = MaterialTheme.typography.labelLarge,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        fontWeight = FontWeight.SemiBold,
        modifier = Modifier.padding(start = 4.dp)
    )
}

@Composable
private fun BannerCard(
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    title: String,
    text: String,
    color: Color,
    contentColor: Color,
) {
    Surface(
        modifier = Modifier.fillMaxWidth().padding(bottom = 12.dp),
        shape = RoundedCornerShape(18.dp),
        color = color,
    ) {
        Row(modifier = Modifier.padding(18.dp), verticalAlignment = Alignment.Top) {
            Icon(icon, contentDescription = null, tint = contentColor, modifier = Modifier.size(20.dp))
            Spacer(Modifier.width(12.dp))
            Column {
                Text(title, fontWeight = FontWeight.SemiBold, color = contentColor, fontSize = 15.sp)
                Spacer(Modifier.height(4.dp))
                Text(text, color = contentColor, fontSize = 13.sp, lineHeight = 19.sp)
            }
        }
    }
}

@Composable
private fun ActionCard(
    modifier: Modifier = Modifier,
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    title: String,
    subtitle: String,
    enabled: Boolean,
    onClick: () -> Unit,
) {
    Surface(
        modifier = modifier.fillMaxWidth(),
        shape = RoundedCornerShape(16.dp),
        color = MaterialTheme.colorScheme.surfaceVariant,
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outline),
        onClick = onClick,
        enabled = enabled,
    ) {
        Row(modifier = Modifier.padding(horizontal = 16.dp, vertical = 14.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(
                modifier = Modifier.size(36.dp).clip(RoundedCornerShape(10.dp)).background(MaterialTheme.colorScheme.primaryContainer),
                contentAlignment = Alignment.Center,
            ) {
                Icon(icon, contentDescription = null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(20.dp))
            }
            Spacer(Modifier.width(14.dp))
            Column(modifier = Modifier.weight(1f)) {
                Text(title, fontWeight = FontWeight.Medium, color = MaterialTheme.colorScheme.onSurface, fontSize = 16.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Spacer(Modifier.height(2.dp))
                Text(subtitle, color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
    }
}

@Composable
private fun BottomAction(
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    label: String,
    enabled: Boolean,
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
) {
    Surface(
        modifier = modifier,
        shape = RoundedCornerShape(14.dp),
        color = MaterialTheme.colorScheme.surfaceVariant,
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outline),
        onClick = onClick,
        enabled = enabled,
    ) {
        Column(
            modifier = Modifier.padding(vertical = 10.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Icon(icon, contentDescription = label, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(20.dp))
            Spacer(Modifier.height(4.dp))
            Text(label, fontSize = 12.sp, fontWeight = FontWeight.Medium, color = MaterialTheme.colorScheme.onSurface, maxLines = 1)
        }
    }
}

@Composable
private fun StatusCard(status: DeviceStatus, phase: Phase) {
    Surface(
        modifier = Modifier.fillMaxWidth().animateContentSize(),
        shape = RoundedCornerShape(18.dp),
        color = MaterialTheme.colorScheme.surfaceVariant,
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outline),
    ) {
        Column(modifier = Modifier.padding(16.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    "Status do sistema",
                    fontWeight = FontWeight.SemiBold,
                    fontSize = 15.sp,
                    color = MaterialTheme.colorScheme.onSurface,
                    modifier = Modifier.weight(1f),
                )
                Text(
                    when {
                        phase == Phase.CHECKING -> "Verificando…"
                        status.ready -> "Pronto"
                        else -> "Pendente"
                    },
                    color = if (status.ready) StatusGreen else MaterialTheme.colorScheme.onSurfaceVariant,
                    fontSize = 12.sp,
                    fontWeight = FontWeight.Medium,
                )
            }
            Spacer(Modifier.height(10.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                StatusTile(
                    modifier = Modifier.weight(1f),
                    icon = Icons.Rounded.Android,
                    label = "Root",
                    value = when {
                        !status.rootChecked -> "..."
                        status.rootGranted -> "OK"
                        else -> "Não"
                    },
                    ok = status.rootGranted,
                    loading = !status.rootChecked,
                )
                StatusTile(
                    modifier = Modifier.weight(1f),
                    icon = Icons.Rounded.Storage,
                    label = "Imagem",
                    value = if (status.imageFound) formatBytes(status.imageBytes) else "Não",
                    ok = status.imageFound,
                )
                StatusTile(
                    modifier = Modifier.weight(1f),
                    icon = Icons.Rounded.Memory,
                    label = "DRM",
                    value = if (status.drmAvailable) "OK" else "Não",
                    ok = status.drmAvailable,
                )
                StatusTile(
                    modifier = Modifier.weight(1f),
                    icon = Icons.Rounded.Terminal,
                    label = "Aux",
                    value = if (status.binariesInstalled) "OK" else "Não",
                    ok = status.binariesInstalled,
                )
            }
        }
    }
}

@Composable
private fun StatusTile(
    modifier: Modifier = Modifier,
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    label: String,
    value: String,
    ok: Boolean,
    loading: Boolean = false,
) {
    Surface(
        modifier = modifier,
        shape = RoundedCornerShape(18.dp),
        color = MaterialTheme.colorScheme.surface,
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outline),
    ) {
        Column(modifier = Modifier.padding(12.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Box(
                    modifier = Modifier.size(32.dp).clip(RoundedCornerShape(10.dp)).background(MaterialTheme.colorScheme.secondaryContainer),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(icon, contentDescription = null, modifier = Modifier.size(18.dp), tint = MaterialTheme.colorScheme.primary)
                }
                Spacer(Modifier.width(8.dp))
                if (loading) {
                    CircularProgressIndicator(modifier = Modifier.size(16.dp), strokeWidth = 2.dp, color = MaterialTheme.colorScheme.primary)
                } else {
                    Box(
                        modifier = Modifier.size(8.dp).clip(CircleShape)
                            .background(if (ok) StatusGreen else StatusRed)
                    )
                }
            }
            Spacer(Modifier.height(4.dp))
            Text(label, fontSize = 12.sp, fontWeight = FontWeight.Medium, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Spacer(Modifier.height(2.dp))
            Text(value, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, color = MaterialTheme.colorScheme.onSurface, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

@Composable
private fun EnvCard(title: String, subtitle: String, selected: Boolean, modifier: Modifier, onClick: () -> Unit) {
    Surface(
        modifier = modifier,
        shape = RoundedCornerShape(24.dp),
        color = if (selected) MaterialTheme.colorScheme.primaryContainer else MaterialTheme.colorScheme.surfaceVariant,
        border = BorderStroke(1.dp, if (selected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outline),
        onClick = onClick,
    ) {
        Column(modifier = Modifier.padding(12.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Text(title, fontWeight = FontWeight.SemiBold, fontSize = 14.sp, maxLines = 1, overflow = TextOverflow.Ellipsis,
                color = if (selected) MaterialTheme.colorScheme.onPrimaryContainer else MaterialTheme.colorScheme.onSurface)
            Spacer(Modifier.height(2.dp))
            Text(subtitle, fontSize = 11.sp, maxLines = 1, overflow = TextOverflow.Ellipsis,
                color = if (selected) MaterialTheme.colorScheme.onPrimaryContainer else MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}


@Composable
private fun WifiDialog(
    ssid: String,
    onSsidChange: (String) -> Unit,
    password: String,
    onPasswordChange: (String) -> Unit,
    importing: Boolean,
    message: String?,
    onSave: () -> Unit,
    onImport: () -> Unit,
    onClear: () -> Unit,
    onDismiss: () -> Unit,
) {
    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = MaterialTheme.colorScheme.surfaceVariant,
        shape = RoundedCornerShape(28.dp),
        title = { Text("Redes Wi-Fi", fontWeight = FontWeight.SemiBold) },
        text = {
            Column {
                Text(
                    "Adicione uma rede Wi-Fi para o Phosh conectar automaticamente. Ou importe as redes salvas no Android.",
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    fontSize = 13.sp,
                    lineHeight = 18.sp,
                )
                Spacer(Modifier.height(12.dp))
                OutlinedTextField(
                    value = ssid,
                    onValueChange = onSsidChange,
                    label = { Text("Nome da rede (SSID)") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                )
                Spacer(Modifier.height(8.dp))
                OutlinedTextField(
                    value = password,
                    onValueChange = onPasswordChange,
                    label = { Text("Senha") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                )
                Spacer(Modifier.height(8.dp))
                Button(
                    onClick = onSave,
                    enabled = !importing && ssid.isNotBlank(),
                    modifier = Modifier.fillMaxWidth(),
                    shape = RoundedCornerShape(14.dp),
                ) {
                    Text("Salvar rede")
                }
                Spacer(Modifier.height(8.dp))
                OutlinedButton(
                    onClick = onImport,
                    enabled = !importing,
                    modifier = Modifier.fillMaxWidth(),
                    shape = RoundedCornerShape(14.dp),
                ) {
                    Text(if (importing) "Importando…" else "Importar redes do Android")
                }
                Spacer(Modifier.height(4.dp))
                OutlinedButton(
                    onClick = onClear,
                    enabled = !importing,
                    modifier = Modifier.fillMaxWidth(),
                    shape = RoundedCornerShape(14.dp),
                ) {
                    Text("Limpar redes salvas")
                }
                message?.let {
                    Spacer(Modifier.height(8.dp))
                    Text(it, fontSize = 12.sp, color = MaterialTheme.colorScheme.primary)
                }
            }
        },
        confirmButton = { TextButton(onClick = onDismiss) { Text("Fechar") } },
        dismissButton = { },
    )
}

@Composable
private fun ImportDialog(
    selectedName: String?,
    selectedSize: Long?,
    allocatedGb: Int,
    onAllocatedChange: (Int) -> Unit,
    freeBytes: Long,
    importing: Boolean,
    stage: String,
    progress: Float,
    error: String?,
    success: String?,
    onPickAnother: () -> Unit,
    onInstall: () -> Unit,
    onDismiss: () -> Unit,
) {
    val canInstall = !importing && selectedName != null && success == null
    val allocatedBytes = allocatedGb.toLong() * 1024L * 1024L * 1024L

    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = MaterialTheme.colorScheme.surfaceVariant,
        shape = RoundedCornerShape(28.dp),
        title = { Text("Importar imagem Linux", fontWeight = FontWeight.SemiBold) },
        text = {
            Column(modifier = Modifier.verticalScroll(rememberScrollState())) {
                Text(
                    "Selecione um arquivo .img ou .img.zst e escolha quanto espaço a partição ext4 poderá usar.",
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    fontSize = 13.sp,
                    lineHeight = 18.sp,
                )

                Spacer(Modifier.height(14.dp))

                Surface(shape = RoundedCornerShape(20.dp), color = MaterialTheme.colorScheme.secondaryContainer, modifier = Modifier.fillMaxWidth()) {
                    Column(modifier = Modifier.padding(14.dp)) {
                        Text(selectedName ?: "Nenhum arquivo selecionado", fontWeight = FontWeight.Medium, maxLines = 2, overflow = TextOverflow.Ellipsis, color = MaterialTheme.colorScheme.onSecondaryContainer)
                        Spacer(Modifier.height(4.dp))
                        Text(
                            if (selectedSize != null) "Tamanho do arquivo: ${formatBytes(selectedSize)}" else "Toque em \"Escolher arquivo\" para selecionar a imagem.",
                            fontSize = 12.sp,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                }

                Spacer(Modifier.height(6.dp))
                OutlinedButton(onClick = onPickAnother, enabled = !importing, modifier = Modifier.fillMaxWidth(), shape = RoundedCornerShape(14.dp)) {
                    Text(if (selectedName == null) "Escolher arquivo" else "Trocar arquivo")
                }

                Spacer(Modifier.height(18.dp))
                Text("Espaço alocado", fontWeight = FontWeight.Medium)
                Spacer(Modifier.height(4.dp))
                Text(
                    "$allocatedGb GB  (sugestão: 16 GB ou mais)",
                    color = MaterialTheme.colorScheme.primary,
                    fontWeight = FontWeight.SemiBold,
                    fontSize = 14.sp,
                )
                Spacer(Modifier.height(6.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    listOf(8, 16, 32, 64).forEach { gb ->
                        val selected = allocatedGb == gb
                        Surface(
                            onClick = { if (!importing) onAllocatedChange(gb) },
                            enabled = !importing,
                            shape = RoundedCornerShape(12.dp),
                            color = if (selected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.secondaryContainer,
                        ) {
                            Text(
                                "$gb",
                                modifier = Modifier.padding(horizontal = 14.dp, vertical = 10.dp),
                                fontSize = 13.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = if (selected) MaterialTheme.colorScheme.onPrimary else MaterialTheme.colorScheme.onSecondaryContainer,
                            )
                        }
                    }
                }
                Spacer(Modifier.height(6.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedButton(onClick = { onAllocatedChange((allocatedGb - 8).coerceAtLeast(8)) }, enabled = !importing && allocatedGb > 8, shape = RoundedCornerShape(12.dp)) { Text("-8 GB") }
                    OutlinedButton(onClick = { onAllocatedChange((allocatedGb + 8).coerceAtMost(128)) }, enabled = !importing && allocatedGb < 128, shape = RoundedCornerShape(12.dp)) { Text("+8 GB") }
                }

                Spacer(Modifier.height(6.dp))
                val freeText = if (freeBytes > 0) formatBytes(freeBytes) else "desconhecido"
                Text("Livre em /data: $freeText", fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                if (freeBytes > 0 && allocatedBytes > freeBytes) {
                    Spacer(Modifier.height(4.dp))
                    Text("O tamanho alocado é maior que o espaço livre atual.", fontSize = 12.sp, color = MaterialTheme.colorScheme.error, lineHeight = 16.sp)
                }

                if (importing || stage.isNotBlank()) {
                    Spacer(Modifier.height(4.dp))
                    Text(stage.ifBlank { "Processando…" }, fontSize = 13.sp, fontWeight = FontWeight.Medium, color = MaterialTheme.colorScheme.onSurface)
                    Spacer(Modifier.height(4.dp))
                    if (progress in 0f..1f) {
                        LinearProgressIndicator(progress = { progress }, modifier = Modifier.fillMaxWidth(), trackColor = MaterialTheme.colorScheme.outline.copy(alpha = 0.25f))
                        Spacer(Modifier.height(4.dp))
                        Text("${(progress * 100).toInt()}%", fontSize = 11.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    } else {
                        LinearProgressIndicator(modifier = Modifier.fillMaxWidth(), trackColor = MaterialTheme.colorScheme.outline.copy(alpha = 0.25f))
                    }
                }

                if (error != null) {
                    Spacer(Modifier.height(6.dp))
                    Surface(shape = RoundedCornerShape(14.dp), color = MaterialTheme.colorScheme.errorContainer) {
                        Text(error, modifier = Modifier.padding(12.dp), fontSize = 12.sp, color = MaterialTheme.colorScheme.onErrorContainer, lineHeight = 17.sp)
                    }
                }
                if (success != null) {
                    Spacer(Modifier.height(6.dp))
                    Surface(shape = RoundedCornerShape(14.dp), color = MaterialTheme.colorScheme.primaryContainer) {
                        Text(success, modifier = Modifier.padding(12.dp), fontSize = 12.sp, color = MaterialTheme.colorScheme.onPrimaryContainer, lineHeight = 17.sp)
                    }
                }
            }
        },
        confirmButton = {
            Button(onClick = onInstall, enabled = canInstall, shape = RoundedCornerShape(20.dp)) {
                Text(if (importing) "Importando…" else "Instalar imagem")
            }
        },
        dismissButton = { TextButton(onClick = onDismiss, enabled = !importing) { Text(if (success != null) "Fechar" else "Cancelar") } },
    )
}

@Composable
private fun rememberStatusRefresh(
    context: android.content.Context,
    phase: Phase,
    importing: Boolean,
    onStatus: (DeviceStatus) -> Unit,
    onPhase: (Phase) -> Unit,
): (Boolean) -> Unit {
    val scope = rememberCoroutineScope()
    return remember(context, phase, importing) {
        { requestRoot: Boolean ->
            if (!importing && phase != Phase.LAUNCHING) {
                scope.launch {
                    val p = phase
                    if (p != Phase.IMPORTING) onPhase(Phase.CHECKING)
                    val s = withContext(Dispatchers.IO) { RootManager.inspect(context, requestRoot) }
                    onStatus(s)
                    if (p != Phase.IMPORTING) onPhase(Phase.READY)
                }
            }
        }
    }
}

private fun queryDisplayName(context: android.content.Context, uri: Uri): String? {
    return try {
        context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
            val idx = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
            if (idx >= 0 && c.moveToFirst()) c.getString(idx) else null
        }
    } catch (_: Throwable) {
        uri.lastPathSegment
    }
}

private fun querySize(context: android.content.Context, uri: Uri): Long? {
    return try {
        context.contentResolver.query(uri, arrayOf(OpenableColumns.SIZE), null, null, null)?.use { c ->
            val idx = c.getColumnIndex(OpenableColumns.SIZE)
            if (idx >= 0 && c.moveToFirst()) {
                val v = c.getLong(idx)
                if (v > 0) v else null
            } else null
        }
    } catch (_: Throwable) {
        null
    }
}

private fun formatBytes(bytes: Long): String {
    val gb = bytes / 1024.0 / 1024.0 / 1024.0
    if (gb >= 1.0) return String.format(Locale.getDefault(), "%.2f GB", gb)
    val mb = bytes / 1024.0 / 1024.0
    return String.format(Locale.getDefault(), "%.1f MB", mb)
}
