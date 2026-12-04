package local.deyli.app.ui

import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontFamily

/** Semantic tokens from styles/tokens.css and lib/accents.js (keep in sync with those and ios/Deyli/Theme.swift). */
@Immutable
data class Palette(
    val isDark: Boolean, val accent: String,
    val ink: Color, val canvas: Color, val paper: Color, val surface: Color, val input: Color, val line: Color, val muted: Color, val subtle: Color,
    val blue: Color, val emphasis: Color, val emphasisHover: Color, val highlight: Color, val highlightLine: Color, val buttonInk: Color,
    val sidebar: Color, val sidebarInk: Color, val sidebarMuted: Color, val danger: Color, val dangerBg: Color, val dangerLine: Color, val ok: Color,
) {
    /** Primary buttons: the accent in dark mode, blue (or the accent fill) in light mode. */
    val primaryFill get() = if (isDark) emphasis else blue

    companion object {
        private fun c(hex: Long) = Color(0xFF000000 or hex)

        val dark = Palette(true, "auto", c(0xE8EDF3), c(0x101317), c(0x171C22), c(0x1E252D), c(0x12171D), c(0x35404D), c(0xA1ADBB), c(0x8493A5),
            c(0x00B8FF), c(0xFF7A2B), c(0xFF9454), c(0x30231B), c(0x885334), c(0x101317), c(0x0B0E12), c(0xE8EDF3), c(0xA1ADBB), c(0xFFB1A1), c(0x351E1A), c(0x8C4C40), c(0x3DDC84))
        val light = Palette(false, "auto", c(0x111111), c(0xF3F3ED), c(0xFFFFFF), c(0xEAEAE3), c(0xFFFFFF), c(0xCECEC5), c(0x62675F), c(0x72786F),
            c(0x00B8FF), c(0x006B96), c(0x005475), c(0xE7F6FF), c(0x9BD8F1), c(0x101317), c(0x0B0E12), c(0xE8EDF3), c(0xA1ADBB), c(0xA43108), c(0xFFF0E7), c(0xE6AE97), c(0x1A7A43))

        /** The dark or light palette with an accent from Settings › Display, like `[data-accent]` on the web. `auto` changes nothing. */
        fun make(dark: Boolean, accentId: String): Palette {
            val base = if (dark) Palette.dark else Palette.light
            val accent = ACCENTS.firstOrNull { it.id == accentId } ?: return base
            if (accent.id == "auto") return base
            val v = if (dark) accent.dark else accent.light
            return base.copy(accent = accent.id, emphasis = c(v.emphasis), emphasisHover = c(v.emphasisHover), blue = c(v.fill), highlight = c(v.highlight), highlightLine = c(v.highlightLine))
        }
    }
}

class AccentShade(val emphasis: Long, val emphasisHover: Long, val fill: Long, val highlight: Long, val highlightLine: Long)
class Accent(val id: String, val label: String, val dark: AccentShade, val light: AccentShade)

val ACCENTS = listOf(
    Accent("auto", "Auto", AccentShade(0xff7a2b, 0xff9454, 0xff7a2b, 0x30231b, 0x885334), AccentShade(0x006b96, 0x005475, 0x00b8ff, 0xe7f6ff, 0x9bd8f1)),
    Accent("pink", "Pink", AccentShade(0xff5fa8, 0xff86be, 0xff5fa8, 0x35192a, 0x8c3d64), AccentShade(0xb0246a, 0x8e1c55, 0xff6fb0, 0xffeaf4, 0xf3b2d2)),
    Accent("yellow", "Yellow", AccentShade(0xffd23f, 0xffdd6b, 0xffd23f, 0x332b12, 0x8a7329), AccentShade(0x8a6a00, 0x6e5400, 0xffd23f, 0xfff8dc, 0xecd681)),
    Accent("blue", "Blue", AccentShade(0x4cc3ff, 0x7ad2ff, 0x00b8ff, 0x13293a, 0x2f6f94), AccentShade(0x006b96, 0x005475, 0x00b8ff, 0xe7f6ff, 0x9bd8f1)),
    Accent("orange", "Orange", AccentShade(0xff7a2b, 0xff9454, 0xff7a2b, 0x30231b, 0x885334), AccentShade(0xb4500f, 0x8f3f0b, 0xff8a3d, 0xfff1e6, 0xf2c29f)),
    Accent("green", "Green", AccentShade(0x3ddc84, 0x6be59f, 0x3ddc84, 0x15301f, 0x2f7a4c), AccentShade(0x1a7a43, 0x135f34, 0x3ddc84, 0xe6f7ec, 0xa6dcb9)),
    Accent("gray", "Gray", AccentShade(0xb8c2cf, 0xced6e0, 0xb8c2cf, 0x252b33, 0x56606c), AccentShade(0x4b5563, 0x374151, 0xc5ccd5, 0xeef0f2, 0xc5cad1)),
    Accent("white", "White", AccentShade(0xffffff, 0xe6e9ee, 0xf4f6f8, 0x262c34, 0x69737f), AccentShade(0x1f2328, 0x000000, 0xe3e6ea, 0xececea, 0xbdbdb6)),
)

val LocalPalette = staticCompositionLocalOf { Palette.dark }

/** Labels use a monospace face (Consolas on the web, Menlo on iOS). */
val Mono = FontFamily.Monospace

@Composable
fun FileerTheme(palette: Palette, content: @Composable () -> Unit) {
    val scheme = if (palette.isDark) darkColorScheme(primary = palette.primaryFill, onPrimary = palette.buttonInk, background = palette.canvas, onBackground = palette.ink, surface = palette.paper, onSurface = palette.ink, surfaceVariant = palette.surface, onSurfaceVariant = palette.muted, outline = palette.line, error = palette.danger)
    else lightColorScheme(primary = palette.primaryFill, onPrimary = palette.buttonInk, background = palette.canvas, onBackground = palette.ink, surface = palette.paper, onSurface = palette.ink, surfaceVariant = palette.surface, onSurfaceVariant = palette.muted, outline = palette.line, error = palette.danger)
    androidx.compose.runtime.CompositionLocalProvider(LocalPalette provides palette) { MaterialTheme(colorScheme = scheme, content = content) }
}
