package app.subwallet.ui

import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import app.subwallet.SubWalletApp
import app.subwallet.core.Hex

/** The iOS app's palette. */
data class Palette(
    val dark: Boolean,
    val accent: Color,
    val grouped: Color,
    val wallet: Color,
    val cell: Color,
    val fill: Color,
    val faint: Color,
    val due: Color,
    val danger: Color,
    val primary: Color,
    val secondary: Color,
    val separator: Color,
)

fun palette(dark: Boolean) = Palette(
    dark = dark,
    accent = if (dark) Color(0xFF0A84FF) else Color(0xFF0A66E0),
    grouped = if (dark) Color.Black else Color(0xFFF2F2F7),
    wallet = if (dark) Color.Black else Color.White,
    cell = if (dark) Color(0xFF1C1C1E) else Color.White,
    fill = Color(118, 118, 128).copy(alpha = if (dark) 0.24f else 0.12f),
    faint = if (dark) Color(0xFF48484A) else Color(0xFFC7C7CC),
    due = if (dark) Color(0xFFFF9F0A) else Color(0xFFFF9500),
    danger = if (dark) Color(0xFFFF453A) else Color(0xFFD70015),
    primary = if (dark) Color.White else Color.Black,
    secondary = if (dark) Color(0x99EBEBF5) else Color(0x993C3C43),
    separator = if (dark) Color(0x33FFFFFF) else Color(0x1F000000),
)

val LocalPalette = staticCompositionLocalOf { palette(false) }

@Composable
fun SWTheme(dark: Boolean, content: @Composable () -> Unit) {
    val p = palette(dark)
    val scheme = if (dark) darkColorScheme(
        primary = p.accent, background = Color.Black, surface = Color(0xFF1C1C1E), onSurface = Color.White,
        surfaceContainerLow = Color(0xFF1C1C1E), surfaceContainer = Color(0xFF1C1C1E), surfaceContainerHigh = Color(0xFF2C2C2E),
    ) else lightColorScheme(
        primary = p.accent, background = Color.White, surface = Color.White, onSurface = Color.Black,
        surfaceContainerLow = Color(0xFFF2F2F7), surfaceContainer = Color.White, surfaceContainerHigh = Color.White,
    )
    CompositionLocalProvider(LocalPalette provides p) {
        MaterialTheme(colorScheme = scheme, content = content)
    }
}

fun hexColor(hex: String): Color = Color(Hex.argb(hex))

@Composable
fun app(): SubWalletApp = LocalContext.current.applicationContext as SubWalletApp
