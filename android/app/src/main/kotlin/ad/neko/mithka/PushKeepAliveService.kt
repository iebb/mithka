package ad.neko.mithka

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat

/**
 * Keeps the Flutter/TDLib process alive for the in-app push mode.
 *
 * A foreground service is the Android-sanctioned way to hold a socket while
 * the app is backgrounded. When the unified-push distributor is missing or FCM
 * is unavailable, this service is also the fallback so a self-hosted setup
 * still receives messages.
 *
 * Two things make the difference between "a notification that claims to keep
 * the app awake" and an actual connection:
 *
 *  * the service acquires the cached Flutter engine, because a process that is
 *    restarted by the system has no Dart isolate, no TDLib client and no
 *    socket — it would hold a notification and deliver nothing;
 *  * the restart runs through JobScheduler. An `inexactRepeating` alarm that
 *    fires `startForegroundService` is refused with
 *    ForegroundServiceStartNotAllowedException from Android 12 on, so the old
 *    path could never bring the service back once the system stopped it.
 */
class PushKeepAliveService : Service() {
    override fun onCreate() {
        super.onCreate()
        isRunning = true
        createChannels()
        // A restarted process has no Dart side at all; without this the
        // service keeps a notification and nothing else.
        try {
            CachedEngine.acquire(this)
        } catch (error: Throwable) {
            android.util.Log.w(TAG, "Could not start the cached engine", error)
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // EVERY startForegroundService() delivery arms its own five-second
        // timer, and only a startForeground() reached from THAT delivery
        // cancels it (ActiveServices.setServiceForegroundInnerLocked clears
        // SERVICE_FOREGROUND_TIMEOUT_MSG and r.fgRequired when startForeground
        // runs). The previous `foregroundRequirementSatisfied` latch answered
        // the first delivery and then skipped every later one, so the next
        // timer stayed armed until the system threw
        // ForegroundServiceDidNotStartInTimeException on the main thread and
        // killed the process — the crash on the loading page.
        if (!goForeground("onStartCommand")) {
            // A startForeground() that threw (permission, declared type, or a
            // background start that is not allowed) leaves the timer armed.
            // Only taking the service down cancels it.
            stopSelf(startId)
            // Ask the job to try again later instead of giving up for good.
            scheduleRestart()
            return START_NOT_STICKY
        }
        return START_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        scheduleRestart()
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        stopForegroundCompat()
        isRunning = false
        isForeground = false
        if (PushServiceStore.keepAliveEnabled(this)) {
            scheduleRestart()
        }
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    /// Enters the foreground for the start currently being handled.
    ///
    /// Returns false only when the platform refused the transition, in which
    /// case the caller must take the service down: staying alive without ever
    /// reaching startForeground() is what the system punishes five seconds
    /// later.
    private fun goForeground(reason: String): Boolean {
        // A fallback start is a silent safety net: it must stay invisible even
        // when the user's resident-notification switch is on. Only a
        // user-chosen in-app keep-alive may show the resident notification.
        val resident = PushServiceStore.resident(this) &&
            !PushServiceStore.keepAliveFallback(this)
        // Android never allows a foreground service without a notification.
        // The switch is about *seeing* it: when it is off the service enters
        // the foreground on a channel created at IMPORTANCE_NONE, which the
        // platform accepts but never shows in the shade or the status bar.
        val channelId = if (resident) CHANNEL_VISIBLE else CHANNEL_HIDDEN
        val notification = buildNotification(channelId, resident)
        val entered = enterForeground(notification, reason)
        isForeground = entered
        // No stopForeground() here: leaving the foreground after satisfying
        // the start turns this into an ordinary background service, which the
        // platform stops a few minutes later. The quiet channel is IMPORTANCE_MIN,
        // so the entry is silent and carries no status-bar icon.
        return entered
    }

    private fun enterForeground(notification: Notification, reason: String): Boolean {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_REMOTE_MESSAGING,
                )
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
            return true
        } catch (error: Throwable) {
            android.util.Log.w(TAG, "Failed to enter foreground", error)
            isForeground = false
            return false
        }
    }

