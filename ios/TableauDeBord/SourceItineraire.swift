// Itinéraire Mapbox vers la destination lue dans la voiture en Bluetooth (elle ne donne pas son tracé) :
// une requête par destination, puis seulement si l'on quitte le tracé. Même clé que les limitations de vitesse.
import Foundation
import TableauDeBordCore

@MainActor
final class SourceItineraire {
  /// Message court sous le nom de la destination, ou nil.
  private(set) var info: String?
  private var suivi = SuiviItineraire()
  private var demandee: Point?

  /// `attendreVoiture` : Teslemetry donne l'itinéraire de la voiture, on n'en calcule un que s'il manque.
  func remettreAZero(attendreVoiture: Bool) {
    suivi = SuiviItineraire(attendreVoiture: attendreVoiture)
    demandee = nil
    info = nil
  }

  /// Itinéraire reçu de la voiture elle-même (Teslemetry) : il remplace celui de Mapbox.
  func fourni(_ trace: [Point]) {
    suivi.fourni(trace)
    demandee = nil // une réponse de Mapbox en route ne l'écrasera pas
    info = nil
  }

  /// `surTrace` : liste vide quand la destination vient de changer, puis le nouveau tracé.
  func mettreAJour(_ p: PositionGPS, arrivee: Point?, kmVoiture: Double?, maintenant: Double, surTrace: @escaping ([Point]) -> Void) {
    if arrivee == nil { info = nil; demandee = nil }
    guard suivi.faut(p, arrivee: arrivee, maintenant: maintenant), let arrivee else { return }
    demandee = arrivee
    if suivi.sansTrace { surTrace([]) }
    let cle = Reglages.jetonMapbox
    guard !cle.isEmpty else { info = "clé Mapbox nécessaire pour l'itinéraire"; return }
    let adresse = urlItineraire(depart: p.point, cap: (p.vitesse ?? 0) > 1.5 ? p.cap : nil, arrivee: arrivee, jeton: cle)
    guard let url = URL(string: adresse) else { return }
    Task {
      var r = URLRequest(url: url)
      r.timeoutInterval = 15
      let reponse = try? await URLSession.shared.data(for: r)
      guard demandee == arrivee else { return } // destination changée ou itinéraire reçu entre-temps
      let code = (reponse?.1 as? HTTPURLResponse)?.statusCode ?? 0
      guard code == 200, let donnees = reponse?.0, let i = choisirItineraire(lireItineraires(donnees), kmVoiture: kmVoiture) else {
        info = code == 401 || code == 403 ? "clé Mapbox refusée" : "itinéraire indisponible, nouvel essai…"
        return
      }
      suivi.recu(i)
      // Une longueur très différente montre que la voiture prend une autre route.
      info = "itinéraire calculé : \(nombre(i.km)) km" + (kmVoiture.map { " · voiture : \(nombre($0)) km" } ?? "")
      surTrace(i.trace)
    }
  }
}
