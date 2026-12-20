package local.deyli.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.text.TextStyle
import com.journeyapps.barcodescanner.ScanContract
import com.journeyapps.barcodescanner.ScanOptions
import local.deyli.app.DeyliProtocol
import kotlinx.coroutines.launch
import local.deyli.app.DeviceView
import local.deyli.app.Engine
import local.deyli.app.Snapshot
import local.deyli.app.TransferView
import local.deyli.app.formatBytes
import java.text.DateFormat
import java.util.Date

// ---------- Devices ----------

@Composable
fun DevicesScreen(snapshot: Snapshot, app: AppActions) {
    val online = snapshot.devices.count { it.online }
    val scope = rememberCoroutineScope()
    var address by remember { mutableStateOf("") }
    Heading("Devices", "fileER apps on this network appear here. ${if (online > 0) "$online online." else "Nothing found yet."} Both people confirm every share with a 4-digit code.") {
        SecondaryButton(if (snapshot.scanning) "Scanning…" else "Re-scan ↻", enabled = !snapshot.scanning) { app.engine.rescan() }
    }
    if (snapshot.devices.isEmpty()) Empty("◎", "Looking for devices…", "Open fileER on another computer or phone on the same Wi-Fi or hotspot. If it does not appear, the network may block discovery: add it by address below.")
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) { for (device in snapshot.devices) DeviceCard(device, app, scope) }
    Spacer(Modifier.heightIn(min = 24.dp))
    Label("Add by address")
    Spacer(Modifier.heightIn(min = 8.dp))
    Row(verticalAlignment = Alignment.CenterVertically) {
        Field(address, { address = it }, "Device address", Modifier.weight(1f), placeholder = "192.168.1.20:53317", mono = true)
        Spacer(Modifier.width(8.dp))
        PrimaryButton("Add", enabled = address.isNotBlank()) {
            val value = address
            scope.launch { if (app.attempt { app.engine.addManual(value) }) { address = ""; app.notify("Added $value.") } }
        }
    }
    Small("The other device shows its address in its top bar. This device: ${snapshot.addresses.joinToString(", ") { "$it:${snapshot.port}" }.ifEmpty { "no network connection" }}.", modifier = Modifier.padding(top = 8.dp))
}

@Composable
private fun DeviceCard(device: DeviceView, app: AppActions, scope: kotlinx.coroutines.CoroutineScope) {
    val p = LocalPalette.current
    val blocked = device.keyChanged || device.protocolMismatch
    Panel(alert = blocked) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(device.emoji.ifEmpty { "📡" }, fontSize = 28.sp)
            Spacer(Modifier.width(12.dp))
            Column(Modifier.weight(1f)) {
                Text(device.name.ifEmpty { device.address }, color = if (device.online) p.ink else p.muted, fontWeight = FontWeight.Bold, fontSize = 17.sp)
                Text(device.address, color = p.muted, fontFamily = Mono, fontSize = 12.sp)
            }
        }
        Tags {
            Tag(if (device.online) "● Online" else "○ Offline", if (device.online) Tone.Ok else Tone.Plain)
            Tag(if (device.source == "manual") "Manual" else "Nearby")
            DEVICE_KIND[device.platform]?.let { Tag(it) }
            if (device.paired) Tag("✓ Paired", Tone.Accent)
            if (device.keyChanged) Tag("Key changed · blocked", Tone.Danger)
            if (device.protocolMismatch) Tag("Protocol v${device.protocol}", Tone.Danger)
        }
        if (device.fingerprint.isNotEmpty()) Small("Key ${shortFp(device.fingerprint)}… · names are labels, the code check is what counts.")
        if (!device.online && device.error.isNotEmpty()) Small(device.error)
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            PrimaryButton("Send files ↗", enabled = device.online && !blocked) { app.openSend(device) }
            SecondaryButton("Text ✎", enabled = device.online && !blocked) { app.openText(device) }
            if (device.source == "manual") QuietButton("Remove") { scope.launch { app.attempt { app.engine.removeManual(device.address) } } }
        }
    }
}

