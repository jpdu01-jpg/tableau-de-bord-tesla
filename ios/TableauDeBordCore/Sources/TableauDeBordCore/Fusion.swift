// Réunion des deux lectures de la voiture : son Bluetooth et Teslemetry (seulement si un jeton est enregistré).
// Le Bluetooth, direct et lu chaque seconde, passe avant ; Teslemetry ajoute l'itinéraire exact de la voiture, et prend le
// relais quand le Bluetooth ne répond plus. Portage de Fusion.kt.
import Foundation

public struct FusionTesla: Sendable {
  public static let bluetoothValideMs = 10000.0
  private var teslemetry = ChangementsNavigation() // dernières valeurs reçues de Teslemetry, qui n'envoie que les changements
  private var bluetoothLe = -Double.infinity
  private var aReprendre = false // le Bluetooth a parlé : Teslemetry devra redonner sa destination
  private var traceADonner = false
  public init() {}

  public func bluetoothRecent(_ t: Double) -> Bool { t - bluetoothLe < Self.bluetoothValideMs }

  /// Lecture Bluetooth, complétée par l'itinéraire de Teslemetry s'il mène à la même destination (donné une seule fois).
  public mutating func parBluetooth(_ m: MessageTesla, t: Double) -> MessageTesla {
    bluetoothLe = t
    aReprendre = true
    guard let recue = m.navigation.destinationPos else { return m } // charge ou climatisation : rien sur la navigation
    guard let arrivee = recue else { traceADonner = true; return m }
    guard traceADonner, let trace = teslemetry.trace ?? nil, meneA(trace, arrivee) else { return m }
    traceADonner = false
    var complet = m
    complet.navigation.trace = .some(trace)
    return complet
  }

  /// Message Teslemetry : tel quel sans Bluetooth ; sinon seulement ce que le Bluetooth ne donne pas.
  public mutating func parTeslemetry(_ m: MessageTesla, t: Double) -> MessageTesla {
    var r = m
    // plus de destination : un itinéraire calculé par l'app doit disparaître aussi
    if r.navigation.trace == nil, r.navigation.destinationPos == .some(nil) { r.navigation.trace = .some(nil) }
    if let v = r.navigation.destinationNom { teslemetry.destinationNom = .some(v) }
    if let v = r.navigation.destinationPos { teslemetry.destinationPos = .some(v) }
    if let v = r.navigation.trace { teslemetry.trace = .some(v); traceADonner = true }
    if bluetoothRecent(t) {
      var reste = MessageTesla()
      reste.donnees.regulateurKmh = m.donnees.regulateurKmh
      return reste
    }
    if aReprendre {
      aReprendre = false
      traceADonner = true
      r.navigation.destinationNom = teslemetry.destinationNom
      r.navigation.destinationPos = teslemetry.destinationPos
      r.navigation.trace = teslemetry.trace
    }
    return r
  }
}

/// L'itinéraire se termine-t-il près de cette destination ? (Sinon c'est celui de la destination précédente.)
func meneA(_ trace: [Point], _ arrivee: Point) -> Bool { trace.count >= 2 && distanceM(trace.last!, arrivee) < 2000 }
