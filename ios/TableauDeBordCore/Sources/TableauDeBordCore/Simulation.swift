// Mode démonstration : rejoue un vrai itinéraire (Fontainebleau → Auxerre, 105 km) et simule la Tesla.
// Portage de src/sources/simulation.js. Pur : on appelle avancer() une fois par seconde simulée.
import Foundation

/// Modèle simplifié de consommation d'une Model Y (kW), selon la vitesse (m/s), l'accélération (m/s²) et le vent de face (m/s).
public func puissanceModelY(vitesse: Double, acceleration: Double, ventDeFaceMs: Double = 0) -> Double {
  let masse = 2000.0, cx = 0.23, surface = 2.66, crr = 0.011, air = 1.2
  let vAir = vitesse + ventDeFaceMs
  let resistance = 0.5 * air * cx * surface * vAir * abs(vAir) + crr * masse * 9.81
  let roues = (resistance + masse * acceleration) * vitesse // W
  let batterie = roues > 0 ? roues / 0.88 : roues * 0.7 // rendement moteur / récupération
  return batterie / 1000 + 0.6 // + équipements (clim, électronique)
}

/// Point de l'itinéraire de démo : position et vitesse estimée (m/s).
public struct PointDemo: Sendable { public var lat, lon, vitesse: Double }

/// Itinéraire de démo (fichier route-demo.json, calculé par OSRM à partir d'OpenStreetMap).
public let routeDemo: [PointDemo] = {
  guard let url = Bundle.module.url(forResource: "route-demo", withExtension: "json"),
        let donnees = try? Data(contentsOf: url),
        let liste = try? JSONDecoder().decode([[Double]].self, from: donnees) else { return [] }
  return liste.map { PointDemo(lat: $0[0], lon: $0[1], vitesse: $0[2]) }
}()

/// Ce que la « voiture » simulée envoie à chaque seconde.
public struct MessageDemo: Sendable {
  public var puissanceKw: Double
  public var rapport: String
  public var regulateurKmh: Double?
  public var autopilotActif: Bool
  public var batteriePct: Double? // une fois par minute, comme la Tesla
  public var tempBatterieC: Double?
  public var angleMortGauche = false, angleMortDroit = false // en réel : boîtier Teslogic
  public var chauffageBatterie: Bool? // voyant de préchauffage (en réel : Teslemetry BatteryHeaterOn)
  public var navigation: ChangementsNavigation? // une fois par minute, après 15 s
}

public struct Simulation: Sendable {
  static let accelerationMax = 1.5 // m/s²
  static let pasS = 1.0 // une position par seconde, comme un vrai GPS
  static let capaciteKwh = 75.0 // capacité utile approximative d'une Model Y Grande Autonomie
  static let navApresS = 15.0 // la « destination est saisie dans la Tesla » après 15 s
  static let kmhMoyenNav = 85.0
  static let pauseArriveeS = 180.0 // à l'arrivée : garé (P) 3 min, puis nouveau tour

  let route: [PointDemo]
  let traceNav: [Point] // un point sur 5 suffit pour le tracé
  let cumulM: [Double]
  /// Vent de face (m/s), mis à jour par l'app à partir de la vraie météo.
  public var ventDeFaceMs = 0.0

  var i = 0, dansSegment = 0.0, vitesse = 0.0, t: Double
  var batterie = 82.0
  var derniereBatterie = -Double.infinity, derniereNav = -Double.infinity
  let debut: Double
  var gareJusqua: Double?

  public init(route: [PointDemo] = routeDemo, maintenantMs: Double) {
    self.route = route
    traceNav = route.enumerated().filter { $0.offset % 5 == 0 || $0.offset == route.count - 1 }.map { Point(lat: $0.element.lat, lon: $0.element.lon) }
    var c = [0.0]
    for k in route.indices.dropFirst() {
      c.append(c[k - 1] + distanceM(Point(lat: route[k - 1].lat, lon: route[k - 1].lon), Point(lat: route[k].lat, lon: route[k].lon)))
    }
    cumulM = c
    t = maintenantMs
    debut = maintenantMs
  }