@Composable
fun SendDialog(device: DeviceView, sharedCount: Int, onFiles: () -> Unit, onFolder: () -> Unit, onShared: () -> Unit, onDismiss: () -> Unit) {
    Modal("Send to ${device.emoji} ${device.name.ifEmpty { device.address }}", onDismiss) {
        Small("Folders keep their structure. Files are read in place and must not change while sending.")
        if (sharedCount > 0) PrimaryButton("Send $sharedCount shared file${if (sharedCount == 1) "" else "s"} ↗", Modifier.fillMaxWidth(), onClick = onShared)
        SecondaryButton("Choose files…", Modifier.fillMaxWidth(), onClick = onFiles)
        SecondaryButton("Choose a folder…", Modifier.fillMaxWidth(), onClick = onFolder)
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) { QuietButton("Cancel", onDismiss) }
    }
}

/** Send a text message: same code check as files; the receiver sees the text only after accepting. */
@Composable
fun TextDialog(device: DeviceView, app: AppActions, onDismiss: () -> Unit) {
    val p = LocalPalette.current
    val scope = rememberCoroutineScope()
    var text by remember { mutableStateOf("") }
    var error by remember { mutableStateOf("") }
    val focus = remember { androidx.compose.ui.focus.FocusRequester() }
    androidx.compose.runtime.LaunchedEffect(Unit) { kotlinx.coroutines.delay(150); runCatching { focus.requestFocus() } }
    Modal("Message to ${device.emoji} ${device.name.ifEmpty { device.address }}", onDismiss) {
        OutlinedTextField(
            text, { text = it.take(DeyliProtocol.MAX_TEXT); error = "" }, Modifier.fillMaxWidth().heightIn(min = 160.dp).focusRequester(focus), minLines = 6, maxLines = 14,
            label = { Text("Text, a link, a password…") }, shape = ButtonShape, textStyle = TextStyle(color = p.ink, fontSize = 16.sp),
            colors = OutlinedTextFieldDefaults.colors(focusedBorderColor = p.emphasis, unfocusedBorderColor = p.line, focusedContainerColor = p.input, unfocusedContainerColor = p.input, focusedLabelColor = p.emphasis, unfocusedLabelColor = p.muted, cursorColor = p.emphasis),
        )
        Row(verticalAlignment = Alignment.CenterVertically) {
            Small("Goes straight to ${device.name.ifEmpty { "the other device" }}, encrypted, after the same 4-digit code check as files. Nothing is saved as a file.", modifier = Modifier.weight(1f))
            Spacer(Modifier.width(8.dp))
            Text("${"%,d".format(text.length)} / 65,536", color = p.muted, fontFamily = Mono, fontSize = 11.sp)
        }
        if (error.isNotEmpty()) Text(error, color = p.danger, fontSize = 14.sp)
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End)) {
            QuietButton("Cancel", onDismiss)
            PrimaryButton("Send ↗", enabled = text.isNotBlank()) {
                val message = text
                scope.launch {
                    try { kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) { app.engine.sendText(device.key, message) }; onDismiss(); app.notify("Message offered. Read the code to the receiver."); app.go("transfers") }
                    catch (failure: Exception) { error = failure.message ?: "Could not send." }
                }
            }
        }
    }
}

@Composable
fun Modal(title: String, onDismiss: () -> Unit, content: @Composable () -> Unit) {
    val p = LocalPalette.current
    Dialog(onDismiss, DialogProperties(usePlatformDefaultWidth = false)) {
        Column(
            Modifier.padding(16.dp).fillMaxWidth().heightIn(max = 720.dp).clip(CardShape).background(p.paper).border(1.dp, p.line, CardShape).verticalScroll(rememberScrollState()).padding(20.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(title, color = p.emphasis, fontWeight = FontWeight.Bold, fontSize = 20.sp, modifier = Modifier.weight(1f))
                Text("×", color = p.muted, fontSize = 26.sp, modifier = Modifier.clickable(onClick = onDismiss).padding(8.dp))
            }
            content()
        }
    }
}

