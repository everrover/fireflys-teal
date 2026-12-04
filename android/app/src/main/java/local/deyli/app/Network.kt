package local.deyli.app

import android.util.Log
import org.json.JSONObject
import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.io.IOException
import java.io.InputStream
import java.net.InetSocketAddress
import java.net.Proxy
import java.net.SocketTimeoutException
import java.net.URL
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import javax.net.ssl.HttpsURLConnection
import javax.net.ssl.SSLServerSocket
import javax.net.ssl.SSLSocket

// ---------- Server: HTTP/1.1 over mutual TLS 1.3 ----------

class PeerRequest(
    val method: String,
    val path: String,
    val headers: Map<String, String>,
    val body: LimitedInputStream,
    val contentLength: Long,
    /** SHA-256 of the client's certificate; "" when the client sent none. */
    val fingerprint: String,
    val address: String,
)

class PeerResponse(val status: Int, val body: JSONObject)

class HttpError(val status: Int, message: String, val code: String? = null) : Exception(message)

/**
 * A small HTTP/1.1 server for the peer protocol: keep-alive, Content-Length bodies, one thread per connection.
 * Bodies are streamed to the handler (chunks are 8 MB), never buffered whole.
 */
class PeerServer(private val tls: Tls, private val handler: (PeerRequest) -> PeerResponse) {
    private var socket: SSLServerSocket? = null
    private var pool: ExecutorService? = null
    @Volatile var port = 0; private set

    @Throws(IOException::class)
    fun start(port: Int) {
        stop()
        val server = tls.context.serverSocketFactory.createServerSocket() as SSLServerSocket
        server.reuseAddress = true
        server.enabledProtocols = arrayOf("TLSv1.3")
        server.wantClientAuth = true
        server.bind(InetSocketAddress(port), 64)
        val threads = Executors.newCachedThreadPool { Thread(it, "deyli-peer").apply { isDaemon = true } }
        socket = server; pool = threads; this.port = port
        Thread({
            while (!server.isClosed) {
                val client = try { server.accept() as SSLSocket } catch (_: IOException) { break }
                threads.execute { serve(client) }
            }
        }, "deyli-accept").apply { isDaemon = true }.start()
    }

    fun stop() {
        runCatching { socket?.close() }
        pool?.shutdownNow()
        socket = null; pool = null
    }

    private fun serve(socket: SSLSocket) {
        socket.use {
            try {
                socket.soTimeout = 120_000
                socket.startHandshake()
                val fingerprint = runCatching { Tls.fingerprintOf(socket.session.peerCertificates) }.getOrDefault("")
                val address = socket.inetAddress?.hostAddress?.removePrefix("::ffff:") ?: ""
                val input = BufferedInputStream(socket.inputStream, 256 * 1024)
                val output = BufferedOutputStream(socket.outputStream, 64 * 1024)
                while (true) {
                    val requestLine = readLine(input) ?: return
                    if (requestLine.isEmpty()) continue
                    val parts = requestLine.split(" ")
                    if (parts.size < 3) return
                    val headers = HashMap<String, String>()
                    while (true) {
                        val line = readLine(input) ?: return
                        if (line.isEmpty()) break
                        val colon = line.indexOf(':')
                        if (colon > 0) headers[line.substring(0, colon).trim().lowercase()] = line.substring(colon + 1).trim()
                        if (headers.size > 100) return
                    }
                    if (headers["transfer-encoding"] != null) { write(output, PeerResponse(411, JSONObject().put("error", "Send a Content-Length.")), close = true); return }
                    val length = headers["content-length"]?.toLongOrNull() ?: 0L
                    if (length < 0) return
                    if (headers["expect"]?.equals("100-continue", true) == true) { output.write("HTTP/1.1 100 Continue\r\n\r\n".toByteArray()); output.flush() }
                    val body = LimitedInputStream(input, length)
                    val path = parts[1].substringBefore('?')
                    val response = try {
                        handler(PeerRequest(parts[0].uppercase(), path, headers, body, length, fingerprint, address))
                    } catch (error: HttpError) {
                        PeerResponse(error.status, JSONObject().put("error", error.message).apply { error.code?.let { put("code", it) } })
                    } catch (error: Exception) {
                        Log.e("fileER", "peer request failed", error)
                        PeerResponse(500, JSONObject().put("error", "Internal error."))
                    }
                    val close = headers["connection"].equals("close", true)
                    if (!body.drain()) { write(output, response, close = true); return }
                    write(output, response, close)
                    if (close) return
                }
            } catch (_: IOException) { /* connection ended */ }
        }
    }

    private fun write(output: BufferedOutputStream, response: PeerResponse, close: Boolean) {
        val bytes = response.body.toString().toByteArray()
        val head = "HTTP/1.1 ${response.status} ${reason(response.status)}\r\ncontent-type: application/json\r\ncontent-length: ${bytes.size}\r\nconnection: ${if (close) "close" else "keep-alive"}\r\n\r\n"
        output.write(head.toByteArray()); output.write(bytes); output.flush()
    }

    private fun reason(status: Int) = when (status) { 200 -> "OK"; 400 -> "Bad Request"; 401 -> "Unauthorized"; 403 -> "Forbidden"; 404 -> "Not Found"; 409 -> "Conflict"; 410 -> "Gone"; 411 -> "Length Required"; 413 -> "Payload Too Large"; 422 -> "Unprocessable Entity"; 429 -> "Too Many Requests"; else -> "Error" }

