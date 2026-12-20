package local.deyli.app

import java.security.MessageDigest
import java.security.SecureRandom

/**
 * fileER protocol v1 primitives, the Kotlin copy of src/protocol.js and ios/Deyli/Protocol.swift.
 * All three are checked against protocol/vectors.json.
 */
object DeyliProtocol {
    const val VERSION = 1
    const val CHUNK_SIZE = 8L * 1024 * 1024
    const val SERVICE_TYPE = "_deyli._tcp"
    const val MAX_PARALLEL = 3
    const val DEFAULT_PORT = 53317
    /** Device type sent in /v1/info `platform` and the TXT key `os`. */
    const val PLATFORM = "android"

    private val random = SecureRandom()

    fun sha256(vararg parts: ByteArray): ByteArray {
        val digest = MessageDigest.getInstance("SHA-256")
        for (part in parts) digest.update(part)
        return digest.digest()
    }

    fun hex(bytes: ByteArray): String {
        val out = StringBuilder(bytes.size * 2)
        for (b in bytes) { val v = b.toInt() and 0xff; out.append(HEX[v ushr 4]).append(HEX[v and 0x0f]) }
        return out.toString()
    }

    fun unhex(value: String): ByteArray {
        val clean = value.lowercase()
        require(clean.length % 2 == 0 && clean.all { it in HEX }) { "Not hex" }
        return ByteArray(clean.length / 2) { i -> ((HEX.indexOf(clean[2 * i]) shl 4) or HEX.indexOf(clean[2 * i + 1])).toByte() }
    }

    private const val HEX = "0123456789abcdef"

    /** Lowercase hex SHA-256 of a DER certificate. Accepts "AB:CD:…" too. */
    fun normalizeFingerprint(value: String?): String = (value ?: "").replace(":", "").lowercase()
    fun certFingerprint(der: ByteArray): String = hex(sha256(der))
    fun shortFingerprint(fp: String): String = normalizeFingerprint(fp).take(16).chunked(4).joinToString(" ")

    fun newSecret(): String { val bytes = ByteArray(32); random.nextBytes(bytes); return hex(bytes) }
    fun newToken(): String = newSecret()

    /** Step 1: the sender commits to its random number. */
    fun commitment(secretHex: String): String = hex(sha256("deyli-commit-v1".toByteArray(), unhex(secretHex)))

    /** Step 4: both sides derive the 4-digit comparison code from both numbers and both certificate fingerprints. */
    fun comparisonCode(senderSecret: String, receiverSecret: String, senderFingerprint: String, receiverFingerprint: String): String {
        val digest = sha256(
            "deyli-code-v1".toByteArray(), unhex(senderSecret), unhex(receiverSecret),
            unhex(normalizeFingerprint(senderFingerprint)), unhex(normalizeFingerprint(receiverFingerprint)),
        )
        val value = ((digest[0].toLong() and 0xff) shl 24) or ((digest[1].toLong() and 0xff) shl 16) or ((digest[2].toLong() and 0xff) shl 8) or (digest[3].toLong() and 0xff)
        return (value % 10000).toString().padStart(4, '0')
    }

    /** QR check: the same inputs as the code at full 256-bit strength. Shown as a QR on the sender, scanned by the receiver. */
    fun qrProof(senderSecret: String, receiverSecret: String, senderFingerprint: String, receiverFingerprint: String): String = hex(sha256(
        "deyli-qr-v1".toByteArray(), unhex(senderSecret), unhex(receiverSecret),
        unhex(normalizeFingerprint(senderFingerprint)), unhex(normalizeFingerprint(receiverFingerprint)),
    ))
    /** Text inside the QR code: scheme, version, share id, proof. */
    fun qrPayload(shareId: String, proof: String) = "fileer-verify:1:$shareId:$proof"
    private val QR = Regex("^fileer-verify:1:([a-fA-F0-9-]{16,64}):([a-fA-F0-9]{64})$")
    /** Share id and proof, both lowercase; null if the text is not a fileER QR code. */
    fun parseQrPayload(text: String?): Pair<String, String>? = QR.matchEntire((text ?: "").trim())?.let { it.groupValues[1].lowercase() to it.groupValues[2].lowercase() }
    /** Announced in GET /v1/info so senders know what an older peer cannot take. */
    val FEATURES = listOf("text", "qr")
    /** Characters (UTF-16 code units, like JavaScript's length) in one text message. */
    const val MAX_TEXT = 64 * 1024

