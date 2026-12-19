package com.sysarchx.phoshdualboot.ui

import android.os.Build
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext

// Paleta inspirada no One UI (Samsung)
private val SamsungBlue = Color(0xFF0381FE)
private val SamsungBlueDark = Color(0xFF3E91FF)

private val OneUiLight = lightColorScheme(
    primary = SamsungBlue,
    onPrimary = Color.White,
    primaryContainer = Color(0xFFDCEEFF),
    onPrimaryContainer = Color(0xFF001D36),
    secondary = Color(0xFF5A6B7D),
    onSecondary = Color.White,
    secondaryContainer = Color(0xFFE8EEF5),
    onSecondaryContainer = Color(0xFF1A2530),
    background = Color(0xFFF6F6F6),
    onBackground = Color(0xFF252525),
    surface = Color(0xFFF6F6F6),
    onSurface = Color(0xFF252525),
    surfaceVariant = Color(0xFFFFFFFF),
    onSurfaceVariant = Color(0xFF6B6B6B),
    outline = Color(0xFFD9D9D9),
    outlineVariant = Color(0xFFE6E6E6),
    error = Color(0xFFD93025),
    onError = Color.White,
    errorContainer = Color(0xFFFBEAEA),
    onErrorContainer = Color(0xFF410002),
)

private val OneUiDark = darkColorScheme(
    primary = SamsungBlueDark,
    onPrimary = Color(0xFF003258),
    primaryContainer = Color(0xFF1F3B55),
    onPrimaryContainer = Color(0xFFDCEEFF),
    secondary = Color(0xFFB9C8D8),
    onSecondary = Color(0xFF23323F),
    secondaryContainer = Color(0xFF2C3A47),
    onSecondaryContainer = Color(0xFFD7E5F3),
    background = Color(0xFF010101),
    onBackground = Color(0xFFFAFAFA),
    surface = Color(0xFF010101),
    onSurface = Color(0xFFFAFAFA),
    surfaceVariant = Color(0xFF171717),
    onSurfaceVariant = Color(0xFFB0B0B0),
    outline = Color(0xFF3A3A3A),
    outlineVariant = Color(0xFF2A2A2A),
    error = Color(0xFFFF6B6B),
    onError = Color(0xFF2A0000),
    errorContainer = Color(0xFF3A1A1A),
    onErrorContainer = Color(0xFFFFDAD6),
)

@Composable
fun PhoshDualBootTheme(
    darkTheme: Boolean = isSystemInDarkTheme(),
    // Dynamic color desativado: mantem visual consistente/legivel estilo One UI.
    dynamicColor: Boolean = false,
    content: @Composable () -> Unit,
) {
    val colorScheme = when {
        dynamicColor && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S -> {
            val context = LocalContext.current
            if (darkTheme) dynamicDarkColorScheme(context) else dynamicLightColorScheme(context)
        }
        darkTheme -> OneUiDark
        else -> OneUiLight
    }
    MaterialTheme(colorScheme = colorScheme, typography = Typography(), content = content)
}
