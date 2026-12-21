package com.sysarchx.phoshdualboot.ui

import android.os.Build
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp

// Paleta Adwaita (GNOME/Phosh): azul primario, superficies limpas,
// tipografia sans-serif, cantos arredondados.
val StatusGreen = Color(0xFF3D9A50)
val StatusRed = Color(0xFFE01B24)
val CardBorder = Color(0xFF3D3D3D)
val AccentBlue = Color(0xFF3584E4)
val AccentGreen = Color(0xFF3D9A50)
val AccentRed = Color(0xFFE01B24)
val AdwaitaBg = Color(0xFF000000)
val AdwaitaSurface = Color(0xFF121212)
val AdwaitaSurface2 = Color(0xFF1E1E1E)
val AdwaitaText = Color(0xFFEEEEEC)
val AdwaitaTextDim = Color(0xFF9A9996)

private val AdwaitaDark = darkColorScheme(
    primary = AccentBlue,
    onPrimary = Color.White,
    primaryContainer = Color(0xFF1A3A5C),
    onPrimaryContainer = Color(0xFFA8C8F0),
    secondary = AccentGreen,
    onSecondary = Color.White,
    secondaryContainer = Color(0xFF1A3320),
    onSecondaryContainer = Color(0xFFA8D4B0),
    tertiary = Color(0xFF9141AC),
    onTertiary = Color.White,
    tertiaryContainer = Color(0xFF2D1A33),
    onTertiaryContainer = Color(0xFFD4A8E0),
    background = AdwaitaBg,
    onBackground = AdwaitaText,
    surface = AdwaitaBg,
    onSurface = AdwaitaText,
    surfaceVariant = AdwaitaSurface,
    onSurfaceVariant = AdwaitaTextDim,
    outline = CardBorder,
    outlineVariant = CardBorder,
    error = AccentRed,
    onError = Color.White,
    errorContainer = Color(0xFF3D1A1A),
    onErrorContainer = Color(0xFFF0A8A8),
)

private val AdwaitaLight = lightColorScheme(
    primary = AccentBlue,
    onPrimary = Color.White,
    primaryContainer = Color(0xFFD8E4F8),
    onPrimaryContainer = Color(0xFF1A3A5C),
    secondary = AccentGreen,
    onSecondary = Color.White,
    secondaryContainer = Color(0xFFD8ECD8),
    onSecondaryContainer = Color(0xFF1A3320),
    background = Color(0xFFF6F5F4),
    onBackground = Color(0xFF2E2E2E),
    surface = Color(0xFFF6F5F4),
    onSurface = Color(0xFF2E2E2E),
    surfaceVariant = Color.White,
    onSurfaceVariant = Color(0xFF5E5C64),
    outline = Color(0xFFD5D3CE),
    outlineVariant = Color(0xFFE5E3DE),
    error = AccentRed,
    onError = Color.White,
    errorContainer = Color(0xFFF8D8D8),
    onErrorContainer = Color(0xFF3D1A1A),
)

private val Sans = FontFamily.Default

private val AdwaitaTypography = Typography(
    headlineLarge = TextStyle(fontFamily = Sans, fontWeight = FontWeight.Bold, fontSize = 28.sp, lineHeight = 34.sp, letterSpacing = 0.sp),
    titleLarge = TextStyle(fontFamily = Sans, fontWeight = FontWeight.SemiBold, fontSize = 18.sp, lineHeight = 24.sp, letterSpacing = 0.sp),
    bodyLarge = TextStyle(fontFamily = Sans, fontWeight = FontWeight.Normal, fontSize = 14.sp, lineHeight = 20.sp),
    bodyMedium = TextStyle(fontFamily = Sans, fontWeight = FontWeight.Normal, fontSize = 13.sp, lineHeight = 18.sp),
    bodySmall = TextStyle(fontFamily = Sans, fontWeight = FontWeight.Normal, fontSize = 11.sp, lineHeight = 15.sp),
    labelLarge = TextStyle(fontFamily = Sans, fontWeight = FontWeight.SemiBold, fontSize = 12.sp, lineHeight = 16.sp, letterSpacing = 0.sp),
    labelMedium = TextStyle(fontFamily = Sans, fontWeight = FontWeight.Medium, fontSize = 11.sp, lineHeight = 14.sp, letterSpacing = 0.sp),
)

@Composable
fun PhantomBootTheme(
    darkTheme: Boolean = true,
    dynamicColor: Boolean = false,
    content: @Composable () -> Unit,
) {
    val colorScheme = when {
        dynamicColor && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S -> {
            val context = LocalContext.current
            if (darkTheme) dynamicDarkColorScheme(context) else dynamicLightColorScheme(context)
        }
        darkTheme -> AdwaitaDark
        else -> AdwaitaLight
    }
    MaterialTheme(colorScheme = colorScheme, typography = AdwaitaTypography, content = content)
}

// Backward compat aliases used elsewhere
val TerminalGreen = AccentGreen
val TerminalDim = AdwaitaTextDim
val TerminalBg = AdwaitaBg
val TerminalPanel = AdwaitaSurface
val TerminalPanel2 = AdwaitaSurface2