package app.trama.trama

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat

class RadioService : Service() {
    override fun onBind(intent: Intent?) = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val status = notification(this, false)
            .setContentText("Rádio conectado · Recebendo mensagens")
            .setOngoing(true).setOnlyAlertOnce(true).setSilent(true)
        try {
            startForeground(1001, status.build())
        } catch (_: SecurityException) {
            stopSelf()
        }
        return START_NOT_STICKY
    }

    companion object {
        private fun notification(context: Context, incoming: Boolean): NotificationCompat.Builder {
            val channel = if (incoming) "messages" else "radio"
            if (Build.VERSION.SDK_INT >= 26) {
                context.getSystemService(NotificationManager::class.java).createNotificationChannel(
                    NotificationChannel(channel, if (incoming) "Mensagens" else "Conexão com o rádio",
                        if (incoming) NotificationManager.IMPORTANCE_DEFAULT else NotificationManager.IMPORTANCE_LOW)
                )
            }
            val open = PendingIntent.getActivity(context, 0,
                Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            return NotificationCompat.Builder(context, channel)
                .setSmallIcon(R.drawable.ic_trama).setContentTitle("Trama")
                .setContentIntent(open).setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
        }

        fun reconnecting(context: Context) {
            val manager = context.getSystemService(NotificationManager::class.java)
            if (manager.activeNotifications.none { it.id == 1001 }) return
            manager.notify(1001, notification(context, false)
                .setContentText("Reconectando ao rádio…")
                .setOngoing(true).setOnlyAlertOnce(true).setSilent(true).build())
        }

        fun message(context: Context) {
            val manager = context.getSystemService(NotificationManager::class.java)
            if (Build.VERSION.SDK_INT >= 24 && !manager.areNotificationsEnabled()) return
            manager.notify(1002, notification(context, true)
                .setContentText("Você recebeu uma nova mensagem.")
                .setAutoCancel(true).build())
        }
    }
}
