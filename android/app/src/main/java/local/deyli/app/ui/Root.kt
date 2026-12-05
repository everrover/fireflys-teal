package local.deyli.app.ui

import android.content.Intent
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.isImeVisible
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import android.app.Activity
import androidx.compose.runtime.SideEffect
import androidx.compose.ui.platform.LocalView
import androidx.core.view.WindowCompat
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import local.deyli.app.DeviceView
import local.deyli.app.Engine

/** What the screens need from the app: the engine plus small UI helpers. */
class AppActions(
    val engine: Engine,
    val notify: (String) -> Unit,
    val openSend: (DeviceView) -> Unit,
    val openText: (DeviceView) -> Unit,
    val review: (String) -> Unit,
    val go: (String) -> Unit,
    val setDisplay: (dark: Boolean, accent: String) -> Unit,
)

private val VIEWS = listOf("devices" to "Devices", "transfers" to "Transfers", "history" to "History", "settings" to "Settings")
private val ICONS = mapOf("devices" to "▭", "transfers" to "⇅", "history" to "↺", "settings" to "⚙")

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun FileerRoot(engine: Engine, shared: List<Uri>, clearShared: () -> Unit) {
    val snapshot by engine.state.collectAsStateWithLifecycle()
    var dark by remember { mutableStateOf(engine.settings.theme != "light") }
    var accent by remember { mutableStateOf(engine.settings.accent) }
    var view by rememberSaveable { mutableStateOf("devices") }
    var sendTo by remember { mutableStateOf<DeviceView?>(null) }
    var textTo by remember { mutableStateOf<DeviceView?>(null) }
    var toast by remember { mutableStateOf("") }
    val dismissed = remember { mutableStateListOf<String>() }
    val scope = rememberCoroutineScope()
    val context = LocalContext.current

    LaunchedEffect(toast) { if (toast.isNotEmpty()) { delay(4500); toast = "" } }

    val actions = AppActions(
        engine = engine,
        notify = { message -> scope.launch { toast = message } },
        openSend = { sendTo = it },
        openText = { textTo = it },
        review = { id -> dismissed.remove(id) },
        go = { view = it },
        setDisplay = { d, a -> dark = d; accent = a; engine.settings.theme = if (d) "dark" else "light"; engine.settings.accent = a },
    )

    // Send: pick documents or a folder tree with the system picker; keep read access while the transfer runs.
    val sendFiles: (DeviceView, List<Uri>, List<Uri>, () -> Unit) -> Unit = { device, documents, folders, onSent ->
        for (uri in documents + folders) runCatching { context.contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION) }
        engine.send(device.key, documents, folders) { error ->
            scope.launch(Dispatchers.Main) {
                if (error != null) toast = error else { onSent(); toast = "Offer sent. Read the code to the receiver."; view = "transfers" }
            }
        }
    }
    val pickFiles = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris -> val device = sendTo; sendTo = null; if (device != null && uris.isNotEmpty()) sendFiles(device, uris, emptyList()) {} }
    val pickFolder = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocumentTree()) { uri -> val device = sendTo; sendTo = null; if (device != null && uri != null) sendFiles(device, emptyList(), listOf(uri)) {} }

    val palette = Palette.make(dark, accent)
    // Status and navigation bar icons follow the app theme, not the system one.
    val view_ = LocalView.current
    if (!view_.isInEditMode) SideEffect {
        val window = (view_.context as? Activity)?.window ?: return@SideEffect
        WindowCompat.getInsetsController(window, view_).apply { isAppearanceLightStatusBars = !dark; isAppearanceLightNavigationBars = !dark }
    }
    val keyboardUp = WindowInsets.isImeVisible
    FileerTheme(palette) {
        val p = LocalPalette.current
        BoxWithConstraints(Modifier.fillMaxSize().background(p.canvas)) {
            val wide = maxWidth >= 700.dp
            Row(Modifier.fillMaxSize()) {
                if (wide) Sidebar(view, snapshot.transfers.count { it.live }, snapshot.peer, snapshot.port) { view = it }
                Column(Modifier.weight(1f).fillMaxHeight().background(p.canvas).imePadding()) {
                    TopBar(snapshot.emoji, snapshot.name, "${snapshot.addresses.firstOrNull() ?: "no network"}:${snapshot.port}", wide)
                    Box(Modifier.weight(1f).fillMaxWidth()) {
                        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp, vertical = 18.dp).widthIn(max = 1000.dp)) {
                            when {
                                snapshot.startupError.isNotEmpty() -> Empty("!", "fileER could not start", snapshot.startupError)
                                !snapshot.ready -> Small("LOADING…")
                                else -> {
                                    if (snapshot.peer == "error") { RetryWarning(snapshot.peerError, snapshot.retryAt) { engine.retryNetworking() }; Spacer(Modifier.heightIn(min = 12.dp)) }
                                    if (shared.isNotEmpty() && view == "devices") { SharedBanner(shared.size, clearShared); Spacer(Modifier.heightIn(min = 12.dp)) }
                                    when (view) {
                                        "devices" -> DevicesScreen(snapshot, actions)
                                        "transfers" -> TransfersScreen(snapshot, actions)
                                        "history" -> HistoryScreen(snapshot, actions)
                                        else -> SettingsScreen(snapshot, actions, dark, accent)
                                    }
                                }
                            }
                        }
                        if (toast.isNotEmpty()) Text(toast, color = p.canvas, modifier = Modifier.align(Alignment.BottomCenter).padding(16.dp).clip(ButtonShape).background(p.ink).padding(horizontal = 14.dp, vertical = 10.dp))
                    }
                    if (!wide && !keyboardUp) BottomBar(view, snapshot.transfers.count { it.live }) { view = it }
                }
            }
        }

        sendTo?.let { device ->
            SendDialog(device, shared.size,
                onFiles = { pickFiles.launch(arrayOf("*/*")) },
                onFolder = { pickFolder.launch(null) },
                onShared = { sendTo = null; sendFiles(device, shared, emptyList(), clearShared) },
                onDismiss = { sendTo = null })
        }
        textTo?.let { device -> TextDialog(device, actions) { textTo = null } }
        val incoming = snapshot.transfers.firstOrNull { it.direction == "in" && it.state == "awaiting-user" && it.id !in dismissed }
        if (incoming != null && sendTo == null && textTo == null) IncomingDialog(incoming, engine, actions) { dismissed.add(incoming.id) }
    }
}

