package local.deyli.app

import android.content.ContentValues
import android.content.Context
import android.net.Uri
import android.os.Environment
import android.os.ParcelFileDescriptor
import android.os.StatFs
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.util.Log
import android.webkit.MimeTypeMap
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.IOException
import java.net.Inet4Address
import java.net.NetworkInterface
import java.nio.ByteBuffer
import java.nio.channels.FileChannel
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ConcurrentLinkedQueue

// The Android engine mirrors src/engine.js and ios/Deyli/Engine.swift: both server (offers, chunks) and client, protocol v1.

private const val OFFER_TTL = 10 * 60 * 1000L
private const val PARTIAL_TTL = 7 * 86_400_000L
private const val FAIL_WINDOW = 10 * 60 * 1000L
private const val FAIL_LIMIT = 3
private const val MAX_FILES = 50_000
private fun now() = System.currentTimeMillis()

class FileEntry(val id: String, val path: String, val size: Long, val modified: Long, val source: Uri? = null) {
    var segments: List<String> = emptyList()
    /** Receiver: verified chunks. Sender: chunks the receiver has. */
    val chunks: MutableSet<Int> = HashSet()
    @Volatile var state = "pending"
    var error = ""
    // Receiver: the pending Downloads entry the chunks are written into, and its open channel.
    var uri: Uri? = null
    var pfd: ParcelFileDescriptor? = null
    var channel: FileChannel? = null
    var finalName = ""
    fun doneBytes(): Long = chunks.sumOf { DeyliProtocol.chunkLength(size, it) }
}

data class Peer(val id: String = "", val name: String = "", val emoji: String = "📡", val fingerprint: String = "", val address: String = "")

class Transfer(val id: String, val direction: String, var peer: Peer, val files: List<FileEntry>, var state: String) {
    var code = ""
    var error = ""
    var totalBytes = files.sumOf { it.size }
    /** "files" or "text". A text share carries the message in the offer and writes nothing to disk. */
    var kind = "files"
    var text = ""
    /** Sender: the QR payload shown next to the code. Receiver: the proof a scanned QR must contain. */
    var qr = ""
    var qrProof = ""
    /** Receiver: when the code stops being accepted; 0 = no timer. */
    var codeExpiresAt = 0L
    var doneBytes = 0L
    val createdAt = now()
    var updatedAt = now()
    val samples = ArrayDeque<Pair<Long, Long>>()
    var resume = false
    @Volatile var cancelled = false
    // Receiver
    var commit = ""
    var receiverSecret = ""
    var token = ""
    var lastChunkAt = now()
    var running = false
}

data class DeviceView(
    val key: String, val id: String, val name: String, val emoji: String, val fingerprint: String, val address: String,
    val source: String, val online: Boolean, val error: String = "", val paired: Boolean = false, val keyChanged: Boolean = false,
    val protocolMismatch: Boolean = false, val protocol: Int = 0, val platform: String = "",
)
data class FileView(val path: String, val size: Long, val state: String, val error: String)
data class TransferView(
    val id: String, val direction: String, val peer: Peer, val state: String, val code: String, val error: String,
    val totalBytes: Long, val doneBytes: Long, val speed: Long, val resume: Boolean, val stalled: Boolean, val paired: Boolean,
    val files: List<FileView>, val fileCount: Int, val createdAt: Long,
    /** "files" or "text"; for text, the message (sender always, receiver only once accepted) and its length. */
    val kind: String = "files", val text: String? = null, val textLength: Int = 0,
    /** Sender, while waiting for the receiver: the QR payload to show next to the code. */
    val qr: String = "",
) { val live get() = state in LIVE }
data class PairedDevice(val id: String, val name: String, val emoji: String, val fingerprint: String, val pairedAt: Long)
data class HistoryEntry(val id: String, val direction: String, val peerName: String, val peerEmoji: String, val state: String, val error: String, val files: Int, val bytes: Long, val at: Long, val names: List<String>, val kind: String = "files", val text: String? = null)
data class Snapshot(
    val ready: Boolean = false, val startupError: String = "", val id: String = "", val name: String = "", val emoji: String = "", val fingerprint: String = "",
    val addresses: List<String> = emptyList(), val port: Int = DeyliProtocol.DEFAULT_PORT, val peer: String = "starting", val peerError: String = "", val retryAt: Long = 0, val scanning: Boolean = false,
    val discovery: Boolean = true, val codeTimeout: Int = DeyliProtocol.DEFAULT_CODE_TIMEOUT, val manual: List<String> = emptyList(), val devices: List<DeviceView> = emptyList(), val transfers: List<TransferView> = emptyList(),
    val history: List<HistoryEntry> = emptyList(), val paired: List<PairedDevice> = emptyList(), val freeBytes: Long? = null, val version: Long = 0,
)

val LIVE = setOf("connecting", "awaiting-receiver", "sending", "verifying", "awaiting-user", "accepted")

class Engine(private val context: Context) {
    private val lock = Any()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val resolver get() = context.contentResolver
    val settings = Settings(context)
    lateinit var identity: DeviceIdentity; private set
    private lateinit var tls: Tls
    private lateinit var client: PeerClient
    private var server: PeerServer? = null
    private var discovery: Discovery? = null

    private val incoming = LinkedHashMap<String, Transfer>()
    private val outgoing = LinkedHashMap<String, Transfer>()
    private val discovered = HashMap<String, NearbyService>()
    private val manual = HashMap<String, DeviceView>()
    private val failures = HashMap<String, MutableList<Long>>()
    private var paired = LinkedHashMap<String, PairedDevice>()
    private var history = ArrayList<HistoryEntry>()
    private var peerState = "starting"
    private var peerError = ""
    private var version = 0L
    private var serviceOn = false
    // Recovery: a receiving port that cannot be opened is tried again after 2, 4, 8 … 30 s.
    private var relistenAttempts = 0
    private var relistenJob: kotlinx.coroutines.Job? = null
    private var retryAt = 0L
    private var lastAddresses: String? = null
    @Volatile private var scanning = false

    private val _state = MutableStateFlow(Snapshot())
    val state: StateFlow<Snapshot> = _state
    /** Called with each new offer that needs the user; the app shows a notification when it is in the background. */
    var onIncoming: (TransferView) -> Unit = {}
    /** Called when transfers start or stop needing the foreground service. */
    var onActiveChanged: (Boolean) -> Unit = {}

    private val stagingRoot get() = File(context.filesDir, ".deyli-staging")

    fun start() {
        scope.launch {
            try {
                identity = DeviceIdentity.load(context)
                tls = Tls(identity); client = PeerClient(tls)
                loadPaired(); loadHistory()
                listen()
                startDiscovery()
                expirePartials()
                touch()
                refreshManual()
                while (isActive) { delay(15_000); tick() }
            } catch (error: Exception) {
                Log.e(TAG, "engine failed to start", error)
                _state.value = _state.value.copy(startupError = error.message ?: error.toString())
            }
        }
    }

    // ---------- Server ----------
    @Synchronized private fun listen() {
        server?.stop()
        val port = settings.port
        val next = PeerServer(tls, ::handle)
        try { next.start(port); server = next; peerState = "listening"; peerError = ""; relistenAttempts = 0; retryAt = 0 }
        catch (error: IOException) {
            server = null
            peerState = "error"; peerError = if (error.message?.contains("EADDRINUSE") == true) "Port $port is in use. Choose another in Settings › Network." else error.message ?: "Cannot listen on port $port."
            scheduleRelisten()
        }
        touch()
    }

