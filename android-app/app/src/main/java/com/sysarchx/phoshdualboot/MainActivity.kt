package com.sysarchx.phoshdualboot

import android.app.Activity
import android.os.Bundle
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateContentSize
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Android
import androidx.compose.material.icons.rounded.Memory
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.SdStorage
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material.icons.rounded.Storage
import androidx.compose.material.icons.rounded.Terminal
import androidx.compose.material.icons.automirrored.rounded.VolumeUp
import androidx.compose.material.icons.rounded.Visibility
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.view.WindowCompat
import com.sysarchx.phoshdualboot.ui.PhoshDualBootTheme
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.Locale

private enum class Phase { CHECKING, READY, LAUNCHING }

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
        { reinstall: Boolean ->
            if (phase == Phase.LAUNCHING || importing) return@remember
            onPhase(Phase.CHECKING)
            scope.launch {
                val st = withContext(Dispatchers.IO) {
                    RootManager.inspect(context.applicationContext, reinstall)
                }
                onStatus(st)
                onPhase(Phase.READY)
            }
        }
    }
}

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.dark(android.graphics.Color.TRANSPARENT),
            navigationBarStyle = SystemBarStyle.dark(android.graphics.Color.TRANSPARENT),
        )
        WindowCompat.setDecorFitsSystemWindows(window, false)
        setContent {
            PhoshDualBootTheme(darkTheme = true) {
                LauncherScreen()
            }
        }
    }
}