@Composable
private fun TopBar(emoji: String, name: String, address: String, wide: Boolean) {
    val p = LocalPalette.current
    Row(Modifier.fillMaxWidth().background(p.paper).statusBarsPadding().padding(horizontal = 16.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
        if (!wide) { BrandMark(28); Spacer(Modifier.width(10.dp)) }
        Text(emoji, fontSize = 24.sp)
        Spacer(Modifier.width(10.dp))
        Column(Modifier.weight(1f)) {
            Text(name, color = p.ink, fontWeight = FontWeight.Bold, fontSize = 16.sp)
            Text("This device · $address", color = p.muted, fontFamily = Mono, fontSize = 11.sp)
        }
    }
    HorizontalDivider(color = p.line)
}

@Composable
fun BrandMark(size: Int) {
    val p = LocalPalette.current
    Box(Modifier.size(size.dp).clip(ButtonShape).background(p.primaryFill), contentAlignment = Alignment.Center) {
        Text("⇥", color = p.buttonInk, fontWeight = FontWeight.Bold, fontSize = (size * 0.6).sp)
    }
}

@Composable
private fun Sidebar(view: String, active: Int, peer: String, port: Int, onSelect: (String) -> Unit) {
    val p = LocalPalette.current
    Column(Modifier.width(210.dp).fillMaxHeight().background(p.sidebar).windowInsetsPadding(WindowInsets.safeDrawing).padding(12.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(bottom = 20.dp, top = 4.dp)) {
            BrandMark(30); Spacer(Modifier.width(10.dp)); Text("fileER", color = p.sidebarInk, fontWeight = FontWeight.Bold, fontSize = 19.sp)
        }
        Label("Share", p.sidebarMuted)
        Spacer(Modifier.heightIn(min = 8.dp))
        for ((id, label) in VIEWS) {
            if (id == "settings") HorizontalDivider(color = p.sidebarMuted.copy(alpha = 0.25f), modifier = Modifier.padding(vertical = 8.dp))
            val selected = view == id
            Row(Modifier.fillMaxWidth().heightIn(min = 44.dp).clip(ButtonShape).background(if (selected) p.highlight else p.sidebar).clickable { onSelect(id) }.padding(horizontal = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(ICONS[id] ?: "", color = if (selected) p.emphasis else p.sidebarMuted, fontSize = 17.sp, modifier = Modifier.width(26.dp))
                Text(label, color = if (selected) p.emphasis else p.sidebarInk, fontSize = 15.sp, modifier = Modifier.weight(1f))
                if (id == "transfers" && active > 0) Tag("$active", Tone.Accent)
            }
        }
        Spacer(Modifier.weight(1f))
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(8.dp).clip(CircleShape).background(if (peer == "listening") p.ok else if (peer == "error") p.danger else p.sidebarMuted))
            Spacer(Modifier.width(8.dp))
            Text(if (peer == "listening") "Receiving · port $port" else if (peer == "error") "Not receiving" else "Starting", color = p.sidebarMuted, fontSize = 12.sp, fontFamily = Mono)
        }
    }
}

