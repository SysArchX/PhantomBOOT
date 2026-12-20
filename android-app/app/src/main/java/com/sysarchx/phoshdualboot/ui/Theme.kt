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
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp

// Paleta PhantomBOOT Dark OLED de alto contraste.
val StatusGreen = Color(0xFF10B981)
val StatusRed = Color(0xFFEF4444)
val CardBorder = Color(0xFF283142)
private val HyperBlue = Color(0xFF2979FF)
private val HyperBlueLight = Color(0xFF38BDF8)
private val HyperOrange = Color(0xFFFF6900)
private val HyperBg = Color(0xFF0A0C10)
private val HyperCard = Color(0xFF141821)
private val HyperCard2 = Color(0xFF1C222E)
private val HyperBorder = Color(0xFF283142)
private val HyperText = Color(0xFFF8FAFC)
private val HyperTextDim = Color(0xFF94A3B8)

private val PhantomDark = darkColorScheme(
    primary = HyperBlue,
    onPrimary = Color(0xFF001A3D),
    primaryContainer = Color(0xFF0B2A3A),
    onPrimaryContainer = Color(0xFFB9E8FF),
    secondary = HyperTextDim,
    onSecondary = Color(0xFF0A0C10),
    secondaryContainer = Color(0xFF1C222E),
    onSecondaryContainer = Color(0xFFD7E0F0),
    tertiary = HyperOrange,
    onTertiary = Color(0xFF1F0A00),
    tertiaryContainer = Color(0xFF2A1500),
    onTertiaryContainer = Color(0xFFFFD9B0),
    background = HyperBg,
    onBackground = HyperText,
    surface = HyperBg,
    onSurface = HyperText,
    surfaceVariant = HyperCard,
    onSurfaceVariant = HyperTextDim,
    outline = HyperBorder,
    outlineVariant = HyperBorder,
    error = StatusRed,
    onError = Color(0xFF1F0505),
    errorContainer = Color(0xFF3A1515),
    onErrorContainer = Color(0xFFFFDADA),
)

private val PhantomLight = lightColorScheme(
    primary = Color(0xFF0891B2),
    onPrimary = Color.White,
    primaryContainer = Color(0xFFCFFAFE),
    onPrimaryContainer = Color(0xFF083344),
    secondary = Color(0xFFD97706),
    onSecondary = Color.White,
    secondaryContainer = Color(0xFFFEF3C7),
    onSecondaryContainer = Color(0xFF451A03),
    background = Color(0xFFF4F7FB),
    onBackground = Color(0xFF0B1220),
    surface = Color(0xFFF4F7FB),
    onSurface = Color(0xFF0B1220),
    surfaceVariant = Color(0xFFFFFFFF),
    onSurfaceVariant = Color(0xFF475569),
    outline = Color(0xFFCBD5E1),
    outlineVariant = Color(0xFFE2E8F0),
    error = Color(0xFFD93025),
    onError = Color.White,
    errorContainer = Color(0xFFFBEAEA),
    onErrorContainer = Color(0xFF410002),
)

private val PhantomTypography = Typography(
    headlineLarge = TextStyle(fontFamily = FontFamily.SansSerif, fontWeight = FontWeight.Bold, fontSize = 32.sp, lineHeight = 40.sp),
    titleLarge = TextStyle(fontFamily = FontFamily.SansSerif, fontWeight = FontWeight.SemiBold, fontSize = 20.sp, lineHeight = 26.sp),
    bodyLarge = TextStyle(fontFamily = FontFamily.SansSerif, fontWeight = FontWeight.Normal, fontSize = 16.sp, lineHeight = 22.sp),
    bodyMedium = TextStyle(fontFamily = FontFamily.SansSerif, fontWeight = FontWeight.Normal, fontSize = 14.sp, lineHeight = 20.sp),
    labelLarge = TextStyle(fontFamily = FontFamily.SansSerif, fontWeight = FontWeight.SemiBold, fontSize = 13.sp, lineHeight = 18.sp),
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
