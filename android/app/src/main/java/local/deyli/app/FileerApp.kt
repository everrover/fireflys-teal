package local.deyli.app

import android.Manifest
import android.app.Application
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.ProcessLifecycleOwner

/** Holds the one engine for the process. Transfers keep running in a foreground service while the app is in the background. */
class FileerApp : Application() {
    lateinit var engine: Engine; private set

    override fun onCreate() {
        super.onCreate()
        createChannels()
        engine = Engine(this)
        engine.onIncoming = { offer -> if (!inForeground()) notifyIncoming(offer) }
        engine.onActiveChanged = { active -> if (active) TransferService.start(this) else TransferService.stop(this) }
        engine.start()
    }

    fun inForeground() = ProcessLifecycleOwner.get().lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)

    private fun createChannels() {
        val manager = getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(NotificationChannel(CHANNEL_TRANSFERS, "Transfers", NotificationManager.IMPORTANCE_LOW).apply { description = "Progress while sending or receiving files" })
        manager.createNotificationChannel(NotificationChannel(CHANNEL_OFFERS, "Incoming shares", NotificationManager.IMPORTANCE_HIGH).apply { description = "A device wants to send you files" })
    }

    private fun notifyIncoming(offer: TransferView) {
        if (Build.VERSION.SDK_INT >= 33 && ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) return
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP), PendingIntent.FLAG_IMMUTABLE)
        val notification = NotificationCompat.Builder(this, CHANNEL_OFFERS)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle("${offer.peer.emoji} ${offer.peer.name} wants to send ${if (offer.kind == "text") "a message" else "files"}")
            .setContentText(if (offer.kind == "text") "Open fileER and type the code shown on the other device, or scan its QR code. The message is shown after you accept."
                else "${offer.fileCount} file${if (offer.fileCount == 1) "" else "s"}, ${formatBytes(offer.totalBytes)}. Open fileER and type the code shown on the other device, or scan its QR code.")
            .setContentIntent(open).setAutoCancel(true).setPriority(NotificationCompat.PRIORITY_HIGH).setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .build()
        NotificationManagerCompat.from(this).notify(offer.id.hashCode(), notification)
    }

    companion object {
        const val CHANNEL_TRANSFERS = "transfers"
        const val CHANNEL_OFFERS = "offers"
    }
}