@Composable
private fun BottomBar(view: String, active: Int, onSelect: (String) -> Unit) {
    val p = LocalPalette.current
    HorizontalDivider(color = p.line)
    Row(Modifier.fillMaxWidth().background(p.paper).navigationBarsPadding(), horizontalArrangement = Arrangement.SpaceEvenly) {
        for ((id, label) in VIEWS) {
            val selected = view == id
            Column(Modifier.weight(1f).heightIn(min = 56.dp).clickable { onSelect(id) }.padding(vertical = 8.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Text(ICONS[id] ?: "", color = if (selected) p.emphasis else p.muted, fontSize = 18.sp)
                Text(if (id == "transfers" && active > 0) "$label · $active" else label, color = if (selected) p.emphasis else p.muted, fontSize = 11.sp, fontFamily = Mono)
            }
        }
    }
}

@Composable
private fun SharedBanner(count: Int, clear: () -> Unit) {
    Panel {
        Text("$count file${if (count == 1) "" else "s"} shared to fileER", color = LocalPalette.current.ink, fontWeight = FontWeight.Bold)
        Small("Choose a device below and tap Send files, then “Send shared files”.")
        Row { QuietButton("Discard", clear) }
    }
}

/** Runs blocking engine work off the main thread and reports failures as a toast. */
suspend fun AppActions.attempt(task: () -> Unit): Boolean = try {
    withContext(Dispatchers.IO) { task() }; true
} catch (error: Exception) { notify(error.message ?: error.toString()); false }

/** Receiving stopped: the error, when the next automatic try is, and a Retry button. */
@Composable
private fun RetryWarning(error: String, retryAt: Long, retry: () -> Unit) {
    val p = LocalPalette.current
    var now by remember { mutableStateOf(System.currentTimeMillis()) }
    LaunchedEffect(retryAt) { while (retryAt > System.currentTimeMillis()) { delay(1000); now = System.currentTimeMillis() } ; now = System.currentTimeMillis() }
    val seconds = ((retryAt - now + 999) / 1000).toInt()
    Row(Modifier.fillMaxWidth().clip(CardShape).background(p.dangerBg).border(1.dp, p.dangerLine, CardShape).padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
        Text("$error Other devices cannot send to this one until it is fixed.${if (seconds > 0) " Trying again in $seconds s." else ""}", color = p.danger, fontSize = 14.sp, modifier = Modifier.weight(1f))
        Spacer(Modifier.width(10.dp))
        SecondaryButton("Retry ↻", onClick = retry)
    }
}
