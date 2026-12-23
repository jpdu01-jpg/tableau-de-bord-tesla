// GPS du téléphone, une position par seconde (sans les services Google : marche sur tous les téléphones Android).
package fr.tableaudebord.app

import android.Manifest.permission.ACCESS_FINE_LOCATION
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager.PERMISSION_GRANTED
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Bundle
import android.os.Looper
import fr.tableaudebord.coeur.PositionGPS
import fr.tableaudebord.coeur.capDeg
import fr.tableaudebord.coeur.distanceM

enum class EtatSource { ATTENTE, OK, ERREUR }

class SourceGPS(private val contexte: Context) {
  var etat = EtatSource.ATTENTE
    private set
  private val gestionnaire = contexte.getSystemService(LocationManager::class.java)
  private var surPosition: ((PositionGPS) -> Unit)? = null
  private var precedente: PositionGPS? = null
  private var dernierCap: Double? = null

  // Toutes les méthodes sont écrites : avant Android 11, l'absence de l'une d'elles ferait planter l'app.
  private val ecouteur = object : LocationListener {
    override fun onLocationChanged(l: Location) = recevoir(l)
    override fun onProviderEnabled(provider: String) { etat = EtatSource.ATTENTE }
    override fun onProviderDisabled(provider: String) { etat = EtatSource.ERREUR } // localisation coupée dans les réglages
    @Deprecated("Android 10 et avant")
    override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) = Unit
  }

  val autorise: Boolean get() = contexte.checkSelfPermission(ACCESS_FINE_LOCATION) == PERMISSION_GRANTED

  @SuppressLint("MissingPermission") // vérifié par « autorise »
  fun demarrer(surPosition: (PositionGPS) -> Unit) {
    precedente = null
    if (!autorise || LocationManager.GPS_PROVIDER !in gestionnaire.allProviders) {
      etat = EtatSource.ERREUR
      return
    }
    this.surPosition = surPosition
    etat = EtatSource.ATTENTE
    gestionnaire.requestLocationUpdates(LocationManager.GPS_PROVIDER, 1000L, 0f, ecouteur, Looper.getMainLooper())
  }

  fun arreter() {
    gestionnaire.removeUpdates(ecouteur)
    surPosition = null
  }

  private fun recevoir(l: Location) {
    val brute = PositionGPS(l.latitude, l.longitude, if (l.hasAccuracy()) l.accuracy.toDouble() else null, t = l.time.toDouble())
    // Vitesse ou cap parfois absents : on les calcule depuis la position précédente.
    var vitesse = if (l.hasSpeed()) l.speed.toDouble() else null
    var cap = if (l.hasBearing()) l.bearing.toDouble() else null
    precedente?.let { prec ->
      val d = distanceM(prec.point, brute.point)
      val dt = (brute.t - prec.t) / 1000
      if (vitesse == null && dt > 0) vitesse = d / dt
      if (cap == null && d > 5) cap = capDeg(prec.point, brute.point)
    }
    // À l'arrêt, le cap n'a plus de sens : on garde le dernier connu.
    if (cap != null && (vitesse ?: 0.0) > 1.5) dernierCap = cap
    val p = brute.copy(vitesse = vitesse ?: 0.0, cap = dernierCap)
    precedente = p
    etat = EtatSource.OK
    surPosition?.invoke(p)
  }
}
