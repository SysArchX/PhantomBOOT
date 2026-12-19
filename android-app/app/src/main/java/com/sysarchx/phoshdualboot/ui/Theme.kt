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

// Paleta PhantomBOOT: ciano + âmbar sobre azul-marinho profundo.
private val PhantomCyan = Color(0xFF22D3EE)
private val PhantomAmber = Color(0xFFF59E0B)
private val PhantomNavy = Color(0xFF0B1220)
private val PhantomNavySoft = Color(0xFF111A2E)

private val PhantomDark = darkColorScheme(
    primary = PhantomCyan,
    onPrimary = Color(0xFF00363D),
    primaryContainer = Color(0xFF0E3A45),
    onPrimaryContainer = Color(0xFFA5F3FC),
    secondary = PhantomAmber,
    onSecondary = Color(0xFF3B2A00),
    secondaryContainer = Color(0xFF3B2F12),
    onSecondaryContainer = Color(0xFFFDE68A),
    background = PhantomNavy,
    onBackground = Color(0xFFE6EDF7),
    surface = PhantomNavy,
    onSurface = Color(0xFFE6EDF7),
    surfaceVariant = PhantomNavySoft,
    onSurfaceVariant = Color(0xFF9FB0C8),
    outline = Color(0xFF2A3A55),
    outlineVariant = Color(0xFF1E2A40),
    error = Color(0xFFFF6B6B),
    onError = Color(0xFF2A0000),
    errorContainer = Color(0xFF3A1A1A),
    onErrorContainer = Color(0xFFFFDAD6),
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
    darkTheme: Boolean = isSystemInDarkTheme(),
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