  func point(_ k: Int) -> Point { Point(lat: route[k].lat, lon: route[k].lon) }

  /// Avance d'une seconde simulée.
  public mutating func avancer() -> (position: PositionGPS, voiture: MessageDemo) {
    let pas = Self.pasS
    if let fin = gareJusqua {
      t += pas * 1000
      let dernier = route[route.count - 1]
      let position = PositionGPS(lat: dernier.lat, lon: dernier.lon, precision: 5, vitesse: 0, cap: nil, t: t)
      if t >= fin { gareJusqua = nil; i = 0; dansSegment = 0; vitesse = 0 } // nouveau tour
      return (position, MessageDemo(puissanceKw: 0.3, rapport: "P", regulateurKmh: nil, autopilotActif: false))
    }
    let cible = route[i].vitesse * 1.08 // OSRM est prudent : on roule un peu plus vite
    let acceleration = max(-Self.accelerationMax, min(Self.accelerationMax, (cible - vitesse) / pas))
    vitesse = max(0, vitesse + acceleration * pas)
    dansSegment += vitesse * pas

    var longueur = distanceM(point(i), point(i + 1))
    while dansSegment > longueur && i < route.count - 2 {
      dansSegment -= longueur
      i += 1
      longueur = distanceM(point(i), point(i + 1))
    }
    if i == route.count - 2 && dansSegment >= longueur {
      gareJusqua = t + Self.pauseArriveeS * 1000 // arrivé : on se gare
      vitesse = 0
    }
    let p1 = point(i), p2 = point(i + 1)
    let f = longueur > 0 ? min(1, dansSegment / longueur) : 0
    t += pas * 1000
    let position = PositionGPS(lat: p1.lat + (p2.lat - p1.lat) * f, lon: p1.lon + (p2.lon - p1.lon) * f,
                               precision: 5, vitesse: vitesse, cap: capDeg(p1, p2), t: t)

    let kmh = vitesse * 3.6
    let puissance = puissanceModelY(vitesse: vitesse, acceleration: acceleration, ventDeFaceMs: ventDeFaceMs)
    batterie -= puissance * pas / 3600 / Self.capaciteKwh * 100
    var msg = MessageDemo(puissanceKw: puissance, rapport: "D",
                          regulateurKmh: kmh > 70 ? arrondiJS(kmh / 5) * 5 : nil, // régulateur au-dessus de 70 km/h
                          autopilotActif: kmh > 70)
    // Angle mort : un véhicule à gauche puis à droite, toutes les 40 s
    let cycle = (t - debut).truncatingRemainder(dividingBy: 40000)
    msg.angleMortGauche = kmh > 30 && cycle >= 10000 && cycle < 14000
    msg.angleMortDroit = kmh > 30 && cycle >= 25000 && cycle < 28000
    if t - derniereBatterie >= 60000 {
      msg.batteriePct = arrondiJS(batterie)
      msg.tempBatterieC = min(40, 12 + (t - debut) / 60000) // préchauffage en route, de 12 à 40 °C
      msg.chauffageBatterie = msg.tempBatterieC! < 40
      derniereBatterie = t
    }
    if t - debut >= Self.navApresS * 1000 && t - derniereNav >= 60000 {
      let restantKm = ((cumulM.last ?? 0) - cumulM[i] - dansSegment) / 1000
      var nav = ChangementsNavigation()
      nav.destinationNom = .some("Auxerre")
      nav.destinationPos = .some(traceNav.last)
      nav.trace = .some(traceNav)
      nav.kmArrivee = .some(restantKm)
      nav.minutesArrivee = .some(restantKm / Self.kmhMoyenNav * 60)
      nav.retardTraficMin = .some(3)
      nav.batterieArriveePct = .some(arrondiJS(batterie - restantKm * 0.17 / Self.capaciteKwh * 100))
      msg.navigation = nav
      derniereNav = t
    }
    return (position, msg)
  }
}