    private fun buildNotification(channelId: String, resident: Boolean): Notification {
        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)
            ?: Intent(this, MainActivity::class.java)
        val pendingIntent = PendingIntent.getActivity(
            this,
            0,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        return NotificationCompat.Builder(this, channelId)
            .setSmallIcon(R.drawable.ic_stat_push)
            .setContentTitle(getString(R.string.push_keepalive_title))
            .setContentText(getString(R.string.push_keepalive_text))
            .setShowWhen(false)
            .setOngoing(true)
            .setSilent(!resident)
            .setContentIntent(pendingIntent)
            .setPriority(
                if (resident) NotificationCompat.PRIORITY_LOW
                else NotificationCompat.PRIORITY_MIN,
            )
            .build()
    }

    private fun createChannels() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(NotificationManager::class.java)
        val visible = NotificationChannel(
            CHANNEL_VISIBLE,
            getString(R.string.push_keepalive_channel),
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            setShowBadge(false)
            setSound(null, null)
        }
        val quiet = NotificationChannel(
            CHANNEL_QUIET,
            getString(R.string.push_keepalive_channel_quiet),
            NotificationManager.IMPORTANCE_MIN,
        ).apply {
            setShowBadge(false)
            setSound(null, null)
        }
        // IMPORTANCE_NONE is a real channel importance: startForeground() is
        // satisfied, the notification is never rendered. A fresh id, because
        // the importance of an existing channel belongs to the user once it
        // has been created and cannot be lowered from code.
        val hidden = NotificationChannel(
            CHANNEL_HIDDEN,
            getString(R.string.push_keepalive_channel_hidden),
            NotificationManager.IMPORTANCE_NONE,
        ).apply {
            setShowBadge(false)
            setSound(null, null)
        }
        manager.createNotificationChannels(listOf(visible, quiet, hidden))
    }

    /**
     * Asks for a later restart through JobScheduler.
     *
     * The previous implementation posted an `inexactRepeating` alarm whose
     * PendingIntent was `getForegroundService`: from Android 12 the delivery
     * of that alarm is a background start, the platform refuses the foreground
     * promotion, and the alarm is dropped — so a service the system stopped
     * never came back. A persisted periodic job survives reboots and Doze, and
     * its execution is an allowed moment to start the service again.
     */
    private fun scheduleRestart() {
        try {
            val scheduler = getSystemService(Context.JOB_SCHEDULER_SERVICE) as JobScheduler
            val component = ComponentName(this, PushKeepAliveJobService::class.java)
            val job = JobInfo.Builder(JOB_ID, component)
                .setPeriodic(RESTART_INTERVAL_MS)
                .setPersisted(true)
                .build()
            scheduler.schedule(job)
        } catch (error: Throwable) {
            android.util.Log.w(TAG, "Failed to schedule keep-alive restart", error)
        }
    }

    private fun stopForegroundCompat() {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                stopForeground(STOP_FOREGROUND_REMOVE)
            } else {
                @Suppress("DEPRECATION")
                stopForeground(true)
            }
        } catch (_: Throwable) {
        }
    }

    companion object {
        private const val TAG = "MithkaPush"
        private const val CHANNEL_VISIBLE = "mithka_push_keepalive"
        private const val CHANNEL_QUIET = "mithka_push_keepalive_quiet"
        private const val CHANNEL_HIDDEN = "mithka_push_keepalive_hidden"
        private const val NOTIFICATION_ID = 0x4D58
        private const val JOB_ID = 0x4D59
        private const val RESTART_INTERVAL_MS = 15 * 60 * 1000L

        @Volatile
        var isRunning: Boolean = false

        @Volatile
        var isForeground: Boolean = false

        fun start(context: Context) {
            try {
                ContextCompat.startForegroundService(
                    context.applicationContext,
                    Intent(context.applicationContext, PushKeepAliveService::class.java),
                )
            } catch (error: Throwable) {
                android.util.Log.w(TAG, "Failed to start keep-alive service", error)
            }
        }

        fun stop(context: Context) {
            try {
                val application = context.applicationContext
                (application.getSystemService(Context.JOB_SCHEDULER_SERVICE) as JobScheduler)
                    .cancel(JOB_ID)
                application.stopService(
                    Intent(application, PushKeepAliveService::class.java),
                )
            } catch (_: Throwable) {
            }
        }
    }
}

/**
 * The scheduled half of the keep-alive: a periodic job whose only task is to
 * start (or restart) [PushKeepAliveService].
 */
class PushKeepAliveJobService : JobService() {
    override fun onStartJob(params: JobParameters?): Boolean {
        PushKeepAliveService.start(this)
        return false
    }

    override fun onStopJob(params: JobParameters?): Boolean = true
}
