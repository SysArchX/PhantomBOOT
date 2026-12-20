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

// Paleta pura preta estilo MIUI (Xiaomi): fundo preto, cards escuros, acento laranja MIUI.
val StatusGreen = Color(0xFF10B981)
val StatusRed = Color(0xFFEF4444)
val CardBorder = Color(0xFF2C2C2E)
private val MiuiOrange = Color(0xFFFF6900)
private val MiuiBlue = Color(0xFF2979FF)
private val MiuiBg = Color(0xFF000000)
private val MiuiCard = Color(0xFF1C1C1E)
private val MiuiCard2 = Color(0xFF2C2C2E)
private val MiuiBorder = Color(0xFF3A3A3C)
private val MiuiText = Color(0xFFFFFFFF)
private val MiuiTextDim = Color(0xFF999999)

private val PhantomDark = darkColorScheme(
    primary = MiuiOrange,
    onPrimary = Color(0xFFFFFFFF),
    primaryContainer = Color(0xFF331A00),
    onPrimaryContainer = Color(0xFFFFD9B0),
    secondary = MiuiBlue,
    onSecondary = Color(0xFFFFFFFF),
    secondaryContainer = MiuiCard2,
    onSecondaryContainer = Color(0xFFD7E0F0),
    tertiary = MiuiBlue,
    onTertiary = Color(0xFFFFFFFF),
    tertiaryContainer = Color(0xFF0B2A3A),
    onTertiaryContainer = Color(0xFFB9E8FF),
    background = MiuiBg,
    onBackground = MiuiText,
    surface = MiuiBg,
    onSurface = MiuiText,
    surfaceVariant = MiuiCard,
    onSurfaceVariant = MiuiTextDim,
    outline = MiuiBorder,
    outlineVariant = MiuiBorder,
    error = StatusRed,
    onError = Color(0xFFFFFFFF),
    errorContainer = Color(0xFF3A1515),
    onErrorContainer = Color(0xFFFFDADA),
)

private val PhantomLight = lightColorScheme(
    primary = Color(0xFFFF6900),
    onPrimary = Color.White,
    primaryContainer = Color(0xFFFFE0CC),
    onPrimaryContainer = Color(0xFF331A00),
    secondary = Color(0xFF2979FF),
    onSecondary = Color.White,
    secondaryContainer = Color(0xFFE3F2FD),
    onSecondaryContainer = Color(0xFF0B2A3A),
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