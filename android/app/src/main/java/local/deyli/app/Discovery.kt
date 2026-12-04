package local.deyli.app

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.Build
import android.util.Log
import java.net.Inet4Address
import java.net.InetAddress
import java.util.concurrent.Executors

/** A fileER app announced over mDNS. Untrusted: it only suggests an address; keys are checked over TLS and by the code. */
data class NearbyService(val id: String, val name: String, val emoji: String, val fingerprint: String, val protocolVersion: Int, val address: String, val platform: String)

/**
 * mDNS through Android's NsdManager: announces `_deyli._tcp` with TXT `v id name emoji fp os`, and browses for others.
 * Resolves run one at a time (older Android allows only one resolve in flight).
 */
class Discovery(context: Context, private val onUp: (NearbyService) -> Unit, private val onDown: (String) -> Unit) {
    private val nsd = context.getSystemService(Context.NSD_SERVICE) as NsdManager
    private var registration: NsdManager.RegistrationListener? = null
    private var browsing: NsdManager.DiscoveryListener? = null
    private val ids = HashMap<String, String>() // service name -> device id
    private val queue = ArrayDeque<NsdServiceInfo>()
    private var resolving = false
    private val executor = Executors.newSingleThreadExecutor()
    private var ownId = ""

    @Synchronized
    fun start(identity: DeviceIdentity, port: Int) {
        stop()
        ownId = identity.id
        val info = NsdServiceInfo().apply {
            serviceName = "${identity.name} ${identity.id.take(4)}"
            serviceType = DeyliProtocol.SERVICE_TYPE
            setPort(port)
            setAttribute("v", DeyliProtocol.VERSION.toString())
            setAttribute("id", identity.id)
            setAttribute("name", identity.name)
            setAttribute("emoji", identity.emoji)
            setAttribute("fp", identity.fingerprint)
            setAttribute("os", DeyliProtocol.PLATFORM)
        }
        val reg = object : NsdManager.RegistrationListener {
            override fun onServiceRegistered(info: NsdServiceInfo) { Log.i(TAG, "announced ${info.serviceName}") }
            override fun onRegistrationFailed(info: NsdServiceInfo, code: Int) { Log.w(TAG, "announce failed $code") }
            override fun onServiceUnregistered(info: NsdServiceInfo) {}
            override fun onUnregistrationFailed(info: NsdServiceInfo, code: Int) {}
        }
        val browse = object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(type: String) {}
            override fun onDiscoveryStopped(type: String) {}
            override fun onStartDiscoveryFailed(type: String, code: Int) { Log.w(TAG, "browse failed $code") }
            override fun onStopDiscoveryFailed(type: String, code: Int) {}
            override fun onServiceFound(info: NsdServiceInfo) { enqueue(info) }
            override fun onServiceLost(info: NsdServiceInfo) { synchronized(this@Discovery) { ids.remove(info.serviceName) }?.let(onDown) }
        }
        runCatching { nsd.registerService(info, NsdManager.PROTOCOL_DNS_SD, reg); registration = reg }.onFailure { Log.w(TAG, "register", it) }
        runCatching { nsd.discoverServices(DeyliProtocol.SERVICE_TYPE, NsdManager.PROTOCOL_DNS_SD, browse); browsing = browse }.onFailure { Log.w(TAG, "discover", it) }
    }

    @Synchronized
    fun stop() {
        registration?.let { runCatching { nsd.unregisterService(it) } }
        browsing?.let { runCatching { nsd.stopServiceDiscovery(it) } }
        registration = null; browsing = null
        queue.clear(); ids.clear(); resolving = false
    }

    @Synchronized
    private fun enqueue(info: NsdServiceInfo) {
        if (queue.none { it.serviceName == info.serviceName }) queue.addLast(info)
        next()
    }

    @Synchronized
    private fun next() {
        if (resolving) return
        val info = queue.removeFirstOrNull() ?: return
        resolving = true
        if (Build.VERSION.SDK_INT >= 34) resolveModern(info) else resolveLegacy(info)
    }

    @Synchronized
    private fun done() { resolving = false; next() }

    @Suppress("DEPRECATION")
    private fun resolveLegacy(info: NsdServiceInfo) {
        nsd.resolveService(info, object : NsdManager.ResolveListener {
            override fun onResolveFailed(info: NsdServiceInfo, code: Int) { done() }
            override fun onServiceResolved(info: NsdServiceInfo) { found(info, listOfNotNull(info.host)); done() }
        })
    }

    private fun resolveModern(info: NsdServiceInfo) {
        if (Build.VERSION.SDK_INT < 34) return
        val callback = object : NsdManager.ServiceInfoCallback {
            var finished = false
            override fun onServiceInfoCallbackRegistrationFailed(code: Int) { if (!finished) { finished = true; done() } }
            override fun onServiceUpdated(info: NsdServiceInfo) {
                found(info, info.hostAddresses)
                if (!finished) { finished = true; runCatching { nsd.unregisterServiceInfoCallback(this) }; done() }
            }
            override fun onServiceLost() {}
            override fun onServiceInfoCallbackUnregistered() {}
        }
        runCatching { nsd.registerServiceInfoCallback(info, executor, callback) }.onFailure { done() }
    }

    private fun found(info: NsdServiceInfo, addresses: List<InetAddress>) {
        val txt = info.attributes.mapValues { (_, v) -> v?.toString(Charsets.UTF_8) ?: "" }
        val id = (txt["id"] ?: "").take(64)
        if (id.isEmpty() || id == ownId) return
        val v4 = addresses.filterIsInstance<Inet4Address>().firstOrNull { !it.isLoopbackAddress } ?: addresses.filterIsInstance<Inet4Address>().firstOrNull()
        val host = v4?.hostAddress ?: addresses.firstOrNull()?.hostAddress?.substringBefore('%')?.let { "[$it]" } ?: return
        synchronized(this) { ids[info.serviceName] = id }
        onUp(NearbyService(
            id = id, name = (txt["name"] ?: info.serviceName).take(60), emoji = (txt["emoji"] ?: "📡").take(8),
            fingerprint = txt["fp"] ?: "", protocolVersion = txt["v"]?.toIntOrNull() ?: 0, address = "$host:${info.port}",
            platform = DeyliProtocol.normalizePlatform(txt["os"]),
        ))
    }

    companion object { private const val TAG = "fileER" }
}