@Composable
private fun LauncherScreen() {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()

    var status by remember { mutableStateOf(DeviceStatus()) }
    var phase by remember { mutableStateOf(Phase.CHECKING) }
    var showConfirm by remember { mutableStateOf(false) }
    var showLog by remember { mutableStateOf(false) }
    var logText by remember { mutableStateOf("") }

    var launchError by remember { mutableStateOf<String?>(null) }
    var launchLog by remember { mutableStateOf("") }

    var showImport by remember { mutableStateOf(false) }
    var selectedUri by remember { mutableStateOf<Uri?>(null) }
    var selectedName by remember { mutableStateOf<String?>(null) }
    var selectedSize by remember { mutableStateOf<Long?>(null) }
    var allocatedGb by remember { mutableStateOf(16) }
    var importing by remember { mutableStateOf(false) }
    var importStage by remember { mutableStateOf("") }
    var importProgress by remember { mutableStateOf(-1f) }
    var importError by remember { mutableStateOf<String?>(null) }
    var importSuccess by remember { mutableStateOf<String?>(null) }

    val refresh = rememberStatusRefresh(context, phase, importing, { status = it }, { phase = it })

    LaunchedEffect(Unit) {
        refresh(true)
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

    fun startLaunch() {
        if (!status.ready || phase == Phase.LAUNCHING) return
        phase = Phase.LAUNCHING
        launchError = null
        launchLog = ""
        scope.launch {
            val result = withContext(Dispatchers.IO) { RootManager.launchDualBoot() }
            if (!result.first) {
                val tail = withContext(Dispatchers.IO) {
                    RootManager.readLogTail(24).joinToString("\n")
                }
                launchError = result.second + if (tail.isNotBlank()) "\n\n$tail" else ""
                phase = Phase.READY
                status = withContext(Dispatchers.IO) {
                    RootManager.inspect(context.applicationContext, false)
                }
                return@launch
            }
            while (phase == Phase.LAUNCHING && isActive) {
                launchLog = withContext(Dispatchers.IO) {
                    RootManager.readLogTail(10).joinToString("\n")
                }
                kotlinx.coroutines.delay(800)
                val alive = withContext(Dispatchers.IO) { RootManager.isLaunchAlive() }
                if (!alive) {
                    val tail = withContext(Dispatchers.IO) {
                        RootManager.readLogTail(24).joinToString("\n")
                    }
                    launchError = if (tail.contains("retorno ao Android concluido")) {
                        "A transferência foi encerrada e o Android foi restaurado. Veja o log."
                    } else {
                        "O script de entrada terminou antes de assumir a tela.\n\n$tail"
                    }
                    phase = Phase.READY
                    status = withContext(Dispatchers.IO) {
                        RootManager.inspect(context.applicationContext, false)
                    }
                    break
                }
            }
        }
    }

    fun runImport() {
        val uri = selectedUri ?: return
        importing = true
        importError = null
        importSuccess = null
        importProgress = 0f
        importStage = "Preparando…"
        scope.launch {
            val result = withContext(Dispatchers.IO) {
                RootManager.importImage(context.applicationContext, uri, allocatedGb.toLong() * 1024L * 1024L * 1024L) { stage, progress ->
                    scope.launch(Dispatchers.Main.immediate) {
                        importStage = stage
                        importProgress = progress
                    }
                }
            }
            importing = false
            if (result.first) {
                importSuccess = result.second
                status = withContext(Dispatchers.IO) {
                    RootManager.inspect(context.applicationContext, false)
                }
            } else {
                importError = result.second
            }
        }
    }

    fun removeImage() {
        scope.launch {
            val result = withContext(Dispatchers.IO) { RootManager.removeImage() }
            if (result.first) {
                status = withContext(Dispatchers.IO) {
                    RootManager.inspect(context.applicationContext, false)
                }
            } else {
                launchError = result.second
            }
        }
    }

    fun openLog() {
        showLog = true
        scope.launch {
            logText = withContext(Dispatchers.IO) {
                RootManager.readLogTail(120).joinToString("\n")
            }
        }
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(
                Brush.verticalGradient(
                    listOf(Color(0xFF0B1324), Color(0xFF05070D))
                )
            )
    ) {
        Canvas(
            modifier = Modifier
                .fillMaxWidth()
                .height(360.dp)
                .align(Alignment.TopCenter)
        ) {
            drawCircle(
                brush = Brush.radialGradient(
                    colors = listOf(Color(0xFF38BDF8).copy(alpha = 0.22f), Color.Transparent),
                    center = Offset(size.width / 2f, 0f),
                    radius = size.width * 0.85f,
                ),
                radius = size.width * 0.85f,
                center = Offset(size.width / 2f, 0f),
            )
        }

        Column(
            modifier = Modifier
                .fillMaxSize()
                .safeDrawingPadding()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 24.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Spacer(Modifier.height(16.dp))

            Surface(
                shape = RoundedCornerShape(50),
                color = MaterialTheme.colorScheme.surface.copy(alpha = 0.72f),
                border = BorderStroke(1.dp, MaterialTheme.colorScheme.outline.copy(alpha = 0.35f)),
            ) {
                Row(
                    modifier = Modifier.padding(horizontal = 14.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Icon(Icons.Rounded.Android, contentDescription = null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(16.dp))
                    Text("PhoshDualBoot", style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurface)
                }
            }

            Spacer(Modifier.height(28.dp))

            HeroLogo()

            Spacer(Modifier.height(18.dp))

            Text(
                "PhoshDualBoot",
                fontSize = 32.sp,
                fontWeight = FontWeight.ExtraBold,
                letterSpacing = (-0.8).sp,
                color = MaterialTheme.colorScheme.onBackground,
            )
            Spacer(Modifier.height(6.dp))
            Text(
                "Android 16  ⇄  Debian 13 Phosh",
                fontSize = 15.sp,
                fontWeight = FontWeight.Medium,
                color = MaterialTheme.colorScheme.primary,
            )
            Spacer(Modifier.height(12.dp))
            Text(
                "Dual-boot nativo via DRM/KMS. A One UI sai da RAM e o Phosh assume a tela, o teclado e o toque.",
                textAlign = TextAlign.Center,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                fontSize = 14.sp,
                lineHeight = 21.sp,
                modifier = Modifier.padding(horizontal = 6.dp),
            )

            Spacer(Modifier.height(26.dp))

            StatusCard(status = status, phase = phase)

            Spacer(Modifier.height(16.dp))

            AnimatedVisibility(visible = phase == Phase.CHECKING) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.Center,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    CircularProgressIndicator(modifier = Modifier.size(18.dp), strokeWidth = 2.dp)
                    Spacer(Modifier.width(10.dp))
                    Text("Verificando ambiente…", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 13.sp)
                }
            }

            AnimatedVisibility(visible = launchError != null) {
                Surface(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(top = 4.dp),
                    shape = RoundedCornerShape(20.dp),
                    color = MaterialTheme.colorScheme.errorContainer.copy(alpha = 0.85f),
                    border = BorderStroke(1.dp, MaterialTheme.colorScheme.error.copy(alpha = 0.35f)),
                ) {
                    Column(modifier = Modifier.padding(16.dp)) {
                        Text("Atenção", fontWeight = FontWeight.Bold, color = MaterialTheme.colorScheme.onErrorContainer)
                        Spacer(Modifier.height(6.dp))
                        Text(
                            launchError ?: "",
                            color = MaterialTheme.colorScheme.onErrorContainer,
                            fontSize = 13.sp,
                            lineHeight = 19.sp,
                        )
                    }
                }
            }

            AnimatedVisibility(visible = phase == Phase.LAUNCHING) {
                Surface(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(top = 12.dp)
                        .animateContentSize(),
                    shape = RoundedCornerShape(20.dp),
                    color = MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.9f),
                ) {
                    Column(modifier = Modifier.padding(16.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            CircularProgressIndicator(modifier = Modifier.size(20.dp), strokeWidth = 2.5.dp)
                            Spacer(Modifier.width(12.dp))
                            Text("Transferindo para o Debian Phosh…", fontWeight = FontWeight.SemiBold)
                        }
                        if (launchLog.isNotBlank()) {
                            Spacer(Modifier.height(10.dp))
                            Text(
                                launchLog.takeLast(700),
                                fontFamily = FontFamily.Monospace,
                                fontSize = 10.sp,
                                lineHeight = 14.sp,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                maxLines = 8,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }
                }
            }

            Spacer(Modifier.height(20.dp))

            // Botão hero
            Button(
                onClick = { showConfirm = true },
                enabled = status.ready && phase == Phase.READY && !importing,
                modifier = Modifier
                    .fillMaxWidth()
                    .height(60.dp),
                shape = RoundedCornerShape(50),
                colors = ButtonDefaults.buttonColors(
                    containerColor = MaterialTheme.colorScheme.primary,
                    contentColor = MaterialTheme.colorScheme.onPrimary,
                    disabledContainerColor = MaterialTheme.colorScheme.surfaceVariant,
                    disabledContentColor = MaterialTheme.colorScheme.onSurfaceVariant,
                ),
                elevation = ButtonDefaults.buttonElevation(defaultElevation = 0.dp),
            ) {
                Icon(Icons.Rounded.Terminal, contentDescription = null)
                Spacer(Modifier.width(10.dp))
                Text(
                    "Iniciar Dual-Boot (Debian Phosh)",
                    fontWeight = FontWeight.Bold,
                    fontSize = 16.sp,
                    textAlign = TextAlign.Center,
                )
            }

            Spacer(Modifier.height(10.dp))

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                OutlinedButton(
                    onClick = { picker.launch(arrayOf("application/octet-stream", "application/zstd", "*/*")) },
                    enabled = phase == Phase.READY && !importing,
                    modifier = Modifier.weight(1f).height(48.dp),
                    shape = RoundedCornerShape(50),
                ) {
                    Icon(Icons.Rounded.SdStorage, contentDescription = null, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(6.dp))
                    Text("Configurar / Importar", fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                }
                OutlinedButton(
                    onClick = { refresh(true) },
                    enabled = phase == Phase.READY && !importing,
                    modifier = Modifier.weight(1f).height(48.dp),
                    shape = RoundedCornerShape(50),
                ) {
                    Icon(Icons.Rounded.Refresh, contentDescription = null, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(6.dp))
                    Text("Atualizar", fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                }
            }

            Spacer(Modifier.height(10.dp))

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                TextButton(
                    onClick = { openLog() },
                    enabled = phase == Phase.READY,
                    modifier = Modifier.weight(1f),
                ) {
                    Icon(Icons.Rounded.Visibility, contentDescription = null, modifier = Modifier.size(16.dp))
                    Spacer(Modifier.width(6.dp))
                    Text("Ver log", fontSize = 13.sp)
                }
                TextButton(
                    onClick = { removeImage() },
                    enabled = phase == Phase.READY && status.imageFound && !importing,
                    modifier = Modifier.weight(1f),
                ) {
                    Icon(Icons.Rounded.Settings, contentDescription = null, modifier = Modifier.size(16.dp))
                    Spacer(Modifier.width(6.dp))
                    Text("Remover imagem", fontSize = 13.sp)
                }
            }

            Spacer(Modifier.height(20.dp))

            EmergencyHint()

            Spacer(Modifier.height(24.dp))
        }
    }

    if (showConfirm) {
        AlertDialog(
            onDismissRequest = { showConfirm = false },
            containerColor = MaterialTheme.colorScheme.surface,
            shape = RoundedCornerShape(28.dp),
            title = { Text("Alternar para o Debian Phosh?", fontWeight = FontWeight.Bold) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("A One UI e os apps abertos serão encerrados temporariamente.")
                    Text("O Phosh assume a tela diretamente via DRM/KMS.")
                    Text("Para voltar ao Android, segure Volume + e Volume − por 5 segundos.")
                    Text("Nada em /system ou /vendor é modificado.")
                }
            },
            confirmButton = {
                Button(
                    onClick = {
                        showConfirm = false
                        startLaunch()
                    },
                    shape = RoundedCornerShape(50),
                ) { Text("Alternar agora", fontWeight = FontWeight.Bold) }
            },
            dismissButton = {
                TextButton(onClick = { showConfirm = false }) { Text("Cancelar") }
            },
        )
    }

    if (showLog) {
        AlertDialog(
            onDismissRequest = { showLog = false },
            containerColor = MaterialTheme.colorScheme.surface,
            shape = RoundedCornerShape(28.dp),
            title = { Text("Log do boot", fontWeight = FontWeight.Bold) },
            text = {
                Box(
                    modifier = Modifier
                        .heightIn(max = 360.dp)
                        .verticalScroll(rememberScrollState()),
                ) {
                    Text(
                        logText.ifBlank { "(log vazio)" },
                        fontFamily = FontFamily.Monospace,
                        fontSize = 11.sp,
                        lineHeight = 15.sp,
                        color = MaterialTheme.colorScheme.onSurface,
                    )
                }
            },
            confirmButton = {
                TextButton(onClick = { showLog = false }) { Text("Fechar") }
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
                }
            },
        )
    }
}