@Composable
fun IncomingDialog(offer: TransferView, engine: Engine, app: AppActions, onDismiss: () -> Unit) {
    val p = LocalPalette.current
    val scope = rememberCoroutineScope()
    var code by remember(offer.id) { mutableStateOf("") }
    var error by remember(offer.id) { mutableStateOf("") }
    val free = remember(offer.id) { engine.freeSpace() }
    val isText = offer.kind == "text"
    val accept: (String?) -> Unit = { scanned ->
        scope.launch {
            try { kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) { engine.accept(offer.id, code, scanned) }; app.notify(if (isText) "Message received." else "Accepted. Receiving…"); app.go("transfers") }
            catch (failure: Exception) { error = failure.message ?: "Could not accept." }
        }
    }
    // ZXing's camera screen. A cancelled scan returns null and changes nothing.
    val scan = rememberLauncherForActivityResult(ScanContract()) { result -> result.contents?.let { accept(it) } }
    val scanOptions = { ScanOptions().setDesiredBarcodeFormats(ScanOptions.QR_CODE).setPrompt("Point the camera at the QR code on ${offer.peer.name}").setBeepEnabled(false).setOrientationLocked(false) }
    // Ask for the camera here, so a refusal gets a clear message instead of ZXing's "camera problem" dialog.
    val askCamera = rememberLauncherForActivityResult(androidx.activity.result.contract.ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) scan.launch(scanOptions()) else error = "Camera access is off. Allow it in Settings › Apps › fileER › Permissions, or type the code instead."
    }
    val context = LocalContext.current
    Modal(if (offer.resume) "Resume a share?" else "Incoming share", onDismiss) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(offer.peer.emoji, fontSize = 30.sp); Spacer(Modifier.width(12.dp))
            Column {
                Text(offer.peer.name, color = p.ink, fontWeight = FontWeight.Bold, fontSize = 17.sp)
                Small("${offer.peer.address} · key ${shortFp(offer.peer.fingerprint)}… ${if (offer.paired) "· paired before" else "· new device"}")
            }
        }
        if (isText) Text("wants to send you a message (${"%,d".format(offer.textLength)} character${if (offer.textLength == 1) "" else "s"}). It is shown after you accept.", color = p.ink)
        else {
            Text("wants to send ${offer.fileCount} file${if (offer.fileCount == 1) "" else "s"} (${formatBytes(offer.totalBytes)})${if (offer.resume) "; ${formatBytes(offer.doneBytes)} already received and kept" else ""}.", color = p.ink)
            if (free != null && free < offer.totalBytes - offer.doneBytes) Warning("Not enough free space: ${formatBytes(free)} available.")
            Column(Modifier.fillMaxWidth().clip(ButtonShape).border(1.dp, p.line, ButtonShape).padding(10.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                for (file in offer.files.take(8)) Row { Text(file.path, color = p.ink, fontSize = 13.sp, modifier = Modifier.weight(1f)); Text(formatBytes(file.size), color = p.muted, fontFamily = Mono, fontSize = 12.sp) }
                if (offer.fileCount > 8) Small("…and ${offer.fileCount - 8} more")
            }
        }
        Field(code, { code = it.filter(Char::isDigit).take(4); error = "" }, "Type the 4-digit code shown on ${offer.peer.name}", number = true, mono = true)
        SecondaryButton("Scan QR code instead ⌗") {
            error = ""
            if (androidx.core.content.ContextCompat.checkSelfPermission(context, android.Manifest.permission.CAMERA) == android.content.pm.PackageManager.PERMISSION_GRANTED) scan.launch(scanOptions())
            else askCamera.launch(android.Manifest.permission.CAMERA)
        }
        Small("The code proves you are connected to that device and nobody is in between. Scanning the QR code on the sender checks the same thing with a much longer number. A wrong code stops the share.${if (isText) "" else " Files are saved to Downloads › fileER."}")
        if (error.isNotEmpty()) Text(error, color = p.danger, fontSize = 14.sp)
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End)) {
            SecondaryButton("Decline", danger = true) { scope.launch { app.attempt { engine.decline(offer.id) } } }
            PrimaryButton("Accept ↓", enabled = code.length == 4) { accept(null) }
        }
    }
}

// ---------- Transfers ----------

@Composable
fun TransfersScreen(snapshot: Snapshot, app: AppActions) {
    Heading("Transfers", "Shares in progress and recent ones. Both sides check the 4-digit code before anything is sent.")
    if (snapshot.transfers.isEmpty()) Empty("⇅", "Nothing moving", "Send files from Devices. Incoming shares appear here and ask for the sender’s code.")
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) { for (t in snapshot.transfers) TransferCard(t, app) }
}

