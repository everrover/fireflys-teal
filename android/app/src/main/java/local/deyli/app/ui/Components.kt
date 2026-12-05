package local.deyli.app.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import local.deyli.app.DeyliProtocol

val ButtonShape = RoundedCornerShape(5.dp)
val CardShape = RoundedCornerShape(7.dp)

@Composable
fun Panel(modifier: Modifier = Modifier, alert: Boolean = false, content: @Composable ColumnScope.() -> Unit) {
    val p = LocalPalette.current
    Column(
        modifier.fillMaxWidth().clip(CardShape).background(if (alert) p.dangerBg else p.paper).border(1.dp, if (alert) p.dangerLine else p.line, CardShape).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp), content = content,
    )
}

@Composable
fun Heading(title: String, description: String? = null, actions: @Composable RowScope.() -> Unit = {}) {
    val p = LocalPalette.current
    Row(Modifier.fillMaxWidth().padding(bottom = 12.dp), verticalAlignment = Alignment.Top) {
        Column(Modifier.weight(1f)) {
            Text(title, color = p.ink, fontSize = 26.sp, fontWeight = FontWeight.Bold)
            if (description != null) Text(description, color = p.muted, fontSize = 14.sp, modifier = Modifier.padding(top = 4.dp))
        }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), content = actions)
    }
}

@Composable
fun Label(text: String, color: Color? = null) = Text(text.uppercase(), color = color ?: LocalPalette.current.subtle, fontFamily = Mono, fontSize = 11.sp, letterSpacing = 1.sp)

@Composable
fun Small(text: String, color: Color? = null, modifier: Modifier = Modifier) = Text(text, color = color ?: LocalPalette.current.muted, fontSize = 13.sp, modifier = modifier)

enum class Tone { Plain, Ok, Accent, Danger }

@Composable
fun Tag(text: String, tone: Tone = Tone.Plain) {
    val p = LocalPalette.current
    val (fg, bg, line) = when (tone) {
        Tone.Ok -> Triple(p.ok, p.surface, p.line)
        Tone.Accent -> Triple(p.emphasis, p.highlight, p.highlightLine)
        Tone.Danger -> Triple(p.danger, p.dangerBg, p.dangerLine)
        Tone.Plain -> Triple(p.muted, p.surface, p.line)
    }
    Text(text, color = fg, fontFamily = Mono, fontSize = 11.sp, modifier = Modifier.clip(ButtonShape).background(bg).border(1.dp, line, ButtonShape).padding(horizontal = 7.dp, vertical = 3.dp))
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun Tags(content: @Composable () -> Unit) = FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) { content() }

@Composable
fun PrimaryButton(text: String, modifier: Modifier = Modifier, enabled: Boolean = true, onClick: () -> Unit) {
    val p = LocalPalette.current
    Button(onClick, modifier.heightIn(min = 44.dp), enabled = enabled, shape = ButtonShape, contentPadding = PaddingValues(horizontal = 16.dp),
        colors = ButtonDefaults.buttonColors(containerColor = p.primaryFill, contentColor = p.buttonInk, disabledContainerColor = p.surface, disabledContentColor = p.subtle)) { Text(text, fontWeight = FontWeight.Bold) }
}

@Composable
fun SecondaryButton(text: String, modifier: Modifier = Modifier, enabled: Boolean = true, danger: Boolean = false, onClick: () -> Unit) {
    val p = LocalPalette.current
    OutlinedButton(onClick, modifier.heightIn(min = 44.dp), enabled = enabled, shape = ButtonShape, contentPadding = PaddingValues(horizontal = 14.dp),
        border = BorderStroke(1.dp, if (danger) p.dangerLine else p.line),
        colors = ButtonDefaults.outlinedButtonColors(containerColor = if (danger) p.dangerBg else p.surface, contentColor = if (danger) p.danger else p.ink, disabledContentColor = p.subtle)) { Text(text) }
}

@Composable
fun QuietButton(text: String, onClick: () -> Unit) {
    TextButton(onClick, Modifier.heightIn(min = 44.dp), shape = ButtonShape) { Text(text, color = LocalPalette.current.emphasis) }
}

@Composable
fun Field(value: String, onChange: (String) -> Unit, label: String, modifier: Modifier = Modifier, number: Boolean = false, placeholder: String? = null, mono: Boolean = false) {
    val p = LocalPalette.current
    OutlinedTextField(
        value, onChange, modifier.fillMaxWidth(), singleLine = true, label = { Text(label) }, placeholder = placeholder?.let { { Text(it, color = p.subtle) } },
        shape = ButtonShape, textStyle = TextStyle(color = p.ink, fontFamily = if (mono) Mono else null, fontSize = 16.sp),
        keyboardOptions = KeyboardOptions(keyboardType = if (number) KeyboardType.Number else KeyboardType.Text),
        colors = OutlinedTextFieldDefaults.colors(focusedBorderColor = p.emphasis, unfocusedBorderColor = p.line, focusedContainerColor = p.input, unfocusedContainerColor = p.input, focusedLabelColor = p.emphasis, unfocusedLabelColor = p.muted, cursorColor = p.emphasis),
    )
}