@Composable
private fun HeroLogo() {
    Box(
        modifier = Modifier.size(118.dp),
        contentAlignment = Alignment.Center,
    ) {
        Canvas(modifier = Modifier.fillMaxSize()) {
            drawCircle(
                color = Color(0xFF0F1A2E),
                radius = size.minDimension / 2f,
            )
            drawArc(
                color = Color(0xFF38BDF8),
                startAngle = -95f,
                sweepAngle = 195f,
                useCenter = false,
                style = Stroke(width = 8.dp.toPx(), cap = StrokeCap.Round),
                topLeft = Offset(8.dp.toPx(), 8.dp.toPx()),
                size = Size(size.width - 16.dp.toPx(), size.height - 16.dp.toPx()),
            )
            drawArc(
                color = Color(0xFFFBBF24),
                startAngle = 105f,
                sweepAngle = 85f,
                useCenter = false,
                style = Stroke(width = 8.dp.toPx(), cap = StrokeCap.Round),
                topLeft = Offset(8.dp.toPx(), 8.dp.toPx()),
                size = Size(size.width - 16.dp.toPx(), size.height - 16.dp.toPx()),
            )
        }
        Text(
            "λ",
            fontSize = 40.sp,
            fontWeight = FontWeight.Light,
            color = Color(0xFFF1F5F9),
        )
    }
}

