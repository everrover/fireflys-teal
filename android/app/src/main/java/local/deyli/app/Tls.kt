package local.deyli.app

import java.net.InetAddress
import java.net.Socket
import java.security.Principal
import java.security.PrivateKey
import java.security.SecureRandom
import java.security.cert.X509Certificate
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLEngine
import javax.net.ssl.SSLSocket
import javax.net.ssl.SSLSocketFactory
import javax.net.ssl.X509ExtendedKeyManager
import javax.net.ssl.X509ExtendedTrustManager

/**
 * Mutual TLS 1.3 with this device's self-signed certificate on both sides. Certificates are not checked against any CA:
 * the peer is identified by the SHA-256 of its certificate (pinned for paired devices, otherwise bound to the share by the
 * comparison code), which the client and server code compare after every handshake.
 */
class Tls(private val identity: DeviceIdentity) {
    private val keyManager = object : X509ExtendedKeyManager() {
        override fun getClientAliases(keyType: String?, issuers: Array<out Principal>?) = arrayOf(ALIAS)
        override fun chooseClientAlias(keyType: Array<out String>?, issuers: Array<out Principal>?, socket: Socket?) = ALIAS
        override fun getServerAliases(keyType: String?, issuers: Array<out Principal>?) = arrayOf(ALIAS)
        override fun chooseServerAlias(keyType: String?, issuers: Array<out Principal>?, socket: Socket?) = ALIAS
        override fun chooseEngineClientAlias(keyType: Array<out String>?, issuers: Array<out Principal>?, engine: SSLEngine?) = ALIAS
        override fun chooseEngineServerAlias(keyType: String?, issuers: Array<out Principal>?, engine: SSLEngine?) = ALIAS
        override fun getCertificateChain(alias: String?): Array<X509Certificate> = arrayOf(identity.certificate)
        override fun getPrivateKey(alias: String?): PrivateKey = identity.privateKey
    }

    private val acceptAny = object : X509ExtendedTrustManager() {
        override fun checkClientTrusted(chain: Array<out X509Certificate>?, authType: String?) {}
        override fun checkServerTrusted(chain: Array<out X509Certificate>?, authType: String?) {}
        override fun checkClientTrusted(chain: Array<out X509Certificate>?, authType: String?, socket: Socket?) {}
        override fun checkServerTrusted(chain: Array<out X509Certificate>?, authType: String?, socket: Socket?) {}
        override fun checkClientTrusted(chain: Array<out X509Certificate>?, authType: String?, engine: SSLEngine?) {}
        override fun checkServerTrusted(chain: Array<out X509Certificate>?, authType: String?, engine: SSLEngine?) {}
        override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()
    }

    val context: SSLContext = SSLContext.getInstance("TLS").apply { init(arrayOf(keyManager), arrayOf(acceptAny), SecureRandom()) }

    /**
     * Client sockets: TLS 1.3 only, and no session resumption, so every connection shows its certificate
     * (a resumed session can hide the client certificate from the server; see HANDOFF.md).
     */
    val clientFactory: SSLSocketFactory = object : SSLSocketFactory() {
        private val base = context.socketFactory
        private fun prepare(socket: Socket): Socket {
            forgetSessions()
            (socket as? SSLSocket)?.enabledProtocols = arrayOf("TLSv1.3")
            return socket
        }
        override fun getDefaultCipherSuites(): Array<String> = base.defaultCipherSuites
        override fun getSupportedCipherSuites(): Array<String> = base.supportedCipherSuites
        override fun createSocket(s: Socket?, host: String?, port: Int, autoClose: Boolean) = prepare(base.createSocket(s, host, port, autoClose))
        override fun createSocket(host: String?, port: Int) = prepare(base.createSocket(host, port))
        override fun createSocket(host: String?, port: Int, localHost: InetAddress?, localPort: Int) = prepare(base.createSocket(host, port, localHost, localPort))
        override fun createSocket(host: InetAddress?, port: Int) = prepare(base.createSocket(host, port))
        override fun createSocket(address: InetAddress?, port: Int, localAddress: InetAddress?, localPort: Int) = prepare(base.createSocket(address, port, localAddress, localPort))
        override fun createSocket(): Socket = prepare(base.createSocket())
    }

    private fun forgetSessions() {
        val sessions = context.clientSessionContext
        runCatching { for (id in sessions.ids.toList()) sessions.getSession(id)?.invalidate() }
    }

    companion object {
        private const val ALIAS = "deyli"
        fun fingerprintOf(certificates: Array<out java.security.cert.Certificate>?): String =
            certificates?.firstOrNull()?.encoded?.let(DeyliProtocol::certFingerprint) ?: ""
    }
}