@Composable
private fun TransferCard(t: TransferView, app: AppActions) {
    val p = LocalPalette.current
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    val isText = t.kind == "text"
    Panel(alert = t.state == "failed") {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(t.peer.emoji, fontSize = 24.sp); Spacer(Modifier.width(10.dp))
            Column(Modifier.weight(1f)) {
                Text("${if (t.direction == "in") "From" else "To"} ${t.peer.name.ifEmpty { t.peer.address }}", color = p.ink, fontWeight = FontWeight.Bold)
                Small(if (isText) "Message · ${"%,d".format(t.textLength)} characters" else "${t.fileCount} file${if (t.fileCount == 1) "" else "s"} · ${formatBytes(t.totalBytes)}")
            }
            Tag(STATE_LABEL[t.state] ?: t.state, stateTone(t.state))
        }
        if (t.direction == "out" && t.state == "awaiting-receiver") {
            Column(Modifier.fillMaxWidth().clip(CardShape).background(p.highlight).border(1.dp, p.highlightLine, CardShape).padding(16.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Label("Read this code to the receiver", p.emphasis)
                Text(t.code.toCharArray().joinToString(" "), color = p.emphasis, fontFamily = Mono, fontWeight = FontWeight.Bold, fontSize = 44.sp, textAlign = TextAlign.Center)
                if (t.qr.isNotEmpty()) { QrImage(t.qr); Spacer(Modifier.heightIn(min = 8.dp)) }
                Small("They type it on their device${if (t.qr.isNotEmpty()) ", or scan the QR code with fileER" else ""}. If their screen asks for a different number, stop: someone may be in between.")
            }
        }
        if (isText && t.text != null) {
            Column(Modifier.fillMaxWidth().clip(CardShape).background(p.surface).border(1.dp, p.line, CardShape).padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                SelectionContainer { Text(t.text, color = p.ink, fontSize = 15.sp, maxLines = 30) }
                Row { SecondaryButton("Copy ⧉") { copyText(context, t.text, app.notify) } }
            }
        }
        if (!isText && t.totalBytes > 0 && t.state in setOf("sending", "accepted", "interrupted", "completed", "partial")) {
            Progress(t.doneBytes.toFloat() / t.totalBytes, danger = t.state == "interrupted")
            val eta = if (t.speed > 0) formatDuration((t.totalBytes - t.doneBytes).toDouble() / t.speed) else ""
            Small("${formatBytes(t.doneBytes)} of ${formatBytes(t.totalBytes)}${if (t.speed > 0) " · ${formatBytes(t.speed)}/s" else ""}${if (eta.isNotEmpty() && t.state != "completed") " · $eta left" else ""}")
        }
        if (t.stalled) Small("No data for a minute. The sender may have lost the connection; it can resume.", p.danger)
        if (t.error.isNotEmpty()) Small(t.error, p.danger)
        for (file in t.files.take(4)) Row { Text(file.path, color = p.muted, fontSize = 12.sp, modifier = Modifier.weight(1f)); Text(if (file.state == "error") "stopped" else file.state, color = if (file.state == "error") p.danger else p.subtle, fontFamily = Mono, fontSize = 11.sp) }
        if (t.fileCount > 4) Small("…and ${t.fileCount - 4} more")
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            if (t.direction == "in" && t.state == "awaiting-user") PrimaryButton("Review ↓") { app.review(t.id) }
            if (t.direction == "out" && t.state in setOf("interrupted", "failed")) PrimaryButton(if (isText) "Send again" else "Resume ↻") { app.engine.resume(t.id) }
            if (t.live) SecondaryButton("Cancel", danger = true) { scope.launch { app.attempt { app.engine.cancel(t.id) } } }
        }
    }
}

// ---------- History ----------

