// Suivi d'un trajet : distance (GPS du téléphone) et énergie (puissance batterie) — portage de src/lib/trip.js.
import Foundation

let precisionMaxM = 35.0 // on ignore les positions GPS moins précises que ça
// La voiture n'envoie la puissance que quand elle change : au-delà de 3 min sans message, flux coupé, on n'intègre pas.
let trouMaxS = 180.0

// Fin automatique d'un trajet : il s'arrête au dernier mouvement ; au redémarrage, nouveau trajet si l'arrêt a assez duré.
public let pauseParkingMs = 5.0 * 60000 // voiture mise en P ou endormie
public let pauseSansInfoMs = 10.0 * 60000 // rapport de boîte inconnu
public let pauseMaxMs = 30.0 * 60000 // arrêt très long : nouveau trajet même sans P connu
public let vitesseDepartKmh = 5.0
// Voiture en P (ou endormie) : un déplacement lent est celui du conducteur à pied, téléphone en poche, pas un trajet.
// Au-delà de cette vitesse, on est forcément dans un véhicule (rapport P périmé : boîtier pas encore reconnecté).
public let vitessePietonMaxKmh = 20.0

/// Position à ignorer pour le trajet : voiture garée (dernier rapport connu P) et déplacement à allure de piéton.
/// Ou à n'importe quelle vitesse si le boîtier ne répond plus (`boitierPerdu` : entendu puis plus rien) : le téléphone
/// a quitté la voiture (train, RER…). Le rapport D (boîtier revenu ou Teslemetry) relance le trajet.
public func deplacementAPied(dernierRapport: String?, vitesseKmh: Double?, boitierPerdu: Bool = false) -> Bool {
  dernierRapport == "P" && (boitierPerdu || (vitesseKmh ?? 0) < vitessePietonMaxKmh)
}

/// Au redémarrage : faut-il commencer un nouveau trajet ?
/// - parque : true = mis en P / endormie ; false = rapport connu et jamais P ; nil = inconnu.
public func nouveauTrajetAuDepart(dernierMouvement: Double?, maintenant: Double, parque: Bool?) -> Bool {
  guard let dernierMouvement else { return false }
  let pause = maintenant - dernierMouvement
  if parque == false { return pause >= pauseMaxMs }
  return pause >= (parque == true ? pauseParkingMs : pauseSansInfoMs)
}

/// Puissance en kW à partir de la tension (V) et du courant (A).
public func puissanceKw(tension: Double?, courant: Double?) -> Double? {
  guard let tension, let courant else { return nil }
  return tension * courant / 1000
}

/// Consommation instantanée en kWh/100 km (nil sous 5 km/h).
public func consoInstantanee(puissanceKw: Double?, vitesseKmh: Double?) -> Double? {
  guard let puissanceKw, let vitesseKmh, vitesseKmh >= 5 else { return nil }
  return puissanceKw / vitesseKmh * 100
}

/// Durée sur laquelle la puissance est moyennée pour la consommation instantanée (affichage plus stable).
public let lissageConsoMs = 3000.0

/// Moyenne de la puissance sur les dernières secondes (avant la mesure la plus récente).
public struct PuissanceLissee: Equatable, Sendable {
  public var fenetreMs: Double
  private var mesures: [(kw: Double, t: Double)] = []
  public init(fenetreMs: Double = lissageConsoMs) { self.fenetreMs = fenetreMs }

  public mutating func ajouter(_ kw: Double, t: Double) {
    mesures.append((kw, t))
    mesures.removeAll { $0.t <= t - fenetreMs || $0.t > t }
  }

  /// Puissance moyenne en kW, nil sans mesure.
  public var moyenne: Double? { mesures.isEmpty ? nil : mesures.reduce(0) { $0 + $1.kw } / Double(mesures.count) }

  public static func == (a: Self, b: Self) -> Bool {
    a.fenetreMs == b.fenetreMs && a.mesures.map(\.kw) == b.mesures.map(\.kw) && a.mesures.map(\.t) == b.mesures.map(\.t)
  }
}

/// Position GPS : vitesse en m/s, t en millisecondes.
public struct PositionGPS: Equatable, Codable, Sendable {
  public var lat: Double, lon: Double
  public var precision: Double?
  public var vitesse: Double?
  public var cap: Double?
  public var t: Double
  public init(lat: Double, lon: Double, precision: Double? = nil, vitesse: Double? = nil, cap: Double? = nil, t: Double) {
    self.lat = lat; self.lon = lon; self.precision = precision; self.vitesse = vitesse; self.cap = cap; self.t = t
  }
  public var point: Point { Point(lat: lat, lon: lon) }
}

public struct Trajet: Equatable, Codable, Sendable {
  public struct PointDate: Equatable, Codable, Sendable { public var lat, lon, t: Double }
  public struct Puissance: Equatable, Codable, Sendable { public var kw, t: Double }

  public var distanceM = 0.0
  public var energieKwh = 0.0
  public var debut: Double? // horodatage (ms) du premier point
  public var dernierPoint: PointDate?
  public var dernierMouvement: Double? // heure (ms) de la dernière position en mouvement : la « fin » du trajet
  public var dernierePuissance: Puissance?

  public init(distanceM: Double = 0, energieKwh: Double = 0) {
    self.distanceM = distanceM; self.energieKwh = energieKwh
  }

  public mutating func ajouterPosition(_ p: PositionGPS) {
    // Heures arrondies à la milliseconde : le GPS de l'iPhone donne des fractions, or l'heure de départ sert de
    // clé (nombre entier) dans la sauvegarde en ligne.
    if debut == nil { debut = p.t.rounded() }
    if let prec = p.precision, prec > precisionMaxM { return }
    if let d0 = dernierPoint {
      let d = TableauDeBordCore.distanceM(Point(lat: d0.lat, lon: d0.lon), p.point)
      let enMouvement = (p.vitesse ?? 0) > 1 || d > 15 // filtre la « dérive » GPS à l'arrêt
      if !enMouvement { return }
      distanceM += d
      dernierMouvement = p.t.rounded()
    }
    dernierPoint = PointDate(lat: p.lat, lon: p.lon, t: p.t)
  }

  /// Puissance batterie en kW (positif = consommation), t en ms.
  public mutating func ajouterPuissance(_ kw: Double, t: Double) {
    if debut == nil { debut = t.rounded() }
    if let prec = dernierePuissance {
      let dt = (t - prec.t) / 1000
      if dt > 0 && dt <= trouMaxS { energieKwh += prec.kw * dt / 3600 } // la valeur précédente est restée valable
    }
    dernierePuissance = Puissance(kw: kw, t: t)
  }

  public var distanceKm: Double { distanceM / 1000 }

  /// Trajet enregistré par une version qui gardait les fractions de milliseconde : heures arrondies.
  public mutating func arrondirHeures() {
    debut = debut?.rounded()
    dernierMouvement = dernierMouvement?.rounded()
  }

  /// Consommation moyenne en kWh/100 km (nil tant que moins de 1 km parcouru).
  public var moyenneKwh100: Double? { distanceKm < 1 ? nil : energieKwh / distanceKm * 100 }

  public func dureeS(maintenant: Double) -> Double {
    guard let debut else { return 0 }
    return max(0, (maintenant - debut) / 1000)
  }
}
