// Service visible (notification) pendant un vrai trajet : sans lui, Android couperait le GPS écran verrouillé.
// Il ne calcule rien : il garde seulement l'app en vie.
package fr.tableaudebord.app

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

class ServiceTrajet : Service() {
  override fun onBind(intent: Intent?): IBinder? = null

  override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
    getSystemService(NotificationManager::class.java)
      .createNotificationChannel(NotificationChannel(CANAL, "Trajet en cours", NotificationManager.IMPORTANCE_LOW))
    val ouvrir = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
    val notification = Notification.Builder(this, CANAL)
      .setSmallIcon(R.drawable.icone_notification)
      .setContentTitle("Trajet en cours")
      .setContentText("Le GPS reste actif, même écran verrouillé.")
      .setContentIntent(ouvrir)
      .setOngoing(true)
      .build()
    if (Build.VERSION.SDK_INT >= 29) startForeground(1, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION)
    else startForeground(1, notification)
    return START_NOT_STICKY
  }

  companion object {
    private const val CANAL = "trajet"
    fun demarrer(c: Context) { c.startForegroundService(Intent(c, ServiceTrajet::class.java)) }
    fun arreter(c: Context) { c.stopService(Intent(c, ServiceTrajet::class.java)) }
  }
}
