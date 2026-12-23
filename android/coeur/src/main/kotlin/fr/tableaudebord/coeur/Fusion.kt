// Réunion des deux lectures de la voiture : son Bluetooth et Teslemetry (seulement si un jeton est enregistré).
// Le Bluetooth, direct et lu chaque seconde, passe avant ; Teslemetry ajoute l'itinéraire exact de la voiture, et prend le
// relais quand le Bluetooth ne répond plus. Android seulement : l'iPhone ne lit pas la voiture en Bluetooth.
package fr.tableaudebord.coeur

class FusionTesla {
  private var teslemetry = ChangementsNavigation() // dernières valeurs reçues de Teslemetry, qui n'envoie que les changements
  private var bluetoothLe = Double.NEGATIVE_INFINITY
  private var aReprendre = false // le Bluetooth a parlé : Teslemetry devra redonner sa destination
  private var traceDonnee: List<Point>? = null

  fun bluetoothRecent(t: Double) = t - bluetoothLe < BLUETOOTH_VALIDE_MS

  /** Lecture Bluetooth, complétée par l'itinéraire de Teslemetry s'il mène à la même destination (donné une seule fois). */
  fun parBluetooth(m: MessageTesla, t: Double): MessageTesla {
    bluetoothLe = t
    aReprendre = true
    if (m.navigation.destinationNom == null) return m // charge ou climatisation : rien sur la navigation
    val arrivee = m.navigation.destinationPos?.valeur
    if (arrivee == null) traceDonnee = null
    val trace = teslemetry.trace?.valeur
    if (arrivee == null || trace == null || trace === traceDonnee || !meneA(trace, arrivee)) return m
    traceDonnee = trace
    return m.copy(navigation = m.navigation.copy(trace = Recu(trace)))
  }

  /** Message Teslemetry : tel quel sans Bluetooth ; sinon seulement ce que le Bluetooth ne donne pas. */
  fun parTeslemetry(m: MessageTesla, t: Double): MessageTesla {
    var n = m.navigation
    // plus de destination : un itinéraire calculé par l'app doit disparaître aussi
    if (n.trace == null && n.destinationPos == Recu(null)) n = n.copy(trace = Recu(null))
    teslemetry = ChangementsNavigation(n.destinationNom ?: teslemetry.destinationNom, n.destinationPos ?: teslemetry.destinationPos,
      n.trace ?: teslemetry.trace)
    if (bluetoothRecent(t)) return MessageTesla(DonneesTesla(regulateurKmh = m.donnees.regulateurKmh))
    if (aReprendre) {
      aReprendre = false
      traceDonnee = null
      n = n.copy(destinationNom = teslemetry.destinationNom, destinationPos = teslemetry.destinationPos, trace = teslemetry.trace)
    }
    return m.copy(navigation = n)
  }

  companion object { const val BLUETOOTH_VALIDE_MS = 10000.0 }
}

/** L'itinéraire se termine-t-il près de cette destination ? (Sinon c'est celui de la destination précédente.) */
fun meneA(trace: List<Point>, arrivee: Point): Boolean = trace.size >= 2 && distanceM(trace.last(), arrivee) < 2000