@Composable
private fun StatusCard(status: DeviceStatus, phase: Phase) {
    Surface(
        modifier = Modifier
            .fillMaxWidth()
            .animateContentSize(),
        shape = RoundedCornerShape(28.dp),
        color = MaterialTheme.colorScheme.surface.copy(alpha = 0.92f),
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outline.copy(alpha = 0.28f)),
    ) {
        Column(modifier = Modifier.padding(20.dp)) {
            Text("Status do sistema", fontWeight = FontWeight.Bold, fontSize = 16.sp)
            Spacer(Modifier.height(4.dp))
            Text(
                when {
                    phase == Phase.CHECKING -> "Verificando…"
                    status.ready -> "Pronto para o dual-boot"
                    else -> "Configuração pendente"
                },
                color = if (status.ready) Color(0xFF34D399) else MaterialTheme.colorScheme.onSurfaceVariant,
                fontSize = 13.sp,
                fontWeight = FontWeight.Medium,
            )
            Spacer(Modifier.height(16.dp))

            StatusRow(
                icon = Icons.Rounded.Android,
                label = "Root KernelSU",
                value = when {
                    !status.rootChecked -> "Verificando…"
                    status.rootGranted -> "Ativo"
                    else -> "Inativo"
                },
                ok = status.rootGranted,
                loading = !status.rootChecked,
            )
            StatusRow(
                icon = Icons.Rounded.Storage,
                label = "Imagem Linux",
                value = if (status.imageFound) formatBytes(status.imageBytes) else "Não encontrada",
                ok = status.imageFound,
            )
            StatusRow(
                icon = Icons.Rounded.Memory,
                label = "Hardware DRM",
                value = if (status.drmAvailable) "/dev/dri/card0 pronto" else "Ausente",
                ok = status.drmAvailable,
            )
            StatusRow(
                icon = Icons.Rounded.Terminal,
                label = "Entrada",
                value = if (status.inputDevices > 0) "${status.inputDevices} dispositivo(s) event*" else "Nenhum",
                ok = status.inputDevices > 0,
            )
            StatusRow(
                icon = Icons.Rounded.SdStorage,
                label = "Binários auxiliares",
                value = if (status.binariesInstalled) "Instalados" else "Pendente",
                ok = status.binariesInstalled,
            )

            if (status.error != null) {
                Spacer(Modifier.height(12.dp))
                Text(
                    status.error,
                    color = MaterialTheme.colorScheme.error,
                    fontSize = 12.sp,
                    lineHeight = 17.sp,
                )
            }
        }
    }
}