    /** Choices for how long a share's 4-digit code stays valid, in minutes. 0 = no timer. */
    val CODE_TIMEOUTS = listOf(0, 2, 5, 15)
    const val DEFAULT_CODE_TIMEOUT = 5

    /**
     * Milliseconds a sender waits for the receiver, from the `codeTtl` (ms) in its reveal answer: 0 = no timer, null = an older app.
     * The extra 30 seconds let the receiver's own answer arrive first.
     */
    fun answerWait(codeTtl: Long?): Long = when {
        codeTtl == null || codeTtl < 0 -> 10 * 60 * 1000L
        codeTtl == 0L -> Long.MAX_VALUE
        else -> minOf(codeTtl, CODE_TIMEOUTS.max() * 60_000L) + 30_000L
    }

    fun chunkCount(size: Long): Int = ((size + CHUNK_SIZE - 1) / CHUNK_SIZE).toInt()
    fun chunkRange(size: Long, index: Int): LongRange { val start = index * CHUNK_SIZE; return start until minOf(size, start + CHUNK_SIZE) }
    fun chunkLength(size: Long, index: Int): Long { val start = index * CHUNK_SIZE; return maxOf(0L, minOf(size, start + CHUNK_SIZE) - start) }

    private val RESERVED = Regex("^(con|prn|aux|nul|com\\d|lpt\\d)(\\..*)?$", RegexOption.IGNORE_CASE)
    private val FORBIDDEN = Regex("[\\u0000-\\u001f\\u007f<>:\"|?*]")
    private val TRAILING = Regex("[. ]+$")

    /** Turns an offered relative path into safe segments: no absolute paths, drive letters, "..", control or reserved names. */
    fun safeSegments(relativePath: String?): List<String> {
        val segments = (relativePath ?: "").split(Regex("[\\\\/]+"))
            .map { it.replace(FORBIDDEN, "").replace(TRAILING, "").trim() }
            .filter { it.isNotEmpty() && it != "." && it != ".." }
            .map { if (RESERVED.matches(it)) "_$it" else it }
            .map { if (it.length > 200) it.substring(0, 200) else it }
        return if (segments.isEmpty()) listOf("file") else segments.takeLast(16)
    }

    private val ADJECTIVES = listOf("Amber", "Brave", "Calm", "Clever", "Cosy", "Daring", "Eager", "Fancy", "Gentle", "Happy", "Jolly", "Kind", "Lucky", "Mellow", "Nimble", "Proud", "Quick", "Quiet", "Rapid", "Shiny", "Snowy", "Sunny", "Swift", "Tidy", "Witty", "Zesty")
    private val ANIMALS = listOf("Otter" to "🦦", "Fox" to "🦊", "Panda" to "🐼", "Koala" to "🐨", "Tiger" to "🐯", "Owl" to "🦉", "Frog" to "🐸", "Whale" to "🐳", "Bee" to "🐝", "Turtle" to "🐢", "Parrot" to "🦜", "Hedgehog" to "🦔", "Penguin" to "🐧", "Octopus" to "🐙", "Lion" to "🦁", "Rabbit" to "🐰", "Dolphin" to "🐬", "Badger" to "🦡", "Flamingo" to "🦩", "Unicorn" to "🦄")

    /** A random two-word name and matching emoji. Names are labels, not identity. */
    fun randomName(): Pair<String, String> {
        val (animal, emoji) = ANIMALS[random.nextInt(ANIMALS.size)]
        return "${ADJECTIVES[random.nextInt(ADJECTIVES.size)]} $animal" to emoji
    }

    /** Accepts current device types and the raw Node.js names older desktops sent (darwin, win32). */
    fun normalizePlatform(raw: String?): String = when (val value = (raw ?: "").lowercase()) {
        "darwin", "mac", "macos" -> "macos"
        "win32", "windows" -> "windows"
        "ios", "ipados", "android", "linux" -> value
        "" -> ""
        else -> "linux"
    }
}
