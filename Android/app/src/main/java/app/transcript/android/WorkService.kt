package app.transcript.android

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.IBinder

/** Does no work itself. While it runs, Android won't pause the app when the person switches away. */
class WorkService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        getSystemService(NotificationManager::class.java)
            .createNotificationChannel(NotificationChannel("work", "Transcribing", NotificationManager.IMPORTANCE_LOW))
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        val notification = Notification.Builder(this, "work").setSmallIcon(R.drawable.ic_quote).setContentTitle("Transcript is working")
            .setContentIntent(open).setOngoing(true).build()
        startForeground(1, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        return START_NOT_STICKY
    }

    /** Android limits this to a few hours a day. Work simply pauses in the background after that. */
    override fun onTimeout(startId: Int, fgsType: Int) = stopSelf()

    companion object {
        private var jobs = 0

        fun begin(context: Context) { if (jobs++ == 0) runCatching { context.startService(Intent(context, WorkService::class.java)) } }

        fun end(context: Context) { if (--jobs == 0) context.stopService(Intent(context, WorkService::class.java)) }
    }
}