    /** If the port cannot be opened (another app holds it, or the network went away), try again after 2, 4, 8 … 30 s, so it recovers without a restart. */
    private fun scheduleRelisten() {
        if (relistenJob?.isActive == true) return
        relistenAttempts++
        val delayMs = minOf(30_000L, 1000L shl minOf(relistenAttempts, 5))
        retryAt = now() + delayMs
        relistenJob = scope.launch {
            delay(delayMs)
            if (peerState == "listening") return@launch
            listen(); if (peerState == "listening") startDiscovery()
        }
    }

    /** Retry button: restart whatever is not working now. */
    fun retryNetworking() {
        relistenJob?.cancel(); relistenJob = null; relistenAttempts = 0
        scope.launch {
            if (peerState != "listening") listen()
            if (peerState == "listening") startDiscovery()
            refreshManual()
        }
    }

    /** Re-scan (Devices screen): search the network again from scratch, re-check devices added by address, and restart receiving if it stopped. */
    fun rescan() {
        if (scanning || !this::identity.isInitialized) return
        scanning = true; touch()
        scope.launch {
            try {
                if (peerState != "listening") { relistenJob?.cancel(); relistenJob = null; relistenAttempts = 0; listen() }
                if (peerState == "listening") startDiscovery()
                refreshManual()
                delay(2000) // give discovery a moment to answer before the button settles
            } finally { scanning = false; touch() }
        }
    }

    private fun handle(req: PeerRequest): PeerResponse {
        if (req.fingerprint.isEmpty()) throw HttpError(401, "A client certificate is required.")
        val parts = req.path.split('/').filter { it.isNotEmpty() }
        if (parts.firstOrNull() != "v1") throw HttpError(404, "Unknown endpoint.")
        if (req.method == "GET" && parts.getOrNull(1) == "info" && parts.size == 2) return ok(info())
        if (parts.getOrNull(1) != "offers") throw HttpError(404, "Unknown endpoint.")
        if (req.method == "POST" && parts.size == 2) return ok(receiveOffer(req.body.readJson(), req))
        val offer = synchronized(lock) { incoming[parts.getOrNull(2)] }
        if (offer == null || offer.peer.fingerprint != req.fingerprint) throw HttpError(404, "No such share.", "unknown-share")
        if (req.method == "POST" && parts.getOrNull(3) == "reveal" && parts.size == 4) return ok(receiveReveal(offer, req.body.readJson()))
        if (req.method == "GET" && parts.size == 3) return ok(offerStatus(offer))
        if (req.method == "POST" && parts.getOrNull(3) == "cancel" && parts.size == 4) { closeIncoming(offer, "cancelled", "The sender cancelled."); return ok(JSONObject()) }
        if (parts.getOrNull(3) == "files" && parts.size >= 6) {
            authorize(offer, req)
            val file = offer.files.firstOrNull { it.id == parts[4] } ?: throw HttpError(404, "No such file.")
            if (req.method == "PUT" && parts[5] == "chunks" && parts.size == 7) return ok(receiveChunk(offer, file, parts[6].toIntOrNull() ?: -1, req))
            if (req.method == "POST" && parts[5] == "finish" && parts.size == 6) return ok(finishFile(offer, file))
            if (req.method == "POST" && parts[5] == "abort" && parts.size == 6) {
                val body = req.body.readJson()
                failFile(offer, file, body.optString("reason").ifBlank { "The sender stopped this file." }.take(300))
                return ok(JSONObject())
            }
        }
        throw HttpError(404, "Unknown endpoint.")
    }
    private fun ok(body: JSONObject) = PeerResponse(200, body)

    private fun info() = JSONObject().put("protocol", DeyliProtocol.VERSION).put("id", identity.id).put("name", identity.name).put("emoji", identity.emoji).put("fingerprint", identity.fingerprint).put("platform", DeyliProtocol.PLATFORM).put("features", JSONArray(DeyliProtocol.FEATURES))

    private fun rateLimited(fingerprint: String, address: String): Boolean = synchronized(lock) {
        ((failures[fingerprint] ?: emptyList<Long>()) + (failures[address] ?: emptyList())).count { now() - it < FAIL_WINDOW } >= FAIL_LIMIT
    }
    private fun recordFailure(fingerprint: String, address: String) = synchronized(lock) {
        for (key in listOf(fingerprint, address)) if (key.isNotEmpty()) failures.getOrPut(key) { mutableListOf() }.apply { removeAll { now() - it >= FAIL_WINDOW }; add(now()) }
    }

    private fun receiveOffer(body: JSONObject, req: PeerRequest): JSONObject {
        if (body.optInt("protocol") != DeyliProtocol.VERSION) throw HttpError(400, "Unsupported protocol version ${body.opt("protocol")}. This device speaks ${DeyliProtocol.VERSION}.", "protocol")
        if (rateLimited(req.fingerprint, req.address)) throw HttpError(429, "Too many failed checks. Try again in a few minutes.", "rate-limited")
        val s = body.optJSONObject("sender") ?: JSONObject()
        val sender = Peer(id = s.optString("id").take(64), name = s.optString("name").ifBlank { "Unknown device" }.take(60), emoji = s.optString("emoji").ifBlank { "📦" }.take(8), fingerprint = req.fingerprint, address = req.address)
        synchronized(lock) { paired[sender.id] }?.let { if (it.fingerprint != req.fingerprint) throw HttpError(403, "This device name is known with a different key. Blocked. Remove the pairing on the receiver to share again.", "key-changed") }
        val shareId = body.optString("shareId")
        if (!Regex("^[a-fA-F0-9-]{16,64}$").matches(shareId)) throw HttpError(400, "Invalid share id.")
        val commit = body.optString("commit")
        if (!Regex("^[a-f0-9]{64}$").matches(commit)) throw HttpError(400, "Invalid commitment.")
        val isText = body.optString("kind") == "text"
        val text = if (isText) body.optString("text") else ""
        if (isText && (text.isEmpty() || text.length > DeyliProtocol.MAX_TEXT)) throw HttpError(400, "A text message needs 1 to 65,536 characters.")
        val list = if (isText) JSONArray() else body.optJSONArray("files")
        if (!isText && (list == null || list.length() == 0 || list.length() > MAX_FILES)) throw HttpError(400, "An offer needs between 1 and 50,000 files.")
        val files = (0 until list!!.length()).map { index ->
            val f = list.getJSONObject(index)
            val size = f.optLong("size", -1)
            if (size < 0) throw HttpError(400, "Invalid file size.")
            val segments = DeyliProtocol.safeSegments(f.optString("path").ifBlank { f.optString("name") })
            FileEntry(f.optString("id", index.toString()).take(64), segments.joinToString("/"), size, f.optLong("modified", 0)).also { it.segments = segments }
        }
        if (files.map { it.id }.toSet().size != files.size) throw HttpError(400, "Duplicate file ids.")
        val existing = synchronized(lock) { incoming[shareId] }
        if (existing != null && existing.peer.fingerprint != req.fingerprint) throw HttpError(409, "Share id in use.")
        if (existing != null) closeIncoming(existing, null)
        val offer = Transfer(shareId, "in", sender, files, "verifying").apply { this.commit = commit; receiverSecret = DeyliProtocol.newSecret() }
        if (isText) { offer.kind = "text"; offer.text = text; offer.totalBytes = text.toByteArray().size.toLong() }
        offer.resume = if (isText) false else loadResume(offer)
        synchronized(lock) { incoming[shareId] = offer }
        touch()
        return JSONObject().put("shareId", shareId).put("nonce", offer.receiverSecret).put("receiver", JSONObject().put("id", identity.id).put("name", identity.name).put("emoji", identity.emoji))
    }

