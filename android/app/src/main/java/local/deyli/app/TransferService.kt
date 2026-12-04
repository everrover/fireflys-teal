package local.deyli.app

import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.launch

/**
 * Keeps the process (and Wi-Fi) awake while files are moving, so Android does not stop a long transfer
 * when the user switches apps or turns the screen off. Started and stopped by the engine.
 */
class TransferService : Service() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private var job: Job? = null
    private var wifiLock: WifiManager.WifiLock? = null
    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) { stopSelf(); return START_NOT_STICKY }
        val type = if (Build.VERSION.SDK_INT >= 29) ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC else 0
        ServiceCompat.startForeground(this, ID, build("Preparing transfer…", 0, 0), type)
        if (wifiLock == null) {
            @Suppress("DEPRECATION") val mode = if (Build.VERSION.SDK_INT >= 29) WifiManager.WIFI_MODE_FULL_LOW_LATENCY else WifiManager.WIFI_MODE_FULL_HIGH_PERF
            wifiLock = (applicationContext.getSystemService(WIFI_SERVICE) as WifiManager).createWifiLock(mode, "fileER:transfer").apply { setReferenceCounted(false); acquire() }
            wakeLock = (getSystemService(POWER_SERVICE) as PowerManager).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "fileER:transfer").apply { setReferenceCounted(false); acquire(6 * 60 * 60 * 1000L) }
        }
        if (job == null) job = scope.launch {
            (application as FileerApp).engine.state.collectLatest { snapshot ->
                val active = snapshot.transfers.filter { it.state in setOf("accepted", "sending", "connecting", "awaiting-receiver") }
                val total = active.sumOf { it.totalBytes }; val done = active.sumOf { it.doneBytes }
                val text = when {
                    active.isEmpty() -> "Finishing…"
                    active.size == 1 -> "${if (active[0].direction == "in") "Receiving from" else "Sending to"} ${active[0].peer.emoji} ${active[0].peer.name} · ${formatBytes(done)} of ${formatBytes(total)}"
                    else -> "${active.size} transfers · ${formatBytes(done)} of ${formatBytes(total)}"
                }
                val manager = getSystemService(NOTIFICATION_SERVICE) as android.app.NotificationManager
                manager.notify(ID, build(text, done, total))
            }
        }
        return START_NOT_STICKY
    }

    private fun build(text: String, done: Long, total: Long) = NotificationCompat.Builder(this, FileerApp.CHANNEL_TRANSFERS)
        .setSmallIcon(R.drawable.ic_notification)
        .setContentTitle("fileER")
        .setContentText(text)
        .setOngoing(true).setOnlyAlertOnce(true).setSilent(true)
        .setProgress(1000, if (total > 0) (done * 1000 / total).toInt() else 0, total <= 0)
        .setContentIntent(PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP), PendingIntent.FLAG_IMMUTABLE))
        .build()

    override fun onDestroy() {
        job?.cancel(); job = null
        runCatching { wifiLock?.release() }; runCatching { wakeLock?.release() }
        wifiLock = null; wakeLock = null
        super.onDestroy()
    }

    companion object {
        private const val ID = 7
        private const val ACTION_STOP = "local.deyli.app.STOP"
        fun start(context: Context) {
            // Android refuses to start a foreground service from the background; the transfer then runs while the app stays alive.
            runCatching { androidx.core.content.ContextCompat.startForegroundService(context, Intent(context, TransferService::class.java)) }
        }
        fun stop(context: Context) { runCatching { context.stopService(Intent(context, TransferService::class.java)) } }
    }
}
