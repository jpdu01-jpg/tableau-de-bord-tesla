// Liaison Bluetooth avec la voiture : recherche, connexion, envoi et réception de messages entiers.
// Android n'accepte qu'une opération à la fois : chacune attend la fin de la précédente.
package fr.tableaudebord.app

import android.annotation.SuppressLint
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.Context
import android.os.SystemClock
import fr.tableaudebord.coeur.DEPUIS_VOITURE
import fr.tableaudebord.coeur.Recollage
import fr.tableaudebord.coeur.SERVICE_TESLA
import fr.tableaudebord.coeur.VERS_VOITURE
import fr.tableaudebord.coeur.avecLongueur
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeoutOrNull
import java.util.UUID
import kotlin.coroutines.resume

class ErreurVoiture(message: String) : Exception(message)

/** Cherche la voiture par son nom Bluetooth ; null si elle n'est pas trouvée en `delaiMs`. */
@SuppressLint("MissingPermission") // vérifié par SourceVoiture
suspend fun chercherVoiture(contexte: Context, nom: String, delaiMs: Long): BluetoothDevice? {
  val adaptateur = contexte.getSystemService(BluetoothManager::class.java)?.adapter
  if (adaptateur?.isEnabled != true) throw ErreurVoiture("Bluetooth éteint sur le téléphone")
  val radar = adaptateur.bluetoothLeScanner ?: throw ErreurVoiture("Bluetooth éteint sur le téléphone")
  return withTimeoutOrNull(delaiMs) {
    suspendCancellableCoroutine { suite ->
      val ecouteur = object : ScanCallback() {
        override fun onScanResult(type: Int, r: ScanResult) {
          if (r.scanRecord?.deviceName != nom || !suite.isActive) return
          radar.stopScan(this)
          suite.resume(r.device)
        }
        override fun onScanFailed(code: Int) { if (suite.isActive) suite.resume(null) }
      }
      suite.invokeOnCancellation { if (adaptateur.isEnabled) radar.stopScan(ecouteur) }
      // sans filtre : certains téléphones ne savent pas filtrer sur le nom
      radar.startScan(null, ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY).build(), ecouteur)
    }
  }
}

@SuppressLint("MissingPermission")
class LienBluetooth(private val contexte: Context, private val appareil: BluetoothDevice) {
  /** Messages entiers reçus ; fermé quand la liaison est coupée. */
  val recus = Channel<ByteArray>(Channel.UNLIMITED)
  private val recollage = Recollage()
  private var gatt: BluetoothGatt? = null
  private var versVoiture: BluetoothGattCharacteristic? = null
  private var tailleMorceau = 20
  @Volatile private var operation: CompletableDeferred<Boolean>? = null

  private fun fini(reussi: Boolean) { operation?.complete(reussi) }

  private val rappels = object : BluetoothGattCallback() {
    override fun onConnectionStateChange(g: BluetoothGatt, code: Int, etat: Int) {
      if (etat == BluetoothProfile.STATE_CONNECTED && code == BluetoothGatt.GATT_SUCCESS) fini(true)
      else if (etat == BluetoothProfile.STATE_DISCONNECTED || code != BluetoothGatt.GATT_SUCCESS) { fini(false); recus.close() }
    }
    override fun onMtuChanged(g: BluetoothGatt, mtu: Int, code: Int) {
      if (code == BluetoothGatt.GATT_SUCCESS) tailleMorceau = mtu - 3
      fini(true) // refusé : on garde les petits morceaux
    }
    override fun onServicesDiscovered(g: BluetoothGatt, code: Int) = fini(code == BluetoothGatt.GATT_SUCCESS)
    override fun onDescriptorWrite(g: BluetoothGatt, d: BluetoothGattDescriptor, code: Int) = fini(code == BluetoothGatt.GATT_SUCCESS)
    override fun onCharacteristicWrite(g: BluetoothGatt, c: BluetoothGattCharacteristic, code: Int) = fini(code == BluetoothGatt.GATT_SUCCESS)
    override fun onCharacteristicChanged(g: BluetoothGatt, c: BluetoothGattCharacteristic, valeur: ByteArray) = recevoir(valeur)
    @Deprecated("Android 12 et avant")
    @Suppress("DEPRECATION")
    override fun onCharacteristicChanged(g: BluetoothGatt, c: BluetoothGattCharacteristic) { c.value?.let(::recevoir) }
  }

  private fun recevoir(morceau: ByteArray) {
    for (m in recollage.ajouter(morceau.copyOf(), SystemClock.elapsedRealtime().toDouble())) recus.trySend(m)
  }

  /** Lance une opération et attend sa fin. */
  private suspend fun faire(quoi: String, delaiMs: Long = 5000, action: () -> Boolean) {
    val o = CompletableDeferred<Boolean>()
    operation = o
    if (!action() || withTimeoutOrNull(delaiMs) { o.await() } != true) throw ErreurVoiture("$quoi impossible")
  }

  @Suppress("DEPRECATION") // les anciennes méthodes marchent sur toutes les versions d'Android
  suspend fun ouvrir() {
    faire("Connexion à la voiture", 15000) {
      gatt = appareil.connectGatt(contexte, false, rappels, BluetoothDevice.TRANSPORT_LE)
      gatt != null
    }
    val g = gatt!!
    faire("Réglage de la liaison") { g.requestMtu(247) }
    faire("Lecture des services", 10000) { g.discoverServices() }
    val service = g.getService(UUID.fromString(SERVICE_TESLA)) ?: throw ErreurVoiture("Service Tesla absent")
    versVoiture = service.getCharacteristic(UUID.fromString(VERS_VOITURE))
    val lecture = service.getCharacteristic(UUID.fromString(DEPUIS_VOITURE))
    if (versVoiture == null || lecture == null) throw ErreurVoiture("Service Tesla incomplet")
    g.setCharacteristicNotification(lecture, true)
    val abonnement = lecture.getDescriptor(UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")) ?: throw ErreurVoiture("Abonnement absent")
    abonnement.value = if (lecture.properties and BluetoothGattCharacteristic.PROPERTY_INDICATE != 0) BluetoothGattDescriptor.ENABLE_INDICATION_VALUE
      else BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
    faire("Abonnement") { g.writeDescriptor(abonnement) }
  }

  @Suppress("DEPRECATION")
  suspend fun envoyer(message: ByteArray) {
    val g = gatt ?: throw ErreurVoiture("Voiture déconnectée")
    val c = versVoiture ?: throw ErreurVoiture("Voiture déconnectée")
    for (morceau in avecLongueur(message).asIterable().chunked(tailleMorceau)) {
      faire("Envoi") {
        c.writeType = BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT
        c.value = morceau.toByteArray()
        g.writeCharacteristic(c)
      }
    }
  }

  fun fermer() {
    gatt?.disconnect()
    gatt?.close()
    gatt = null
    recus.close()
  }
}