@Composable
fun HistoryScreen(snapshot: Snapshot, app: AppActions) {
    val p = LocalPalette.current
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    Heading("History", "Finished, failed and declined shares on this device. File contents are not kept here; messages are, on this device only, until you clear the history.") {
        if (snapshot.history.isNotEmpty()) SecondaryButton("Clear") { scope.launch { app.attempt { app.engine.clearHistory() } } }
    }
    if (snapshot.history.isEmpty()) Empty("↺", "No history yet", "Shares you send or receive are listed here.")
    val format = remember { DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT) }
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        for (h in snapshot.history) Panel {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(if (h.direction == "in") "↓" else "↑", color = p.emphasis, fontSize = 18.sp, modifier = Modifier.width(22.dp))
                Text("${h.peerEmoji} ${h.peerName}", color = p.ink, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                Tag(STATE_LABEL[h.state] ?: h.state, stateTone(h.state))
            }
            if (h.kind == "text") {
                Small("${format.format(Date(h.at))} · Message")
                h.text?.let { text ->
                    SelectionContainer { Text(text, color = p.ink, fontSize = 13.sp, maxLines = 4) }
                    Row { QuietButton("Copy") { copyText(context, text, app.notify) } }
                }
            } else {
                Small("${format.format(Date(h.at))} · ${h.files} file${if (h.files == 1) "" else "s"} · ${formatBytes(h.bytes)}")
                if (h.names.isNotEmpty()) Small(h.names.joinToString(", ") + if (h.files > h.names.size) "…" else "", p.subtle)
            }
            if (h.error.isNotEmpty()) Small(h.error, p.danger)
        }
    }
}

// ---------- Settings: numbered accordion, one section open at a time ----------

@Composable
fun SettingsScreen(snapshot: Snapshot, app: AppActions, dark: Boolean, accent: String) {
    var open by remember { mutableStateOf("00") }
    val scope = rememberCoroutineScope()
    Heading("Settings")
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Section("00", "Display", "Dark or light, and the accent colour", open) { open = it }.let { if (it) DisplaySection(dark, accent, app) }
        Section("01", "Identity", "The name and emoji other devices see", open) { open = it }.let { if (it) IdentitySection(snapshot, app) }
        Section("02", "Paired devices", "${snapshot.paired.size} remembered key${if (snapshot.paired.size == 1) "" else "s"}", open) { open = it }.let { open2 ->
            if (open2) {
                if (snapshot.paired.isEmpty()) Small("Devices you share with are remembered by their key. A known name with a different key is then blocked.")
                for (d in snapshot.paired) Panel {
                    Text("${d.emoji} ${d.name}", color = LocalPalette.current.ink, fontWeight = FontWeight.Bold)
                    Small("Key ${shortFp(d.fingerprint)}…")
                    Row { QuietButton("Forget") { scope.launch { app.attempt { app.engine.forget(d.id) } } } }
                }
            }
        }
        Section("03", "Verification", "4-digit code or QR code", open) { open = it }.let { if (it) VerificationSection(snapshot, app) }
        Section("04", "Receiving", "Downloads › fileER", open) { open = it }.let {
            if (it) {
                Small("Received files are saved to Downloads › fileER, keeping folder structure. Files stay hidden from other apps until they are complete; an existing file is never overwritten (a number is added). Unfinished files are removed after 7 days.")
                Small("Free space: ${formatBytes(app.engine.freeSpace())}")
            }
        }
        Section("05", "Browser guests", "Not available yet", open) { open = it }.let { if (it) Small("Sharing with a browser that has no fileER app is planned for the desktop app first.") }
        Section("06", "Network", if (snapshot.peer == "listening") "Receiving on port ${snapshot.port}" else "Not receiving", open) { open = it }.let { if (it) NetworkSection(snapshot, app) }
    }
}

@Composable
private fun Section(number: String, title: String, hint: String, open: String, onOpen: (String) -> Unit): Boolean {
    val p = LocalPalette.current
    val isOpen = open == number
    Row(Modifier.fillMaxWidth().clip(CardShape).background(p.paper).border(1.dp, if (isOpen) p.highlightLine else p.line, CardShape).clickable { onOpen(if (isOpen) "" else number) }.padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(number, color = p.emphasis, fontFamily = Mono, fontSize = 12.sp, modifier = Modifier.clip(ButtonShape).background(p.highlight).padding(horizontal = 6.dp, vertical = 3.dp))
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) { Text(title, color = p.ink, fontWeight = FontWeight.Bold); Small(hint) }
        Text(if (isOpen) "⌃" else "⌄", color = p.muted, fontSize = 18.sp)
    }
    return isOpen
}

