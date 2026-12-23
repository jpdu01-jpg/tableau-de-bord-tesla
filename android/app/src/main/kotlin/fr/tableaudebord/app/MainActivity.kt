// Écran unique, en paysage, plein écran. Demande les autorisations (GPS, Bluetooth, notifications) au moment utile.
package fr.tableaudebord.app

import android.Manifest.permission.ACCESS_COARSE_LOCATION
import android.Manifest.permission.ACCESS_FINE_LOCATION
import android.Manifest.permission.BLUETOOTH_CONNECT
import android.Manifest.permission.BLUETOOTH_SCAN
import android.Manifest.permission.POST_NOTIFICATIONS
import android.content.Intent
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat

class MainActivity : ComponentActivity() {
  private val tableau get() = (application as TableauDeBordApp).tableau
  private var ensuite: () -> Unit = {}
  private val autorisations = registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
    ensuite() // refus : l'app continue et la pastille concernée passe au rouge
  }

  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    enableEdgeToEdge()
    WindowCompat.getInsetsController(window, window.decorView).apply {
      systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
      hide(WindowInsetsCompat.Type.systemBars())
    }
    setContent { EcranPrincipal(tableau, demarrer = ::demarrerTrajet, connecterVoiture = ::connecterVoiture) }
    if (savedInstanceState == null) lancerDemo(intent)
  }

  override fun onNewIntent(intent: Intent) {
    super.onNewIntent(intent)
    lancerDemo(intent)
  }

  /** Comme « ?demo=1 » de l'app web : adb shell am start -n fr.tableaudebord.app/.MainActivity --ez demo true */
  private fun lancerDemo(intent: Intent) {
    if (intent.getBooleanExtra("demo", false)) tableau.demarrer(demo = true)
  }

  private fun demarrerTrajet(reprendre: Boolean) {
    val demandees = if (tableau.reglages.vin.isEmpty()) localisation else localisation + bluetooth
    demander(if (Build.VERSION.SDK_INT >= 33) demandees + POST_NOTIFICATIONS else demandees) { tableau.demarrer(demo = false, reprendre = reprendre) }
  }

  /** La position est nécessaire aussi : Android la demande pour voir les balises Bluetooth, et la voiture en est une. */
  private fun connecterVoiture() = demander(localisation + bluetooth) { tableau.connecterVoiture() }

  private val localisation = listOf(ACCESS_FINE_LOCATION, ACCESS_COARSE_LOCATION)
  private val bluetooth = if (Build.VERSION.SDK_INT >= 31) listOf(BLUETOOTH_SCAN, BLUETOOTH_CONNECT) else emptyList()

  private fun demander(liste: List<String>, ensuite: () -> Unit) {
    this.ensuite = ensuite
    autorisations.launch(liste.toTypedArray()) // déjà accordées : réponse immédiate, sans question
  }
}