    /** Expires an unanswered offer: before the code exists after 10 minutes, afterwards when the code's timer ends (if any). */
    private fun expireIfDue(offer: Transfer) {
        synchronized(lock) {
            val message = when {
                offer.state == "verifying" && now() - offer.createdAt > OFFER_TTL -> "Not answered within 10 minutes."
                offer.state == "awaiting-user" && offer.codeExpiresAt > 0 && now() >= offer.codeExpiresAt -> "The code expired before it was entered. Send again to get a new one."
                else -> return
            }
            offer.state = "expired"; offer.error = message; offer.updatedAt = now()
        }
        scope.launch { addHistory(offer) }
    }

    private fun receiveReveal(offer: Transfer, body: JSONObject): JSONObject {
        if (offer.state != "verifying") throw HttpError(409, "This share is not waiting for verification.")
        val secret = body.optString("secret")
        if (!Regex("^[a-f0-9]{64}$").matches(secret) || DeyliProtocol.commitment(secret) != offer.commit) {
            recordFailure(offer.peer.fingerprint, offer.peer.address)
            setState(offer, "failed", "The sender’s number did not match its commitment. The share was stopped.")
            addHistory(offer)
            throw HttpError(400, offer.error, "commit-mismatch")
        }
        offer.code = DeyliProtocol.comparisonCode(secret, offer.receiverSecret, offer.peer.fingerprint, identity.fingerprint)
        offer.qrProof = DeyliProtocol.qrProof(secret, offer.receiverSecret, offer.peer.fingerprint, identity.fingerprint)
        // The code's timer starts now, with the setting as it is now. This device enforces it; the sender is only told.
        val codeTtl = settings.codeTimeout * 60_000L
        offer.codeExpiresAt = if (codeTtl > 0) now() + codeTtl else 0L
        setState(offer, "awaiting-user")
        view(offer)?.let { onIncoming(it) }
        return JSONObject().put("ok", true).put("codeTtl", codeTtl)
    }

    private fun offerStatus(offer: Transfer): JSONObject {
        expireIfDue(offer)
        // On the wire an expired offer is "failed", which senders of every version stop on.
        val base = JSONObject().put("state", if (offer.state == "expired") "failed" else offer.state)
        if (offer.error.isNotEmpty()) base.put("error", offer.error)
        if (offer.state != "accepted" && offer.state != "completed") return base
        val have = JSONObject()
        synchronized(lock) { for (f in offer.files) have.put(f.id, if (f.state == "done") "done" else JSONArray(f.chunks.sorted())) }
        return base.put("token", offer.token).put("have", have)
    }

    private fun authorize(offer: Transfer, req: PeerRequest) {
        if (offer.state != "accepted") throw HttpError(410, if (offer.state == "cancelled") "The receiver cancelled." else "This share is not active.", "inactive")
        val token = (req.headers["authorization"] ?: "").removePrefix("Bearer ")
        if (!MessageDigest.isEqual(token.toByteArray(), offer.token.toByteArray())) throw HttpError(401, "Invalid share token.")
    }

    // ---------- Receiving: chunks go straight into pending Downloads entries (invisible to other apps until finished) ----------
    private fun stagingDir(offer: Transfer) = File(stagingRoot, offer.id)

    private fun loadResume(offer: Transfer): Boolean {
        val manifest = Store.readText(File(stagingDir(offer), "manifest.json"))?.let { runCatching { JSONObject(it) }.getOrNull() } ?: return false
        if (manifest.optString("senderFingerprint") != offer.peer.fingerprint) return false
        val saved = manifest.optJSONObject("files") ?: return false
        var any = false
        for (file in offer.files) {
            val entry = saved.optJSONObject(file.id) ?: continue
            val uri = entry.optString("uri").takeIf { it.isNotEmpty() }?.let(Uri::parse) ?: continue
            if (entry.optLong("size") != file.size || entry.optLong("modified") != file.modified || !exists(uri)) continue
            file.uri = uri
            entry.optJSONArray("chunks")?.let { a -> for (i in 0 until a.length()) file.chunks.add(a.getInt(i)) }
            if (entry.optBoolean("done")) { file.state = "done"; file.finalName = entry.optString("name") }
            any = any || file.chunks.isNotEmpty() || file.state == "done"
        }
        offer.doneBytes = offer.files.sumOf { if (it.state == "done") it.size else it.doneBytes() }
        return any
    }

    private fun writeManifest(offer: Transfer) {
        val files = JSONObject()
        synchronized(lock) {
            for (f in offer.files) files.put(f.id, JSONObject().put("size", f.size).put("modified", f.modified).put("chunks", JSONArray(f.chunks.sorted())).put("done", f.state == "done").put("uri", f.uri?.toString() ?: "").put("name", f.finalName))
        }
        val manifest = JSONObject().put("senderFingerprint", offer.peer.fingerprint).put("sender", JSONObject().put("id", offer.peer.id).put("name", offer.peer.name).put("emoji", offer.peer.emoji)).put("createdAt", offer.createdAt).put("files", files)
        Store.writeText(File(stagingDir(offer), "manifest.json"), manifest.toString())
    }

    fun freeSpace(): Long? = runCatching { StatFs(Environment.getExternalStorageDirectory().path).availableBytes }.getOrNull()

    /**
     * Receiver's user accepts: the typed code must match, there must be free space, then a token for this share only is issued.
     * `scanned` is the text of the QR code on the sender's screen; it replaces typing the code and is checked at full strength.
     */
    fun accept(id: String, typedCode: String, scanned: String? = null) {
        val offer = synchronized(lock) { incoming[id] }
        if (offer != null) expireIfDue(offer)
        if (offer?.state == "expired") throw IllegalStateException(offer.error)
        if (offer == null || offer.state != "awaiting-user") throw IllegalStateException("This share is no longer waiting for you.")
        val qr = scanned?.let { DeyliProtocol.parseQrPayload(it) ?: throw IllegalStateException("That is not a fileER QR code.") }
        if (qr != null && qr.first != offer.id.lowercase()) throw IllegalStateException("That QR code belongs to another share. Scan the one shown for this share.")
        val verified = if (qr != null) offer.qrProof.isNotEmpty() && MessageDigest.isEqual(qr.second.toByteArray(), offer.qrProof.toByteArray()) else typedCode.trim() == offer.code
        if (!verified) {
            recordFailure(offer.peer.fingerprint, offer.peer.address)
            setState(offer, "failed", if (qr != null) "The QR code did not match. The share was stopped; someone may be interfering. Ask the sender to try again." else "The code did not match. The share was stopped; someone may be interfering. Ask the sender to try again.")
            addHistory(offer)
            throw IllegalStateException(offer.error)
        }
        if (offer.kind == "text") {
            // Nothing to stage or write: the message is shown here and kept in history on this device.
            pin(offer.peer)
            offer.token = DeyliProtocol.newToken(); offer.doneBytes = offer.totalBytes
            setState(offer, "completed"); addHistory(offer)
            return
        }
        val remaining = offer.totalBytes - offer.doneBytes
        val free = freeSpace()
        if (free != null && free < remaining + 64L * 1024 * 1024) {
            setState(offer, "failed", "Not enough free space: ${formatBytes(remaining)} needed."); addHistory(offer)
            throw IllegalStateException(offer.error)
        }
        try { for (file in offer.files) if (file.state == "pending" && file.uri == null) file.uri = createEntry(file) }
        catch (error: Exception) { setState(offer, "failed", "Could not create the files in Downloads: ${error.message}"); addHistory(offer); throw IllegalStateException(offer.error) }
        writeManifest(offer)
        pin(offer.peer)
        offer.token = DeyliProtocol.newToken(); offer.lastChunkAt = now()
        setState(offer, "accepted")
    }