@Composable
private fun DisplaySection(dark: Boolean, accent: String, app: AppActions) {
    val p = LocalPalette.current
    Column(Modifier.padding(horizontal = 4.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("Dark mode", color = p.ink, modifier = Modifier.weight(1f))
            Switch(dark, { app.setDisplay(it, accent) }, colors = SwitchDefaults.colors(checkedTrackColor = p.primaryFill, checkedThumbColor = p.buttonInk))
        }
        Label("Accent")
        Tags {
            for (a in ACCENTS) {
                val shade = if (dark) a.dark else a.light
                val selected = a.id == accent
                Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.clip(ButtonShape).clickable { app.setDisplay(dark, a.id) }.padding(6.dp)) {
                    Box(Modifier.size(32.dp).clip(CircleShape).background(androidx.compose.ui.graphics.Color(0xFF000000 or shade.fill)).border(if (selected) 3.dp else 1.dp, if (selected) p.ink else p.line, CircleShape))
                    Text(a.label, color = if (selected) p.ink else p.muted, fontSize = 11.sp, fontFamily = Mono)
                }
            }
        }
    }
}

@Composable
private fun IdentitySection(snapshot: Snapshot, app: AppActions) {
    val scope = rememberCoroutineScope()
    var name by remember(snapshot.name) { mutableStateOf(snapshot.name) }
    var emoji by remember(snapshot.emoji) { mutableStateOf(snapshot.emoji) }
    Column(Modifier.padding(horizontal = 4.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Field(name, { name = it.take(40) }, "Name")
        Field(emoji, { emoji = it }, "Emoji")
        Small("Names are labels, not identity: the device key (${shortFp(snapshot.fingerprint)}…) is what other devices remember.")
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            SecondaryButton("New random name") { val (n, e) = local.deyli.app.DeyliProtocol.randomName(); name = n; emoji = e }
            PrimaryButton("Save", enabled = name != snapshot.name || emoji != snapshot.emoji) { scope.launch { if (app.attempt { app.engine.updateIdentity(name, emoji) }) app.notify("Saved.") } }
        }
    }
}

@Composable
private fun VerificationSection(snapshot: Snapshot, app: AppActions) {
    val scope = rememberCoroutineScope()
    Column(Modifier.padding(horizontal = 4.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Label("Code expires after")
        Tags {
            for (minutes in DeyliProtocol.CODE_TIMEOUTS) {
                val text = if (minutes == 0) "No timer" else "$minutes min"
                val choose = { scope.launch { if (app.attempt { app.engine.updateCodeTimeout(minutes) }) app.notify("Saved.") }; Unit }
                if (minutes == snapshot.codeTimeout) PrimaryButton("✓ $text", onClick = choose) else SecondaryButton(text, onClick = choose)
            }
        }
        Small("Applies to shares you receive: if the code is not entered in time, the share stops and the sender has to send again. With no timer it waits until you accept or decline.")
        Small("Every share, resumes and messages included, is confirmed by typing the 4-digit code the sender shows, or by scanning the QR code shown next to it (the camera is used only for that). Both are derived from random numbers from both devices and both device keys, so a device in between cannot match them; the QR code carries a much longer number. Three wrong checks in 10 minutes pause offers from that device.")
    }
}

@Composable
private fun NetworkSection(snapshot: Snapshot, app: AppActions) {
    val p = LocalPalette.current
    val scope = rememberCoroutineScope()
    var discovery by remember(snapshot.discovery) { mutableStateOf(snapshot.discovery) }
    var port by remember(snapshot.port) { mutableStateOf(snapshot.port.toString()) }
    Column(Modifier.padding(horizontal = 4.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) { Text("Find nearby devices", color = p.ink); Small("Announce this device and look for others with mDNS (_deyli._tcp).") }
            Switch(discovery, { discovery = it }, colors = SwitchDefaults.colors(checkedTrackColor = p.primaryFill, checkedThumbColor = p.buttonInk))
        }
        Field(port, { port = it.filter(Char::isDigit).take(5) }, "Peer port", number = true, mono = true)
        Small("Addresses: ${snapshot.addresses.joinToString(", ").ifEmpty { "none" }}. Other devices can add this one as ${snapshot.addresses.firstOrNull() ?: "address"}:${snapshot.port}.")
        if (snapshot.peerError.isNotEmpty()) Small(snapshot.peerError, p.danger)
        Row { PrimaryButton("Save", enabled = discovery != snapshot.discovery || port != snapshot.port.toString()) { scope.launch { if (app.attempt { app.engine.updateNetwork(discovery, port.toIntOrNull() ?: 0) }) app.notify("Saved.") } } }
    }
}