/** Thin progress bar in the accent colour. */
@Composable
fun Progress(fraction: Float, danger: Boolean = false) {
    val p = LocalPalette.current
    Box(Modifier.fillMaxWidth().heightIn(min = 6.dp, max = 6.dp).clip(ButtonShape).background(p.surface)) {
        Box(Modifier.fillMaxWidth(fraction.coerceIn(0f, 1f)).fillMaxHeight().background(if (danger) p.danger else p.primaryFill))
    }
}

@Composable
fun Empty(symbol: String, title: String, text: String) {
    val p = LocalPalette.current
    Column(Modifier.fillMaxWidth().clip(CardShape).border(1.dp, p.line, CardShape).padding(28.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(symbol, color = p.emphasis, fontSize = 30.sp)
        Text(title, color = p.ink, fontWeight = FontWeight.Bold, fontSize = 17.sp)
        Text(text, color = p.muted, fontSize = 14.sp)
    }
}

@Composable
fun Warning(text: String) {
    val p = LocalPalette.current
    Text(text, color = p.danger, fontSize = 14.sp, modifier = Modifier.fillMaxWidth().clip(CardShape).background(p.dangerBg).border(1.dp, p.dangerLine, CardShape).padding(12.dp))
}

val STATE_LABEL = mapOf(
    "connecting" to "Connecting", "awaiting-receiver" to "Waiting for receiver", "sending" to "Sending", "interrupted" to "Interrupted", "completed" to "Completed",
    "partial" to "Partly sent", "failed" to "Failed", "rejected" to "Declined", "cancelled" to "Cancelled", "verifying" to "Verifying", "awaiting-user" to "Needs your answer",
    "accepted" to "Receiving", "expired" to "Expired",
)
fun stateTone(state: String) = when (state) { "completed" -> Tone.Ok; "failed", "rejected", "cancelled", "expired", "partial", "interrupted" -> Tone.Danger; else -> Tone.Accent }

val DEVICE_KIND = mapOf("ios" to "iPhone", "ipados" to "iPad", "android" to "Android", "macos" to "Mac", "windows" to "Windows PC", "linux" to "Linux")

fun shortFp(fp: String) = DeyliProtocol.shortFingerprint(fp)

fun formatDuration(seconds: Double): String = when {
    !seconds.isFinite() || seconds <= 0 -> ""
    seconds < 60 -> "${kotlin.math.ceil(seconds).toInt()} s"
    seconds < 3600 -> "${(seconds / 60).toInt()} min ${(seconds % 60).toInt()} s"
    else -> "${(seconds / 3600).toInt()} h ${((seconds % 3600) / 60).toInt()} min"
}

// ---------- QR code and clipboard ----------

/** The QR code for a share, drawn on the phone with ZXing. Always dark modules on white, so any camera reads it in dark mode too. */
@Composable
fun QrImage(text: String, size: Int = 200) {
    val bitmap = androidx.compose.runtime.remember(text) {
        runCatching {
            val matrix = com.google.zxing.qrcode.QRCodeWriter().encode(text, com.google.zxing.BarcodeFormat.QR_CODE, 0, 0,
                mapOf(com.google.zxing.EncodeHintType.ERROR_CORRECTION to com.google.zxing.qrcode.decoder.ErrorCorrectionLevel.M, com.google.zxing.EncodeHintType.MARGIN to 1))
            val pixels = IntArray(matrix.width * matrix.height) { i -> if (matrix.get(i % matrix.width, i / matrix.width)) android.graphics.Color.BLACK else android.graphics.Color.WHITE }
            android.graphics.Bitmap.createBitmap(pixels, matrix.width, matrix.height, android.graphics.Bitmap.Config.ARGB_8888).asImageBitmap()
        }.getOrNull()
    }
    Box(Modifier.size((size + 12).dp).clip(CardShape).background(Color.White).padding(6.dp).semantics { contentDescription = "QR code for the receiver to scan" }) {
        if (bitmap != null) androidx.compose.foundation.Image(bitmap, null, Modifier.fillMaxSize(), filterQuality = FilterQuality.None)
    }
}

/** Copies text; on Android 13+ the system shows its own confirmation, and the text is marked sensitive (it may be a password). */
fun copyText(context: android.content.Context, text: String, notify: (String) -> Unit) {
    val manager = context.getSystemService(android.content.ClipboardManager::class.java) ?: return notify("Copy did not work here; select the text instead.")
    val clip = android.content.ClipData.newPlainText("fileER message", text)
    clip.description.extras = android.os.PersistableBundle().apply { putBoolean("android.content.extra.IS_SENSITIVE", true) }
    manager.setPrimaryClip(clip)
    if (android.os.Build.VERSION.SDK_INT < 33) notify("Copied.")
}
