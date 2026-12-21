package dev.twinko.twinko

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager

/**
 * Keeps TwinKO's process running while a scan works in the background.
 *
 * The scan itself stays in Dart.  Without a foreground service, Android
 * freezes an app soon after it leaves the screen, and the scan stops until
 * the user comes back.  This service shows the scan's progress in a
 * notification and holds a partial wake lock so the screen can turn off.
 */
class ScanService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val n = progressNotification(this, intent?.getStringExtra(EXTRA_TEXT) ?: "Starting", 0, 0)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(ONGOING_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(ONGOING_ID, n)
        }
        if (wakeLock == null) {
            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
            wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "twinko:scan").apply {
                setReferenceCounted(false)
                acquire(4 * 60 * 60 * 1000L) // a safety net; released when the scan ends
            }
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
        super.onDestroy()
    }

    // The scan cannot go on without the app; don't outlive it.
    override fun onTaskRemoved(rootIntent: Intent?) {
        stopSelf()
    }

    companion object {
        private const val CHANNEL_SCAN = "scan"
        private const val CHANNEL_DONE = "scan_done"
        private const val ONGOING_ID = 1
        private const val DONE_ID = 2
        private const val EXTRA_TEXT = "text"

        fun start(context: Context, text: String) {
            ensureChannels(context)
            context.getSystemService(NotificationManager::class.java).cancel(DONE_ID)
            val intent = Intent(context, ScanService::class.java).putExtra(EXTRA_TEXT, text)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun update(context: Context, text: String, done: Int, total: Int) {
            context.getSystemService(NotificationManager::class.java)
                .notify(ONGOING_ID, progressNotification(context, text, done, total))
        }

        /** Ends the service; with [doneText], leaves a notification saying so. */
        fun stop(context: Context, doneText: String?) {
            context.stopService(Intent(context, ScanService::class.java))
            if (doneText != null) {
                ensureChannels(context)
                val n = builder(context, CHANNEL_DONE)
                    .setContentTitle("Scan finished")
                    .setContentText(doneText)
                    .setAutoCancel(true)
                    .build()
                context.getSystemService(NotificationManager::class.java).notify(DONE_ID, n)
            }
        }

        private fun ensureChannels(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val nm = context.getSystemService(NotificationManager::class.java)
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL_SCAN, "Scan progress", NotificationManager.IMPORTANCE_LOW).apply {
                    description = "Shown while TwinKO looks for similar photos"
                    setShowBadge(false)
                },
            )
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL_DONE, "Scan finished", NotificationManager.IMPORTANCE_DEFAULT).apply {
                    description = "Tells you when the photos are ready to review"
                },
            )
        }

        @Suppress("DEPRECATION")
        private fun builder(context: Context, channel: String): Notification.Builder {
            val b = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(context, channel)
            } else {
                Notification.Builder(context)
            }
            val open = context.packageManager.getLaunchIntentForPackage(context.packageName)
                ?.addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
            val pending = PendingIntent.getActivity(
                context, 0, open, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            return b.setSmallIcon(R.drawable.ic_stat_twinko).setContentIntent(pending)
        }

        private fun progressNotification(context: Context, text: String, done: Int, total: Int): Notification {
            ensureChannels(context)
            val b = builder(context, CHANNEL_SCAN)
                .setContentTitle("Finding similar photos")
                .setContentText(text)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setProgress(total, done, total <= 0)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                b.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
            }
            return b.build()
        }
    }
}