@Composable
private fun StatusRow(
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    label: String,
    value: String,
    ok: Boolean,
    loading: Boolean = false,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            modifier = Modifier
                .size(34.dp)
                .clip(RoundedCornerShape(12.dp))
                .background(MaterialTheme.colorScheme.surfaceVariant),
            contentAlignment = Alignment.Center,
        ) {
            Icon(icon, contentDescription = null, modifier = Modifier.size(18.dp), tint = MaterialTheme.colorScheme.primary)
        }
        Spacer(Modifier.width(12.dp))
        Column(modifier = Modifier.weight(1f)) {
            Text(label, fontSize = 13.sp, fontWeight = FontWeight.Medium)
            Text(value, fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        if (loading) {
            CircularProgressIndicator(modifier = Modifier.size(16.dp), strokeWidth = 2.dp)
        } else {
            Box(
                modifier = Modifier
                    .size(10.dp)
                    .clip(CircleShape)
                    .background(if (ok) Color(0xFF34D399) else Color(0xFFF87171)),
            )
        }
    }
}

@Composable
private fun EmergencyHint() {
    Surface(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(20.dp),
        color = MaterialTheme.colorScheme.surface.copy(alpha = 0.62f),
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outline.copy(alpha = 0.22f)),
    ) {
        Row(
            modifier = Modifier.padding(14.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(Icons.AutoMirrored.Rounded.VolumeUp, contentDescription = null, tint = MaterialTheme.colorScheme.secondary, modifier = Modifier.size(20.dp))
            Spacer(Modifier.width(10.dp))
            Text(
                "Retorno de emergência: segure Volume + e Volume − por 5 segundos.",
                fontSize = 12.sp,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                lineHeight = 17.sp,
            )
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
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
    AlertDialog(
        onDismissRequest = onDismiss,
        confirmButton = {
            Button(onClick = onInstall, enabled = !importing && selectedName != null) {
                Text(if (importing) "Instalando…" else "Instalar e Alocar Disco", fontWeight = FontWeight.Bold)
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss, enabled = !importing) { Text("Fechar") }
        },
        title = { Text("Configurar imagem Linux", fontWeight = FontWeight.Bold) },
        text = {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                Surface(
                    shape = RoundedCornerShape(18.dp),
                    color = MaterialTheme.colorScheme.surfaceVariant,
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable(enabled = !importing) { onPickAnother() }
                            .padding(14.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Icon(Icons.Rounded.SdStorage, contentDescription = null, tint = MaterialTheme.colorScheme.primary)
                        Spacer(Modifier.width(10.dp))
                        Column(modifier = Modifier.weight(1f)) {
                            Text(selectedName ?: "Nenhum arquivo selecionado", fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
                            Text(
                                if (selectedSize != null) "Tamanho base: ${formatBytes(selectedSize)}"
                                else "Toque para escolher .img ou .img.zst",
                                fontSize = 12.sp,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                        Icon(Icons.Rounded.Settings, contentDescription = null, modifier = Modifier.size(16.dp))
                    }
                }

                Text("Espaço livre em /data: ${formatBytes(freeBytes)}", fontSize = 13.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)

                Text("Espaço a alocar para o Linux", fontWeight = FontWeight.SemiBold, fontSize = 14.sp)

                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    listOf(8, 16, 32, 64, 128).forEach { gb ->
                        FilterChip(
                            selected = allocatedGb == gb,
                            onClick = { if (!importing) onAllocatedChange(gb) },
                            label = { Text("${gb} GB", fontSize = 12.sp) },
                        )
                    }
                }

                Slider(
                    value = allocatedGb.toFloat(),
                    onValueChange = { if (!importing) onAllocatedChange((it / 8f).toInt().coerceIn(1, 16) * 8) },
                    valueRange = 8f..128f,
                    steps = 15,
                    enabled = !importing,
                )
                Text(
                    "Alocado: $allocatedGb GB",
                    fontSize = 13.sp,
                    color = MaterialTheme.colorScheme.primary,
                    fontWeight = FontWeight.Medium,
                )

                if (allocatedBytesLong(allocatedGb) > freeBytes && freeBytes > 0) {
                    Text(
                        "Espaço insuficiente em /data para alocar $allocatedGb GB.",
                        color = MaterialTheme.colorScheme.error,
                        fontSize = 12.sp,
                    )
                }

                if (importing) {
                    Spacer(Modifier.height(4.dp))
                    Text(stage, fontSize = 13.sp, fontWeight = FontWeight.Medium)
                    Spacer(Modifier.height(6.dp))
                    if (progress >= 0f) {
                        LinearProgressIndicator(progress = { progress.coerceIn(0f, 1f) }, modifier = Modifier.fillMaxWidth())
                    } else {
                        LinearProgressIndicator(modifier = Modifier.fillMaxWidth())
                    }
                }

                if (error != null) {
                    Text(error, color = MaterialTheme.colorScheme.error, fontSize = 12.sp, lineHeight = 17.sp)
                }
                if (success != null) {
                    Text(success, color = Color(0xFF34D399), fontSize = 12.sp, lineHeight = 17.sp)
                }
            }
        },
        containerColor = MaterialTheme.colorScheme.surface,
        shape = RoundedCornerShape(28.dp),
    )
}


private fun allocatedBytesLong(gb: Int): Long = gb.toLong() * 1024L * 1024L * 1024L

private fun queryDisplayName(context: android.content.Context, uri: Uri): String? {
    return context.contentResolver.query(uri, null, null, null, null)?.use { cursor ->
        val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
        if (idx >= 0 && cursor.moveToFirst()) cursor.getString(idx) else null
    }
}

private fun querySize(context: android.content.Context, uri: Uri): Long? {
    return context.contentResolver.openFileDescriptor(uri, "r")?.use { it.statSize }
}

private fun formatBytes(bytes: Long): String {
    val gb = bytes / 1024.0 / 1024.0 / 1024.0
    return String.format(Locale.getDefault(), "%.2f GB", gb)
}