    /** CRLF-terminated header line, at most 8 KB. */
    private fun readLine(input: InputStream): String? {
        val bytes = java.io.ByteArrayOutputStream()
        while (true) {
            val b = input.read()
            if (b < 0) return if (bytes.size() == 0) null else bytes.toString(Charsets.UTF_8.name())
            if (b == '\n'.code) break
            if (b != '\r'.code) bytes.write(b)
            if (bytes.size() > 8192) throw IOException("Header too long")
        }
        return bytes.toString(Charsets.UTF_8.name())
    }
}

/** The request body: exactly Content-Length bytes of the connection, so keep-alive stays in step. */
class LimitedInputStream(private val input: InputStream, private var remaining: Long) : InputStream() {
    override fun read(): Int { if (remaining <= 0) return -1; val b = input.read(); if (b >= 0) remaining--; return b }
    override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
        if (remaining <= 0) return -1
        val n = input.read(buffer, offset, minOf(length.toLong(), remaining).toInt())
        if (n > 0) remaining -= n
        return n
    }
    /** Skips what the handler left unread (up to 16 MB); false when the connection should be closed instead. */
    fun drain(): Boolean {
        if (remaining > 16L * 1024 * 1024) return false
        val scratch = ByteArray(64 * 1024)
        while (remaining > 0) if (read(scratch) < 0) return false
        return true
    }
    fun readJson(limit: Int = 16 * 1024 * 1024): JSONObject {
        if (remaining > limit) throw HttpError(413, "Request too large.")
        val text = readBytes().toString(Charsets.UTF_8)
        return try { JSONObject(text.ifBlank { "{}" }) } catch (_: Exception) { throw HttpError(400, "Invalid JSON.") }
    }
}

// ---------- Client ----------

class PeerError(message: String, val status: Int = 0, val code: String? = null) : Exception(message)

class PeerResult(val data: JSONObject, val fingerprint: String)

/** HTTPS client for another fileER app; checks the peer's certificate fingerprint on every response. */
class PeerClient(private val tls: Tls) {
    fun request(
        address: String, method: String, path: String,
        json: JSONObject? = null, body: ByteArray? = null, headers: Map<String, String> = emptyMap(),
        expectFingerprint: String? = null, timeoutMs: Int = 30_000,
    ): PeerResult {
        val (host, port) = splitAddress(address)
        val url = URL("https", if (host.contains(':')) "[$host]" else host, port, path)
        val connection = url.openConnection(Proxy.NO_PROXY) as HttpsURLConnection
        try {
            connection.sslSocketFactory = tls.clientFactory
            connection.hostnameVerifier = javax.net.ssl.HostnameVerifier { _, _ -> true } // identity is the fingerprint, not a host name
            connection.requestMethod = method
            connection.connectTimeout = minOf(timeoutMs, 10_000)
            connection.readTimeout = timeoutMs
            connection.useCaches = false
            headers.forEach { (k, v) -> connection.setRequestProperty(k, v) }
            val payload = json?.toString()?.toByteArray() ?: body
            if (json != null) connection.setRequestProperty("content-type", "application/json")
            if (payload != null) {
                connection.doOutput = true
                connection.setFixedLengthStreamingMode(payload.size)
                connection.outputStream.use { it.write(payload) }
            }
            val status = connection.responseCode
            val fingerprint = runCatching { Tls.fingerprintOf(connection.serverCertificates) }.getOrDefault("")
            if (expectFingerprint != null && fingerprint != DeyliProtocol.normalizeFingerprint(expectFingerprint)) {
                connection.disconnect()
                throw PeerError("The device presented a different certificate than expected. Stopped for safety.", 0, "fingerprint")
            }
            val stream = if (status >= 400) connection.errorStream else connection.inputStream
            val text = stream?.use { it.readBytes().toString(Charsets.UTF_8) } ?: ""
            val data = runCatching { JSONObject(text.ifBlank { "{}" }) }.getOrDefault(JSONObject())
            if (status >= 400) throw PeerError(data.optString("error").ifBlank { "Peer answered $status" }, status, data.optString("code").ifBlank { null })
            return PeerResult(data, fingerprint)
        } catch (error: PeerError) {
            throw error
        } catch (error: SocketTimeoutException) {
            connection.disconnect(); throw PeerError("The device did not answer in time.", 0, "timeout")
        } catch (error: IOException) {
            connection.disconnect(); throw PeerError(networkMessage(error), 0, "network")
        }
    }

    private fun networkMessage(error: IOException): String {
        val text = error.message ?: error.javaClass.simpleName
        return when {
            text.contains("ECONNREFUSED") || text.contains("refused", true) -> "Connection refused. Is fileER running on that device?"
            text.contains("EHOSTUNREACH") || text.contains("unreachable", true) -> "Device unreachable on this network."
            text.contains("ECONNRESET") || text.contains("reset", true) -> "Connection was reset."
            else -> text
        }
    }

    companion object {
        fun splitAddress(address: String): Pair<String, Int> {
            val value = address.trim()
            Regex("^\\[(.+)](?::(\\d+))?$").find(value)?.let { return it.groupValues[1] to (it.groupValues[2].toIntOrNull() ?: DeyliProtocol.DEFAULT_PORT) }
            val parts = value.split(":")
            if (parts.size > 2) return value to DeyliProtocol.DEFAULT_PORT
            return parts[0] to (parts.getOrNull(1)?.toIntOrNull() ?: DeyliProtocol.DEFAULT_PORT)
        }
    }
}

