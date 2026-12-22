package com.lecto.lecto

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
import android.util.Log

/**
 * Keeps Android from ending Lecto while a lecture is being recorded.
 *
 * A phone lying on a desk with its screen off is exactly when Android looks for
 * apps to close, and an app nobody can see is given silence instead of the
 * microphone. A foreground service is how an app says "the person knows I am
 * running", and the notification is the price of it.
 *
 * It records nothing itself. If Android ever starts it after the app has gone,
 * there is nothing left to look after, and it ends.
 */
class RecordingService : Service() {

    /** What the notification says. Worded in Dart, where it can be tested. */
    data class Notice(
        val title: String,
        val text: String,
        val elapsedMs: Long,
        /** Whether the time on it is counting. */
        val ticking: Boolean,
    )

    private var awake: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (!EngineKeeper.recording) {
            answer(false)
            stopSelf()
            return START_NOT_STICKY
        }

        val shown = runCatching { goForeground() }
            .onFailure { Log.w(TAG, "Android would not keep the recording alive", it) }
            .isSuccess
        if (shown) running = this else stopSelf()
        answer(shown)

        // Never brought back by Android on its own: without the app there is no
        // recording, only a notification claiming one.
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        letSleep()
        if (running === this) running = null
        super.onDestroy()
    }

    private fun goForeground() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            // Quiet: it is there to be found, not to make a sound in a lecture.
            val channel = NotificationChannel(
                CHANNEL,
                "Recording",
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "Shown while a lecture is being recorded"
                setShowBadge(false)
            }
            getSystemService(NotificationManager::class.java)
                .createNotificationChannel(channel)
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            startForeground(
                NOTICE_ID,
                build(notice),
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE,
            )
        } else {
            startForeground(NOTICE_ID, build(notice))
        }
        stayAwake()
    }

    private fun show() {
        runCatching {
            (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
                .notify(NOTICE_ID, build(notice))
        }.onFailure { Log.w(TAG, "could not update the notification", it) }
    }

    private fun build(notice: Notice): Notification {
        val open = packageManager.getLaunchIntentForPackage(packageName)?.let {
            PendingIntent.getActivity(
                this,
                0,
                it,
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
        }

        @Suppress("DEPRECATION")
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL)
        } else {
            Notification.Builder(this).setPriority(Notification.PRIORITY_LOW)
        }

        builder
            .setSmallIcon(R.drawable.ic_stat_recording)
            .setColor(getColor(R.color.ic_launcher_background))
            .setContentTitle(notice.title)
            .setContentText(notice.text)
            .setStyle(Notification.BigTextStyle().bigText(notice.text))
            .setContentIntent(open)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(Notification.CATEGORY_SERVICE)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            // Android counts the seconds itself, so nothing has to wake up every
            // second for an hour just to change a number.
            .setShowWhen(notice.ticking)
            .setUsesChronometer(notice.ticking)
            .setWhen(System.currentTimeMillis() - notice.elapsedMs)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }
        return builder.build()
    }

    /** Keep the processor on with the screen off, so sound goes on being saved. */
    private fun stayAwake() {
        if (awake?.isHeld == true) return
        awake = (getSystemService(Context.POWER_SERVICE) as PowerManager)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "lecto:recording")
            .apply {
                setReferenceCounted(false)
                // A little past the longest recording there is, so that no
                // mistake of ours can ever drain a phone for days.
                acquire(LONGEST_MS)
            }
    }

    private fun letSleep() {
        runCatching { awake?.takeIf { it.isHeld }?.release() }
        awake = null
    }

    private fun finish() {
        letSleep()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
        stopSelf()
    }

    companion object {
        private const val TAG = "LectoRecording"
        private const val CHANNEL = "lecto_recording"
        private const val NOTICE_ID = 4201
        private const val LONGEST_MS = 9 * 60 * 60 * 1000L

        private var notice = Notice("Recording", "", 0, true)
        private var running: RecordingService? = null
        private var waiting: ((Boolean) -> Unit)? = null

        /**
         * Start looking after a recording. [done] is told whether Android agreed;
         * if not, recording still works for as long as Lecto is on screen.
         */
        fun start(context: Context, first: Notice, done: (Boolean) -> Unit) {
            notice = first
            running?.let {
                it.show()
                done(true)
                return
            }
            answer(false)
            waiting = done

            // startService and not startForegroundService: the second one ends
            // the whole app when the notification is refused, and being refused
            // is something a recording can live with. Lecto is on screen
            // whenever this is called, which is all startService asks for.
            val asked = runCatching {
                context.startService(Intent(context, RecordingService::class.java)) != null
            }.onFailure { Log.w(TAG, "could not start", it) }.getOrDefault(false)
            if (!asked) answer(false)
        }

        fun update(next: Notice) {
            notice = next
            running?.show()
        }

        fun stop() {
            answer(false)
            running?.finish()
            running = null
        }

        private fun answer(ok: Boolean) {
            waiting?.invoke(ok)
            waiting = null
        }
    }
}
