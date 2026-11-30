// Limitation de vitesse : Mapbox Map Matching (source principale, clé dans les Réglages) et OpenStreetMap
// (Overpass, gratuit) en secours : pas de clé, quota atteint, clé refusée ou Mapbox injoignable.
// Portage de src/sources/mapboxLimit.js et src/sources/speedLimit.js (calculs : TableauDeBordCore).
import Foundation
import TableauDeBordCore

@MainActor
final class SourceMapbox {
  enum Etat { case attente, ok, erreur, refuse }
  static let intervalleMs = 3000.0 // une requête au plus toutes les 3 s, en roulant
  static let validiteMs = 30000.0 // au-delà, une limitation non rafraîchie n'est plus affichée
  private(set) var etat = Etat.attente
  private var trace: [PositionGPS] = []
  private var resultat: (limite: LimiteRoute, recuLe: Double)?
  private var derniereRequete = 0.0
  private var enCours = false

  static var compteur: CompteurMapbox? {
    get { UserDefaults.standard.data(forKey: "mapbox-compteur").flatMap { try? JSONDecoder().decode(CompteurMapbox.self, from: $0) } }
    set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "mapbox-compteur") }
  }

  /// Clé présente, quota non atteint, clé non refusée.
  var disponible: Bool {
    !Reglages.jetonMapbox.isEmpty && !quotaAtteint(Self.compteur, maintenant: Date().timeIntervalSince1970 * 1000) && etat != .refuse
  }

  /// À chaque position : dernière limitation connue (ou nil).
  func mettreAJour(_ p: PositionGPS) -> LimiteRoute? {
    let maintenant = Date().timeIntervalSince1970 * 1000
    trace = ajouterATrace(trace, p)
    if (p.vitesse ?? 0) > 2 && trace.count >= 2 && !enCours && maintenant - derniereRequete >= Self.intervalleMs {
      demander(trace, maintenant: maintenant)
    }
    guard let r = resultat, maintenant - r.recuLe <= Self.validiteMs else { return nil }
    return r.limite
  }

  private func demander(_ trace: [PositionGPS], maintenant: Double) {
    enCours = true
    derniereRequete = maintenant
    Self.compteur = compterRequete(Self.compteur, maintenant: maintenant)
    let url = URL(string: urlMapMatching(trace, jeton: Reglages.jetonMapbox))!
    Task {
      defer { enCours = false }
      do {
        var r = URLRequest(url: url)
        r.timeoutInterval = 8
        let (donnees, rep) = try await URLSession.shared.data(for: r)
        let code = (rep as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 || code == 403 { etat = .refuse; return } // clé invalide : OpenStreetMap prend le relais
        let reponse = try JSONDecoder().decode(ReponseMapMatching.self, from: donnees)
        if let l = limiteFinDeTrace(reponse) {
          resultat = (LimiteRoute(limiteKmh: l.limite, nom: l.nom), Date().timeIntervalSince1970 * 1000)
        }
        etat = .ok
      } catch {
        etat = .erreur
      }
    }
  }
}

@MainActor
final class SourceOSM {
  enum Etat { case attente, ok, erreur }
  // Plusieurs serveurs publics : si l'un est saturé, on essaie le suivant.
  static let serveurs = [
    "https://overpass-api.de/api/interpreter",
    "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
    "https://overpass.private.coffee/api/interpreter",
  ]
  static let rayonM = 1200.0
  static let avanceM = 600.0 // centre de la zone placé devant la voiture
  static let distanceRechargementM = 600.0
  static let delaiMinMs = 15000.0
  static let typesRoutes = "motorway|trunk|primary|secondary|tertiary|unclassified|residential|living_street|motorway_link|trunk_link|primary_link|secondary_link|tertiary_link"

  private(set) var etat = Etat.attente
  private var routes: [RouteOSM] = []
  private var centre: Point?
  private var enCours = false
  private var derniereRequete = 0.0
  private var serveur = 0