    fun decline(id: String) {
        val offer = synchronized(lock) { incoming[id] } ?: return
        if (offer.state == "verifying" || offer.state == "awaiting-user") { setState(offer, "rejected", "Declined."); addHistory(offer) }
        else closeIncoming(offer, "cancelled", "You cancelled.")
    }

    private fun createEntry(file: FileEntry): Uri {
        val name = file.segments.last()
        val values = ContentValues().apply {
            put(MediaStore.Downloads.DISPLAY_NAME, name)
            put(MediaStore.Downloads.RELATIVE_PATH, (listOf(Environment.DIRECTORY_DOWNLOADS, "fileER") + file.segments.dropLast(1)).joinToString("/"))
            put(MediaStore.Downloads.MIME_TYPE, MimeTypeMap.getSingleton().getMimeTypeFromExtension(name.substringAfterLast('.', "").lowercase()) ?: "application/octet-stream")
            put(MediaStore.Downloads.IS_PENDING, 1)
        }
        return resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values) ?: throw IOException("Downloads refused $name.")
    }

    private fun exists(uri: Uri): Boolean = runCatching { resolver.query(uri, arrayOf(MediaStore.MediaColumns._ID), null, null, null)?.use { it.count > 0 } ?: false }.getOrDefault(false)

    private fun channelFor(file: FileEntry): FileChannel = synchronized(lock) {
        file.channel ?: run {
            val pfd = resolver.openFileDescriptor(file.uri ?: throw HttpError(409, "This file is not ready."), "rw") ?: throw IOException("Cannot open the file in Downloads.")
            file.pfd = pfd
            FileOutputStream(pfd.fileDescriptor).channel.also { file.channel = it }
        }
    }
    private fun closeChannel(file: FileEntry, sync: Boolean = false) = synchronized(lock) {
        runCatching { if (sync) file.channel?.force(true) }
        runCatching { file.channel?.close() }; runCatching { file.pfd?.close() }
        file.channel = null; file.pfd = null
    }

    /** Streams one chunk to its offset while hashing; the chunk counts only when the hash matches. */
    private fun receiveChunk(offer: Transfer, file: FileEntry, index: Int, req: PeerRequest): JSONObject {
        if (file.state != "pending") throw HttpError(409, "This file is ${file.state}.")
        if (index < 0 || index >= DeyliProtocol.chunkCount(file.size)) throw HttpError(400, "Invalid chunk index.")
        val start = index * DeyliProtocol.CHUNK_SIZE
        val end = start + DeyliProtocol.chunkLength(file.size, index)
        val expected = req.headers["x-deyli-sha256"] ?: ""
        if (req.contentLength != end - start) throw HttpError(400, "Chunk has the wrong length.")
        val channel = channelFor(file)
        val digest = MessageDigest.getInstance("SHA-256")
        val buffer = ByteArray(256 * 1024)
        var position = start
        while (true) {
            val n = req.body.read(buffer)
            if (n < 0) break
            if (position + n > end) throw HttpError(400, "Chunk is too long.")
            digest.update(buffer, 0, n)
            val bb = ByteBuffer.wrap(buffer, 0, n)
            var at = position
            while (bb.hasRemaining()) at += channel.write(bb, at)
            position += n
        }
        if (position != end) throw HttpError(400, "Chunk was cut short.")
        if (DeyliProtocol.hex(digest.digest()) != expected) throw HttpError(422, "Chunk hash mismatch.", "hash")
        synchronized(lock) {
            if (file.chunks.add(index)) offer.doneBytes += end - start
            offer.lastChunkAt = now(); sample(offer)
        }
        writeManifest(offer)
        touch()
        return JSONObject().put("ok", true)
    }

    private fun finishFile(offer: Transfer, file: FileEntry): JSONObject {
        if (file.state == "done") return JSONObject().put("name", file.finalName.ifEmpty { file.path })
        for (i in 0 until DeyliProtocol.chunkCount(file.size)) if (i !in file.chunks) throw HttpError(409, "Chunk $i is missing.", "missing")
        val uri = file.uri ?: throw HttpError(409, "This file is not ready.")
        if (file.size > 0) channelFor(file).let { if (it.size() < file.size) throw HttpError(409, "Size mismatch after writing.") }
        closeChannel(file, sync = true)
        resolver.update(uri, ContentValues().apply { put(MediaStore.Downloads.IS_PENDING, 0) }, null, null)
        // Downloads renames on a clash ("name (1).ext"), so nothing is ever overwritten.
        file.finalName = runCatching {
            resolver.query(uri, arrayOf(MediaStore.MediaColumns.DISPLAY_NAME, MediaStore.MediaColumns.RELATIVE_PATH), null, null, null)?.use { c ->
                if (c.moveToFirst()) (c.getString(1) ?: "").removePrefix("${Environment.DIRECTORY_DOWNLOADS}/fileER").trim('/').let { dir -> if (dir.isEmpty()) c.getString(0) else "$dir/${c.getString(0)}" } else null
            }
        }.getOrNull() ?: file.path
        file.state = "done"
        writeManifest(offer); touch()
        if (offer.files.all { it.state != "pending" }) closeIncoming(offer, if (offer.files.any { it.state == "error" }) "partial" else "completed")
        return JSONObject().put("name", file.finalName)
    }

    private fun failFile(offer: Transfer, file: FileEntry, reason: String) {
        if (file.state != "pending") return
        closeChannel(file)
        file.uri?.let { runCatching { resolver.delete(it, null, null) } }
        synchronized(lock) { offer.doneBytes -= file.doneBytes(); file.chunks.clear(); file.uri = null; file.state = "error"; file.error = reason }
        touch()
        if (offer.files.all { it.state != "pending" }) closeIncoming(offer, "partial")
    }

    /** state null: replaced by a re-offer (partials kept for resume). */
    private fun closeIncoming(offer: Transfer, state: String?, error: String = "") {
        for (file in offer.files) closeChannel(file)
        if (state == "cancelled") for (file in offer.files) if (file.state != "done") file.uri?.let { runCatching { resolver.delete(it, null, null) } }
        if (state == "cancelled" || state == "completed" || state == "partial") stagingDir(offer).deleteRecursively()
        if (state == null) { synchronized(lock) { incoming.remove(offer.id) }; touch(); return }
        setState(offer, state, error)
        addHistory(offer)
    }

    private fun expirePartials() {
        for (dir in stagingRoot.listFiles().orEmpty()) {
            if (now() - dir.lastModified() < PARTIAL_TTL) continue
            Store.readText(File(dir, "manifest.json"))?.let { text ->
                runCatching { JSONObject(text).optJSONObject("files")?.let { files -> for (key in files.keys()) files.getJSONObject(key).optString("uri").takeIf { it.isNotEmpty() && !files.getJSONObject(key).optBoolean("done") }?.let { resolver.delete(Uri.parse(it), null, null) } } }
            }
            dir.deleteRecursively()
        }
    }

    // ---------- Sending ----------
    /** Reads the chosen documents and folder trees (Storage Access Framework) into a file list. Off the main thread. */
    private fun collect(documents: List<Uri>, folders: List<Uri>): List<FileEntry> {
        val files = ArrayList<FileEntry>()
        fun add(uri: Uri, path: String, size: Long, modified: Long) {
            if (files.size >= MAX_FILES) throw IllegalStateException("Too many files in one share (limit 50,000).")
            files.add(FileEntry(files.size.toString(), path, size, modified, uri))
        }
        for (uri in documents) {
            val (name, size, modified) = try { describeOrThrow(uri) } catch (error: Exception) {
                Log.w(TAG, "cannot read $uri", error)
                throw IllegalStateException("fileER cannot read ${uri.lastPathSegment ?: "a chosen file"}: ${error.message ?: error.javaClass.simpleName}")
            }
            add(uri, name, size, modified)
        }
        for (tree in folders) {
            val rootId = DocumentsContract.getTreeDocumentId(tree)
            val rootName = describe(DocumentsContract.buildDocumentUriUsingTree(tree, rootId))?.first ?: "Folder"
            fun walk(documentId: String, relative: String) {
                val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, documentId)
                val columns = arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID, DocumentsContract.Document.COLUMN_DISPLAY_NAME, DocumentsContract.Document.COLUMN_MIME_TYPE, DocumentsContract.Document.COLUMN_SIZE, DocumentsContract.Document.COLUMN_LAST_MODIFIED)
                val rows = ArrayList<Array<Any?>>()
                resolver.query(children, columns, null, null, null)?.use { c -> while (c.moveToNext()) rows.add(arrayOf(c.getString(0), c.getString(1), c.getString(2), if (c.isNull(3)) 0L else c.getLong(3), if (c.isNull(4)) 0L else c.getLong(4))) }
                for (row in rows.sortedBy { it[1] as String? ?: "" }) {
                    val name = row[1] as String? ?: continue
                    if (name == ".deyli-staging" || name == ".DS_Store") continue
                    if (row[2] == DocumentsContract.Document.MIME_TYPE_DIR) walk(row[0] as String, "$relative/$name")
                    else add(DocumentsContract.buildDocumentUriUsingTree(tree, row[0] as String), "$relative/$name", row[3] as Long, row[4] as Long)
                }
            }
            walk(rootId, rootName)
        }
        if (files.isEmpty()) throw IllegalStateException("Nothing to send: choose at least one file or a folder with files.")
        return files
    }

    /** Name, size and last-modified time of a document; null if it is gone or unreadable. */
    private fun describe(uri: Uri): Triple<String, Long, Long>? = runCatching { describeOrThrow(uri) }.onFailure { Log.w(TAG, "cannot read $uri", it) }.getOrNull()

    private fun describeOrThrow(uri: Uri): Triple<String, Long, Long> {
        var name: String? = null; var size = -1L; var modified = 0L
        resolver.query(uri, null, null, null, null)?.use { c ->
            if (c.moveToFirst()) {
                name = c.getColumnIndex(OpenableColumns.DISPLAY_NAME).let { if (it >= 0) c.getString(it) else null }
                size = c.getColumnIndex(OpenableColumns.SIZE).let { if (it >= 0 && !c.isNull(it)) c.getLong(it) else -1L }
                modified = c.getColumnIndex(DocumentsContract.Document.COLUMN_LAST_MODIFIED).let { if (it >= 0 && !c.isNull(it)) c.getLong(it) else 0L }
                // MediaStore reports seconds in date_modified; use it when the documents column is missing.
                if (modified == 0L) c.getColumnIndex(MediaStore.MediaColumns.DATE_MODIFIED).let { if (it >= 0 && !c.isNull(it)) modified = c.getLong(it) * 1000 }
            }
        }
        // Some providers leave the size out of the query; the open descriptor knows it.
        if (size < 0) resolver.openFileDescriptor(uri, "r")?.use { size = it.statSize }
        if (size < 0) throw IOException("its size is unknown")
        return Triple(name ?: uri.lastPathSegment ?: "file", size, modified)
    }

    fun send(deviceKey: String, documents: List<Uri>, folders: List<Uri>, done: (String?) -> Unit) {
        scope.launch {
            try {
                val device = deviceByKey(deviceKey) ?: throw IllegalStateException("That device is not reachable right now.")
                if (device.address.isEmpty()) throw IllegalStateException("That device is not reachable right now.")
                val files = collect(documents, folders)
                val transfer = Transfer(UUID.randomUUID().toString(), "out", Peer(device.id, device.name, device.emoji, "", device.address), files, "connecting")
                synchronized(lock) { outgoing[transfer.id] = transfer }
                touch()
                done(null)
                runOutgoing(transfer)
            } catch (error: Exception) { done(error.message ?: error.toString()) }
        }
    }

    /** A text message: same offer, code check and pinning as files; the text travels in the offer and nothing is written to disk. */
    fun sendText(deviceKey: String, text: String) {
        val device = deviceByKey(deviceKey)
        if (device == null || device.address.isEmpty()) throw IllegalStateException("That device is not reachable right now.")
        if (text.isBlank()) throw IllegalStateException("Type a message first.")
        if (text.length > DeyliProtocol.MAX_TEXT) throw IllegalStateException("A message can be up to 65,536 characters. Send longer text as a file.")
        startText(Peer(device.id, device.name, device.emoji, "", device.address), text)
    }
    private fun startText(peer: Peer, text: String) {
        val transfer = Transfer(UUID.randomUUID().toString(), "out", peer, emptyList(), "connecting")
        transfer.kind = "text"; transfer.text = text; transfer.totalBytes = text.toByteArray().size.toLong()
        synchronized(lock) { outgoing[transfer.id] = transfer }
        touch()
        scope.launch { runOutgoing(transfer) }
    }

    fun resume(id: String) {
        val transfer = synchronized(lock) { outgoing[id] } ?: return
        if (transfer.state != "interrupted" && transfer.state != "failed") return
        val device = devices().firstOrNull { it.id.isNotEmpty() && it.id == transfer.peer.id }
        if (device != null && device.address.isNotEmpty()) transfer.peer = transfer.peer.copy(address = device.address)
        if (transfer.kind == "text") { synchronized(lock) { outgoing.remove(id) }; startText(transfer.peer, transfer.text); return } // a message is simply offered again, as a new share
        scope.launch { runOutgoing(transfer) }
    }

    fun cancel(id: String) {
        val transfer = synchronized(lock) { outgoing[id] }
        if (transfer == null) { decline(id); return }
        transfer.cancelled = true
        if (transfer.state !in setOf("completed", "partial", "failed", "rejected", "cancelled")) {
            setState(transfer, "cancelled", "You cancelled."); addHistory(transfer)
            scope.launch { runCatching { client.request(transfer.peer.address, "POST", "/v1/offers/${transfer.id}/cancel", json = JSONObject(), expectFingerprint = transfer.peer.fingerprint.ifEmpty { null }, timeoutMs = 5000) } }
        }
    }

    private fun runOutgoing(transfer: Transfer) {
        synchronized(lock) { if (transfer.running) return; transfer.running = true }
        transfer.cancelled = false
        try {
            transfer.code = ""; transfer.qr = ""; setState(transfer, "connecting")
            val (info, fingerprint) = client.request(transfer.peer.address, "GET", "/v1/info").let { it.data to it.fingerprint }
            if (info.optInt("protocol") != DeyliProtocol.VERSION) throw IllegalStateException("The other device speaks protocol ${info.opt("protocol")}; this one speaks ${DeyliProtocol.VERSION}. Update both apps.")
            if (info.optString("fingerprint") != fingerprint) throw IllegalStateException("The device’s announced key does not match its certificate. Stopped.")
            if (info.optString("id") == identity.id) throw IllegalStateException("That address is this device.")
            synchronized(lock) { paired[info.optString("id")] }?.let { if (it.fingerprint != fingerprint) throw IllegalStateException("${info.optString("name")} is paired with a different key. Blocked. If the other device was reinstalled, remove it in Settings › Paired devices.") }
            if (transfer.peer.fingerprint.isNotEmpty() && transfer.peer.id == info.optString("id") && transfer.peer.fingerprint != fingerprint) throw IllegalStateException("This device’s key changed since the transfer started. Stopped.")
            if (transfer.kind == "text" && info.optJSONArray("features")?.let { a -> (0 until a.length()).any { a.optString(it) == "text" } } != true) throw IllegalStateException("${info.optString("name").ifEmpty { "That device" }} has an older fileER that cannot receive messages yet. Update it, or send the text as a file.")
            transfer.peer = transfer.peer.copy(id = info.optString("id"), name = info.optString("name"), emoji = info.optString("emoji"), fingerprint = fingerprint)
            val secret = DeyliProtocol.newSecret()
            val fileList = JSONArray().apply { transfer.files.forEach { put(JSONObject().put("id", it.id).put("path", it.path).put("size", it.size).put("modified", it.modified)) } }
            val offer = client.request(transfer.peer.address, "POST", "/v1/offers", json = JSONObject().put("protocol", DeyliProtocol.VERSION).put("shareId", transfer.id)
                .put("sender", JSONObject().put("id", identity.id).put("name", identity.name).put("emoji", identity.emoji)).put("files", fileList).put("commit", DeyliProtocol.commitment(secret))
                .apply { if (transfer.kind == "text") put("kind", "text").put("text", transfer.text) }, expectFingerprint = fingerprint)
            val revealed = client.request(transfer.peer.address, "POST", "/v1/offers/${transfer.id}/reveal", json = JSONObject().put("secret", secret), expectFingerprint = fingerprint)
            val nonce = offer.data.optString("nonce")
            transfer.code = DeyliProtocol.comparisonCode(secret, nonce, identity.fingerprint, fingerprint)
            transfer.qr = DeyliProtocol.qrPayload(transfer.id, DeyliProtocol.qrProof(secret, nonce, identity.fingerprint, fingerprint))
            setState(transfer, "awaiting-receiver")
            val wait = DeyliProtocol.answerWait(if (revealed.data.has("codeTtl")) revealed.data.optLong("codeTtl", -1) else null)
            val started = now()
            var status = JSONObject()
            while (true) {
                if (transfer.cancelled) return
                if (now() - started > wait) throw IllegalStateException("The receiver did not answer in time.")
                Thread.sleep(900)
                status = client.request(transfer.peer.address, "GET", "/v1/offers/${transfer.id}", expectFingerprint = fingerprint).data
                when (status.optString("state")) {
                    "accepted" -> break
                    "completed" -> if (transfer.kind == "text") { pin(transfer.peer); transfer.doneBytes = transfer.totalBytes; setState(transfer, "completed"); addHistory(transfer); return }
                    "rejected" -> { setState(transfer, "rejected", "The receiver declined."); addHistory(transfer); return }
                    "failed", "cancelled" -> { setState(transfer, status.optString("state"), status.optString("error").ifBlank { "The receiver stopped the share." }); addHistory(transfer); return }
                }
            }
            pin(transfer.peer)
            sendChunks(transfer, status, fingerprint)
        } catch (error: Exception) {
            if (transfer.cancelled) return
            if (error is PeerError && error.status == 410) { setState(transfer, "cancelled", error.message ?: ""); addHistory(transfer); return }
            val network = error is PeerError && (error.code == "network" || error.code == "timeout")
            val interrupted = network && transfer.state == "sending"
            setState(transfer, if (interrupted) "interrupted" else "failed", error.message ?: error.toString())
            if (!interrupted) addHistory(transfer)
        } finally {
            synchronized(lock) { transfer.running = false }
        }
    }

    private fun sendChunks(transfer: Transfer, status: JSONObject, fingerprint: String) {
        val token = status.optString("token")
        val have = status.optJSONObject("have") ?: JSONObject()
        val queue = ConcurrentLinkedQueue<Pair<FileEntry, Int>>()
        synchronized(lock) {
            for (file in transfer.files) {
                file.chunks.clear(); file.error = ""
                val held = have.opt(file.id)
                if (held == "done") { file.state = "done"; continue }
                if (file.state == "error") file.state = "pending"
                (held as? JSONArray)?.let { a -> for (i in 0 until a.length()) file.chunks.add(a.getInt(i)) }
                for (i in 0 until DeyliProtocol.chunkCount(file.size)) if (i !in file.chunks) queue.add(file to i)
            }
            transfer.doneBytes = transfer.files.sumOf { if (it.state == "done") it.size else it.doneBytes() }
        }
        setState(transfer, "sending")
        val auth = mapOf("authorization" to "Bearer $token")
        val address = transfer.peer.address
        fun finish(file: FileEntry) {
            synchronized(lock) { if (file.state != "pending" || file.chunks.size != DeyliProtocol.chunkCount(file.size)) return; file.state = "finishing" }
            retry(transfer) { client.request(address, "POST", "/v1/offers/${transfer.id}/files/${file.id}/finish", json = JSONObject(), headers = auth, expectFingerprint = fingerprint) }
            file.state = "done"; touch()
        }
        fun abortFile(file: FileEntry, reason: String) {
            file.state = "error"; file.error = reason; touch()
            runCatching { client.request(address, "POST", "/v1/offers/${transfer.id}/files/${file.id}/abort", json = JSONObject().put("reason", reason), headers = auth, expectFingerprint = fingerprint) }
        }
        for (file in transfer.files) if (file.size == 0L) finish(file)
        var fatal: Exception? = null
        kotlinx.coroutines.runBlocking(Dispatchers.IO) {
            (0 until DeyliProtocol.MAX_PARALLEL).map {
                async {
                    while (!transfer.cancelled && fatal == null) {
                        val (file, index) = queue.poll() ?: break
                        if (file.state != "pending") continue
                        val current = describe(file.source!!)
                        if (current == null || current.second != file.size || (file.modified != 0L && current.third != file.modified)) { abortFile(file, "The source file changed or was deleted while sending."); continue }
                        val bytes = try { readChunk(file, index) } catch (error: Exception) { abortFile(file, "The source file could not be read: ${error.message}"); continue }
                        if (bytes == null) { abortFile(file, "The source file got shorter while sending."); continue }
                        val hash = DeyliProtocol.hex(DeyliProtocol.sha256(bytes))
                        try {
                            retry(transfer) { client.request(address, "PUT", "/v1/offers/${transfer.id}/files/${file.id}/chunks/$index", body = bytes, headers = auth + mapOf("x-deyli-sha256" to hash, "content-type" to "application/octet-stream"), expectFingerprint = fingerprint, timeoutMs = 120_000) }
                        } catch (error: Exception) { synchronized(lock) { if (fatal == null) fatal = error }; queue.clear(); break }
                        synchronized(lock) { file.chunks.add(index); transfer.doneBytes += bytes.size; sample(transfer) }
                        touch()
                        try { finish(file) } catch (error: Exception) { synchronized(lock) { if (fatal == null) fatal = error }; queue.clear() }
                    }
                }
            }.awaitAll()
        }
        fatal?.let { throw it }
        if (transfer.cancelled) return
        val failed = transfer.files.filter { it.state == "error" }
        setState(transfer, if (failed.isEmpty()) "completed" else "partial", if (failed.isEmpty()) "" else "${failed.size} file${if (failed.size == 1) "" else "s"} stopped: ${failed[0].error}")
        addHistory(transfer)
    }

    /** One chunk of a source document; null if the file is shorter than offered. */
    private fun readChunk(file: FileEntry, index: Int): ByteArray? {
        val start = index * DeyliProtocol.CHUNK_SIZE
        val length = DeyliProtocol.chunkLength(file.size, index).toInt()
        val bytes = ByteArray(length)
        val pfd = resolver.openFileDescriptor(file.source!!, "r")
        if (pfd != null) pfd.use {
            FileInputStream(it.fileDescriptor).channel.use { channel ->
                val buffer = ByteBuffer.wrap(bytes)
                var at = start
                while (buffer.hasRemaining()) { val n = channel.read(buffer, at); if (n < 0) return null; at += n }
                return bytes
            }
        }
        // Providers without seekable descriptors: stream and skip.
        resolver.openInputStream(file.source!!)?.use { input ->
            var skipped = 0L
            while (skipped < start) { val n = input.skip(start - skipped); if (n <= 0) return null; skipped += n }
            var read = 0
            while (read < length) { val n = input.read(bytes, read, length - read); if (n < 0) return null; read += n }
            return bytes
        }
        return null
    }

    private fun <T> retry(transfer: Transfer, attempts: Int = 6, task: () -> T): T {
        var attempt = 1
        while (true) {
            try { return task() } catch (error: Exception) {
                if (transfer.cancelled) throw error
                if (error is PeerError && error.status in setOf(401, 403, 404, 410)) throw error
                if (attempt >= attempts) throw error
                Thread.sleep(minOf(16_000L, 1000L shl attempt))
                attempt++
            }
        }
    }

    private fun sample(transfer: Transfer) {
        transfer.samples.addLast(now() to transfer.doneBytes)
        while (transfer.samples.size > 2 && now() - transfer.samples.first().first > 4000) transfer.samples.removeFirst()
    }

    // ---------- Pairing, history ----------
    private fun pin(peer: Peer) {
        if (peer.id.isEmpty()) return
        synchronized(lock) { paired[peer.id] = PairedDevice(peer.id, peer.name, peer.emoji, peer.fingerprint, paired[peer.id]?.pairedAt ?: now()) }
        savePaired(); touch()
    }
    fun forget(id: String) { synchronized(lock) { paired.remove(id) }; savePaired(); touch() }

    private fun loadPaired() {
        val json = Store.readJson(context, "paired.json") ?: return
        for (key in json.keys()) json.optJSONObject(key)?.let { paired[key] = PairedDevice(it.optString("id"), it.optString("name"), it.optString("emoji"), it.optString("fingerprint"), it.optLong("pairedAt")) }
    }
    private fun savePaired() {
        val json = JSONObject()
        synchronized(lock) { for ((k, p) in paired) json.put(k, JSONObject().put("id", p.id).put("name", p.name).put("emoji", p.emoji).put("fingerprint", p.fingerprint).put("pairedAt", p.pairedAt)) }
        Store.writeJson(context, "paired.json", json)
    }
    private fun loadHistory() {
        val list = Store.readArray(context, "history.json") ?: return
        for (i in 0 until list.length()) list.optJSONObject(i)?.let { o -> history.add(HistoryEntry(o.optString("id"), o.optString("direction"), o.optString("peerName"), o.optString("peerEmoji"), o.optString("state"), o.optString("error"), o.optInt("files"), o.optLong("bytes"), o.optLong("at"), o.optJSONArray("names")?.let { a -> List(a.length()) { a.getString(it) } } ?: emptyList(), o.optString("kind").ifEmpty { "files" }, if (o.has("text")) o.optString("text") else null)) }
    }
    private fun addHistory(t: Transfer) {
        // Messages are kept in history on this device (the sender's always, a received one only once accepted), until the history is cleared.
        val keepText = t.kind == "text" && (t.direction == "out" || t.state == "completed")
        val entry = HistoryEntry("${t.id}-${now()}", t.direction, t.peer.name.ifEmpty { t.peer.address }, t.peer.emoji, t.state, t.error, t.files.size, t.totalBytes, now(), t.files.take(5).map { it.path }, t.kind, if (keepText) t.text else null)
        val array = JSONArray()
        synchronized(lock) {
            history.add(0, entry); while (history.size > 500) history.removeAt(history.size - 1)
            for (h in history) array.put(JSONObject().put("id", h.id).put("direction", h.direction).put("peerName", h.peerName).put("peerEmoji", h.peerEmoji).put("state", h.state).put("error", h.error).put("files", h.files).put("bytes", h.bytes).put("at", h.at).put("names", JSONArray(h.names)).put("kind", h.kind).apply { h.text?.let { put("text", it) } })
        }
        Store.writeArray(context, "history.json", array); touch()
    }
    fun clearHistory() { synchronized(lock) { history.clear() }; Store.writeArray(context, "history.json", JSONArray()); touch() }

    // ---------- Discovery and devices ----------
    private fun startDiscovery() {
        discovery?.stop(); discovery = null
        synchronized(lock) { discovered.clear() }
        if (!settings.discovery || peerState != "listening") return
        discovery = Discovery(context,
            onUp = { service -> synchronized(lock) { discovered[service.id] = service }; touch() },
            onDown = { id -> synchronized(lock) { discovered.remove(id) }; touch() },
        ).also { it.start(identity, settings.port) }
    }

    fun refreshManual() {
        scope.launch {
            for (address in settings.manual) {
                val view = try {
                    val result = client.request(address, "GET", "/v1/info", timeoutMs = 4000)
                    val d = result.data
                    DeviceView(d.optString("id").ifEmpty { "addr:$address" }, d.optString("id"), d.optString("name"), d.optString("emoji"), result.fingerprint, address, "manual", true, protocol = d.optInt("protocol"), platform = DeyliProtocol.normalizePlatform(d.optString("platform")))
                } catch (error: Exception) {
                    val old = synchronized(lock) { manual[address] }
                    (old ?: DeviceView("addr:$address", "", address, "📡", "", address, "manual", false)).copy(online = false, error = error.message ?: "")
                }
                synchronized(lock) { manual[address] = view }
                touch()
            }
        }
    }

    /** Validates and saves an address, then checks it answers. Blocking: call off the main thread. */
    fun addManual(raw: String) {
        val value = raw.trim()
        if (!Regex("^[\\w.-]+(:\\d{1,5})?$|^\\[[0-9a-fA-F:]+](:\\d{1,5})?$").matches(value)) throw IllegalArgumentException("Enter an address like 192.168.1.20 or 192.168.1.20:53317.")
        val (host, port) = PeerClient.splitAddress(value)
        val normalized = if (host.contains(':')) "[$host]:$port" else "$host:$port"
        if (normalized !in settings.manual) settings.manual = settings.manual + normalized
        try {
            val result = client.request(normalized, "GET", "/v1/info", timeoutMs = 4000)
            val d = result.data
            synchronized(lock) { manual[normalized] = DeviceView(d.optString("id"), d.optString("id"), d.optString("name"), d.optString("emoji"), result.fingerprint, normalized, "manual", true, protocol = d.optInt("protocol"), platform = DeyliProtocol.normalizePlatform(d.optString("platform"))) }
            touch()
        } catch (error: Exception) {
            synchronized(lock) { manual[normalized] = DeviceView("addr:$normalized", "", normalized, "📡", "", normalized, "manual", false, error = error.message ?: "") }
            touch()
            throw IllegalStateException("Saved, but $normalized is not answering: ${error.message}")
        }
    }
    fun removeManual(address: String) { settings.manual = settings.manual - address; synchronized(lock) { manual.remove(address) }; touch() }

    private fun devices(): List<DeviceView> = synchronized(lock) {
        val list = LinkedHashMap<String, DeviceView>()
        for (d in manual.values) list[d.id.ifEmpty { "addr:${d.address}" }] = d.copy(key = d.id.ifEmpty { "addr:${d.address}" })
        for (s in discovered.values) if (list[s.id]?.online != true) list[s.id] = DeviceView(s.id, s.id, s.name, s.emoji, s.fingerprint, s.address, "nearby", true, protocol = s.protocolVersion, platform = s.platform)
        list.values.map { d ->
            val pin = if (d.id.isNotEmpty()) paired[d.id] else null
            d.copy(paired = pin != null, keyChanged = pin != null && d.fingerprint.isNotEmpty() && pin.fingerprint != DeyliProtocol.normalizeFingerprint(d.fingerprint), protocolMismatch = d.protocol != 0 && d.protocol != DeyliProtocol.VERSION)
        }.sortedWith(compareByDescending<DeviceView> { it.online }.thenBy { it.name.lowercase() })
    }
    private fun deviceByKey(key: String): DeviceView? = devices().firstOrNull { it.key == key } ?: if (key.startsWith("addr:")) DeviceView(key, "", key.removePrefix("addr:"), "📡", "", key.removePrefix("addr:"), "manual", true) else null

    // ---------- Settings ----------
    fun updateIdentity(name: String?, emoji: String?) {
        name?.let { val clean = it.trim().take(40); require(clean.isNotEmpty()) { "Name cannot be empty." }; identity.name = clean }
        emoji?.let { val clean = it.trim(); require(clean.isNotEmpty() && clean.codePointCount(0, clean.length) <= 4) { "Use one emoji." }; identity.emoji = clean }
        identity.save(context)
        startDiscovery(); touch()
    }
    fun updateNetwork(discoveryOn: Boolean, port: Int) {
        require(port in 1024..65535) { "Port must be between 1024 and 65535." }
        val portChanged = port != settings.port
        settings.discovery = discoveryOn; settings.port = port
        scope.launch { if (portChanged) listen(); startDiscovery(); touch() }
    }

    fun updateCodeTimeout(minutes: Int) {
        require(minutes in DeyliProtocol.CODE_TIMEOUTS) { "Choose no timer, 2, 5 or 15 minutes for the code." }
        settings.codeTimeout = minutes; touch()
    }

    private fun tick() {
        synchronized(lock) {
            for (offer in incoming.values.toList()) {
                expireIfDue(offer)
                if (offer.state !in setOf("verifying", "awaiting-user", "accepted") && now() - offer.updatedAt > 30 * 60 * 1000) incoming.remove(offer.id)
            }
            outgoing.values.removeAll { it.state in setOf("completed", "cancelled", "rejected") && now() - it.updatedAt > 30 * 60 * 1000 }
        }
        if (settings.manual.isNotEmpty()) refreshManual()
        // After a Wi-Fi change the NSD registration can point at an address that is gone: announce and browse again.
        val addresses = localAddresses().joinToString(",")
        if (lastAddresses != null && addresses != lastAddresses && peerState == "listening") startDiscovery()
        lastAddresses = addresses
        if (peerState != "listening" && relistenJob?.isActive != true) scheduleRelisten()
        touch()
    }

    // ---------- State for the UI ----------
    private fun setState(t: Transfer, state: String, error: String = "") { t.state = state; t.error = error; t.updatedAt = now(); touch() }

    private fun view(t: Transfer): TransferView? = synchronized(lock) {
        val s = t.samples
        val speed = if (s.size < 2 || now() - s.last().first > 3000) 0L else { val (t0, b0) = s.first(); val (t1, b1) = s.last(); if (t1 > t0) (b1 - b0) * 1000 / (t1 - t0) else 0L }
        TransferView(t.id, t.direction, t.peer, t.state, if (t.direction == "out") t.code else "", t.error, t.totalBytes, t.doneBytes, speed, t.resume,
            t.direction == "in" && t.state == "accepted" && now() - t.lastChunkAt > 60_000, t.peer.id.isNotEmpty() && paired.containsKey(t.peer.id),
            t.files.take(200).map { FileView(it.finalName.ifEmpty { it.path }, it.size, it.state, it.error) }, t.files.size, t.createdAt,
            kind = t.kind, text = if (t.kind == "text" && (t.direction == "out" || t.state == "completed")) t.text else null, textLength = t.text.length,
            qr = if (t.direction == "out" && t.state == "awaiting-receiver") t.qr else "")
    }

    fun touch() {
        if (!this::identity.isInitialized) return
        val snapshot = synchronized(lock) {
            version++
            Snapshot(
                ready = true, id = identity.id, name = identity.name, emoji = identity.emoji, fingerprint = identity.fingerprint, addresses = localAddresses(),
                port = settings.port, peer = peerState, peerError = peerError, retryAt = retryAt, scanning = scanning, discovery = settings.discovery, codeTimeout = settings.codeTimeout, manual = settings.manual, devices = devices(),
                transfers = (incoming.values + outgoing.values).sortedByDescending { it.createdAt }.mapNotNull { view(it) },
                history = history.toList(), paired = paired.values.toList(), freeBytes = null, version = version,
            )
        }
        _state.value = snapshot
        val active = snapshot.transfers.any { it.state in setOf("accepted", "sending", "connecting", "awaiting-receiver") }
        if (active != serviceOn) { serviceOn = active; onActiveChanged(active) }
    }

    fun transfer(id: String): TransferView? = synchronized(lock) { (incoming[id] ?: outgoing[id]) }?.let { view(it) }

    companion object {
        private const val TAG = "fileER"
        fun localAddresses(): List<String> = runCatching {
            NetworkInterface.getNetworkInterfaces().toList().filter { it.isUp && !it.isLoopback }.flatMap { it.inetAddresses.toList() }.filterIsInstance<Inet4Address>().mapNotNull { it.hostAddress }
        }.getOrDefault(emptyList())
    }
}

fun formatBytes(bytes: Long?): String {
    if (bytes == null) return "—"
    if (bytes <= 0) return "0 B"
    val units = listOf("B", "KB", "MB", "GB", "TB")
    val i = minOf(units.size - 1, (Math.log(bytes.toDouble()) / Math.log(1024.0)).toInt())
    return if (i == 0) "$bytes B" else String.format(java.util.Locale.US, "%.1f %s", bytes / Math.pow(1024.0, i.toDouble()), units[i])
}
