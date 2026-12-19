package com.sysarchx.phoshdualboot.ui

import android.os.Build
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.foundation.isSystemInDarkTheme

private val FallbackDark = androidx.compose.material3.darkColorScheme(
    primary = Color(0xFF7DD3FC),
    onPrimary = Color(0xFF082032),
    primaryContainer = Color(0xFF10324A),
    onPrimaryContainer = Color(0xFFD7F1FF),
    secondary = Color(0xFFFBBF24),
    onSecondary = Color(0xFF2A1B00),
    background = Color(0xFF070B14),
    onBackground = Color(0xFFF1F5F9),
    surface = Color(0xFF0E1728),
    onSurface = Color(0xFFF1F5F9),
    surfaceVariant = Color(0xFF162136),
    onSurfaceVariant = Color(0xFFA8B6CC),
    outline = Color(0xFF3A4A63),
    error = Color(0xFFF87171),
    onError = Color(0xFF2A0505),
)

private val FallbackLight = androidx.compose.material3.lightColorScheme(
    primary = Color(0xFF0284C7),
    onPrimary = Color(0xFFFFFFFF),
    primaryContainer = Color(0xFFD7F1FF),
    onPrimaryContainer = Color(0xFF082032),
    secondary = Color(0xFFB45309),
    onSecondary = Color(0xFFFFFFFF),
    background = Color(0xFFF5F8FC),
    onBackground = Color(0xFF0F172A),
    surface = Color(0xFFFFFFFF),
    onSurface = Color(0xFF0F172A),
    surfaceVariant = Color(0xFFE6EDF7),
    onSurfaceVariant = Color(0xFF334155),
    outline = Color(0xFF94A3B8),
    error = Color(0xFFDC2626),
    onError = Color(0xFFFFFFFF),
)

@Composable
fun PhoshDualBootTheme(
    darkTheme: Boolean = isSystemInDarkTheme(),
    // Dynamic color desativado por padrao: em alguns dispositivos/One UI o
    // palette dinamico gera contraste ruim (texto escuro sobre fundo escuro).
    dynamicColor: Boolean = false,
    content: @Composable () -> Unit,
) {
    val colorScheme = when {
        dynamicColor && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S -> {
            val context = LocalContext.current
            if (darkTheme) dynamicDarkColorScheme(context) else dynamicLightColorScheme(context)
        }
        darkTheme -> FallbackDark
        else -> FallbackLight
    }
    MaterialTheme(colorScheme = colorScheme, typography = Typography(), content = content)
}