  /// À chaque position : limitation de la route la plus probable (zone téléchargée devant la voiture).
  func mettreAJour(_ p: PositionGPS) -> LimiteRoute? {
    let maintenant = Date().timeIntervalSince1970 * 1000
    let loin = centre.map { distanceM($0, p.point) > Self.distanceRechargementM } ?? true
    if loin && !enCours && maintenant - derniereRequete > Self.delaiMinMs {
      telecharger(p.cap.map { destination(p.point, cap: $0, distance: Self.avanceM) } ?? p.point, maintenant: maintenant)
    }
    guard let r = trouverRoute(routes, position: p.point, cap: p.cap) else { return nil }
    return LimiteRoute(limiteKmh: r.limite, ref: r.route.tags["ref"], nom: r.route.tags["name"])
  }

  private func telecharger(_ c: Point, maintenant: Double) {
    enCours = true
    derniereRequete = maintenant
    let requete = "[out:json][timeout:25];way(around:\(Int(Self.rayonM)),\(String(format: "%.5f,%.5f", c.lat, c.lon)))[highway~\"^(\(Self.typesRoutes))$\"];out tags geom;"
    Task {
      defer { enCours = false }
      for _ in Self.serveurs {
        var r = URLRequest(url: URL(string: Self.serveurs[serveur])!)
        r.httpMethod = "POST"
        r.timeoutInterval = 30
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        r.httpBody = "data=\(requete.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")".data(using: .utf8)
        do {
          let (donnees, rep) = try await URLSession.shared.data(for: r)
          guard (rep as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
          routes = Self.lireRoutes(donnees)
          centre = c
          etat = .ok
          return
        } catch {
          serveur = (serveur + 1) % Self.serveurs.count // serveur suivant
        }
      }
      etat = .erreur // on garde l'ancienne zone et on réessaiera
    }
  }

  static func lireRoutes(_ donnees: Data) -> [RouteOSM] {
    guard let json = (try? JSONSerialization.jsonObject(with: donnees)) as? [String: Any],
          let elements = json["elements"] as? [[String: Any]] else { return [] }
    return elements.compactMap { e in
      guard e["type"] as? String == "way", let g = e["geometry"] as? [[String: Double]] else { return nil }
      return RouteOSM(tags: e["tags"] as? [String: String] ?? [:],
                      geometrie: g.compactMap { p in p["lat"].flatMap { lat in p["lon"].map { Point(lat: lat, lon: $0) } } })
    }
  }
}

/// Vent et température Open-Meteo (gratuit, sans clé), toutes les 10 min ou après 10 km.
@MainActor
final class SourceMeteo {
  enum Etat { case attente, ok, erreur }
  private(set) var etat = Etat.attente
  private(set) var meteo: Meteo?
  private var position: Point?
  private var date = 0.0
  private var enCours = false

  func mettreAJour(_ p: PositionGPS) -> Meteo? {
    let maintenant = Date().timeIntervalSince1970 * 1000
    let perime = maintenant - date > 10 * 60000
    let loin = position.map { distanceM($0, p.point) > 10000 } ?? true
    if (perime || loin) && !enCours { telecharger(p.point, maintenant: maintenant) }
    return meteo
  }

  private func telecharger(_ pos: Point, maintenant: Double) {
    enCours = true
    date = maintenant // évite de relancer en boucle en cas d'erreur
    let url = URL(string: "https://api.open-meteo.com/v1/forecast?latitude=\(String(format: "%.3f", pos.lat))&longitude=\(String(format: "%.3f", pos.lon))&current=wind_speed_10m,wind_direction_10m,temperature_2m&wind_speed_unit=kmh")!
    Task {
      defer { enCours = false }
      do {
        let (donnees, _) = try await URLSession.shared.data(from: url)
        let c = ((try JSONSerialization.jsonObject(with: donnees)) as? [String: Any])?["current"] as? [String: Any]
        guard let dir = (c?["wind_direction_10m"] as? NSNumber)?.doubleValue,
              let v = (c?["wind_speed_10m"] as? NSNumber)?.doubleValue,
              let t = (c?["temperature_2m"] as? NSNumber)?.doubleValue else { throw URLError(.cannotParseResponse) }
        meteo = Meteo(ventVientDe: dir, vitesseVent: v, temperature: t)
        position = pos
        etat = .ok
      } catch {
        etat = .erreur
        date = Date().timeIntervalSince1970 * 1000 - 10 * 60000 + 60000 // nouvel essai dans 1 minute
      }
    }
  }
}
