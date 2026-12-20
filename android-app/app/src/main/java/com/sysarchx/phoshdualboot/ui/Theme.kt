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

// Paleta Hacker/CyberPunk sem neon: preto carvao, cinza terminal,
// acento ambar queimado e verde/teal discretos.
val StatusGreen = Color(0xFF3FB950)
val StatusRed = Color(0xFFD9534F)
val CardBorder = Color(0xFF2A2A2A)
val AccentAmber = Color(0xFFD98A2B)
val AccentTeal = Color(0xFF4A9E8F)
val TerminalGreen = Color(0xFF7EE787)
val TerminalDim = Color(0xFF8A8A8A)
val TerminalBg = Color(0xFF0A0A0A)
val TerminalPanel = Color(0xFF111111)
val TerminalPanel2 = Color(0xFF161616)

private val PhantomDark = darkColorScheme(
    primary = AccentAmber,
    onPrimary = Color(0xFF0A0A0A),
    primaryContainer = Color(0xFF2A1D0C),
    onPrimaryContainer = Color(0xFFF0C48A),
    secondary = AccentTeal,
    onSecondary = Color(0xFF0A0A0A),
    secondaryContainer = Color(0xFF14211F),
    onSecondaryContainer = Color(0xFFB8DED6),
    tertiary = AccentTeal,
    onTertiary = Color(0xFF0A0A0A),
    tertiaryContainer = Color(0xFF14211F),
    onTertiaryContainer = Color(0xFFB8DED6),
    background = TerminalBg,
    onBackground = Color(0xFFE6E6E6),
    surface = TerminalBg,
    onSurface = Color(0xFFE6E6E6),
    surfaceVariant = TerminalPanel,
    onSurfaceVariant = TerminalDim,
    outline = CardBorder,
    outlineVariant = CardBorder,
    error = StatusRed,
    onError = Color(0xFF0A0A0A),
    errorContainer = Color(0xFF2A1212),
    onErrorContainer = Color(0xFFF0B8B8),
)

private val PhantomLight = lightColorScheme(
    primary = Color(0xFF9A5B12),
    onPrimary = Color.White,
    primaryContainer = Color(0xFFF5E3CC),
    onPrimaryContainer = Color(0xFF2A1D0C),
    secondary = Color(0xFF2F6F64),
    onSecondary = Color.White,
    secondaryContainer = Color(0xFFD8EDE8),
    onSecondaryContainer = Color(0xFF10211E),
    background = Color(0xFFF2F2F0),
    onBackground = Color(0xFF111111),
    surface = Color(0xFFF2F2F0),
    onSurface = Color(0xFF111111),
    surfaceVariant = Color(0xFFFFFFFF),
    onSurfaceVariant = Color(0xFF555555),
    outline = Color(0xFFCCCCCC),
    outlineVariant = Color(0xFFDDDDDD),
    error = Color(0xFFB3261E),
    onError = Color.White,
    errorContainer = Color(0xFFF9DEDC),
    onErrorContainer = Color(0xFF410002),
)

private val Mono = FontFamily.Monospace

private val PhantomTypography = Typography(
    headlineLarge = TextStyle(fontFamily = Mono, fontWeight = FontWeight.Bold, fontSize = 28.sp, lineHeight = 34.sp, letterSpacing = 1.sp),
    titleLarge = TextStyle(fontFamily = Mono, fontWeight = FontWeight.Bold, fontSize = 18.sp, lineHeight = 24.sp, letterSpacing = 0.5.sp),
    bodyLarge = TextStyle(fontFamily = Mono, fontWeight = FontWeight.Normal, fontSize = 14.sp, lineHeight = 20.sp),
    bodyMedium = TextStyle(fontFamily = Mono, fontWeight = FontWeight.Normal, fontSize = 13.sp, lineHeight = 18.sp),
    bodySmall = TextStyle(fontFamily = Mono, fontWeight = FontWeight.Normal, fontSize = 11.sp, lineHeight = 15.sp),
    labelLarge = TextStyle(fontFamily = Mono, fontWeight = FontWeight.Bold, fontSize = 12.sp, lineHeight = 16.sp, letterSpacing = 1.sp),
    labelMedium = TextStyle(fontFamily = Mono, fontWeight = FontWeight.Medium, fontSize = 11.sp, lineHeight = 14.sp, letterSpacing = 0.5.sp),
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
        darkTheme -> PhantomDark
        else -> PhantomLight
    }
    MaterialTheme(colorScheme = colorScheme, typography = PhantomTypography, content = content)
}
