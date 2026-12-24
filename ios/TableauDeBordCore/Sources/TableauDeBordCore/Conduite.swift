// Réunion des sources pendant un trajet : quelle valeur afficher, quand commencer un nouveau trajet.
// Portage de la logique de src/app.js (surPosition, surTesla, surTeslogic, calculerEcran), ici pure et testée.
// Toutes les heures sont en millisecondes ; `maintenant` est toujours passé par l'app (horloge du téléphone,
// ou horloge simulée en démo).
import Foundation

/// Limitation trouvée pour la route suivie (Mapbox ou OpenStreetMap), avec le nom de la route.
public struct LimiteRoute: Equatable, Sendable {
  public var limiteKmh: Double?
  public var ref: String?
  public var nom: String?
  public init(limiteKmh: Double?, ref: String? = nil, nom: String? = nil) { self.limiteKmh = limiteKmh; self.ref = ref; self.nom = nom }
}

public enum SourceLimite: String, Sendable { case voiture = "Voiture", mapbox = "Mapbox", osm = "OSM" }

/// Météo Open-Meteo à la position de la voiture.
public struct Meteo: Equatable, Sendable {
  public var ventVientDe, vitesseVent, temperature: Double
  public init(ventVientDe: Double, vitesseVent: Double, temperature: Double) {
    self.ventVientDe = ventVientDe; self.vitesseVent = vitesseVent; self.temperature = temperature
  }
}

/// Données Tesla reçues (Teslemetry ou démo), déjà converties par donneesTesla / navigationDepuisChamps.
public struct MessageTesla: Sendable {
  public var donnees = DonneesTesla()
  public var navigation = ChangementsNavigation()
  public var autopilotActif: Bool? // démo seulement (en réel : boîtier)
  public var tempBatterieC: Double? // démo seulement (en réel : boîtier)
  public var angleMortGauche, angleMortDroit: Bool? // démo seulement (en réel : boîtier)
  public init() {}
}

/// Ce que l'écran affiche, calculé à partir de toutes les sources.
public struct Ecran: Equatable, Sendable {
  public var vitesseKmh: Double
  public var limiteKmh: Double?
  public var sourceLimite: SourceLimite?
  public var nomRoute: String?
  public var regulateurKmh: Double?
  public var autopilotActif: Bool
  public var angleMortGauche, angleMortDroit: Bool // bord de l'écran orange clignotant
  public var puissanceKw: Double?
  public var consoInstantanee: Double?
  public var batteriePct: Double?
  public var tempBatterieC: Double?
  public var chauffageBatterie: Bool // voyant de préchauffage
  public var moyenneKwh100: Double?
  public var distanceKm, energieKwh, dureeS: Double
  public var vent: VentRelatif?
  public var ventKmh: Double?
  public var temperature: Double?
  public var navigation: EtatNavigation
  public var heureArrivee: Date?
  public var teslaRecente: Bool
  public var boitierRecent: Bool
  public var zoneDanger: Bool // radar fixe à proximité : « Zone de danger », jamais sa position
}

public struct Conduite: Sendable {
  /// Au-delà de 3 s sans paquet du boîtier (qui émet plusieurs fois par seconde), on revient aux autres sources.
  public static let boitierValideMs = 3000.0
  public static let teslaValideMs = 30000.0
  public static let batterieValideMs = 10 * 60000.0

  public var trajet = Trajet()
  /// Puissance des 3 dernières secondes, pour la consommation instantanée affichée
  public private(set) var puissanceLissee = PuissanceLissee()
  public private(set) var position: PositionGPS?
  public private(set) var positionRecueLe = 0.0
  public var limite: LimiteRoute?
  public var sourceLimite: SourceLimite?
  public var meteo: Meteo?
  /// Radars fixes de vitesse (radarsFrance dans l'app ; vide par défaut pour les tests).
  public var radars: [Radar] = []
  /// Numéro du radar dont la zone de danger est ouverte (nil : aucune).
  public private(set) var radarZone: Int?
  /// Vrai si la dernière position vient d'entrer dans une zone de danger (l'app joue alors son son).
  public private(set) var entreeZoneDanger = false

  // Tesla (Teslemetry ou démo)
  var puissanceTesla: Double?
  var regulateurTesla: Double?
  var autopilotTesla: Bool?
  var tempBatterieTesla: Double?
  var angleMortDemo = (gauche: false, droit: false)
  var chauffageBatterie = false // BatteryHeaterOn n'est envoyé que quand il change : on garde la dernière valeur
  var batterieTesla: Double?
  var batterieTeslaLe = 0.0
  public private(set) var derniereTesla = -Double.infinity
  public private(set) var navigation = EtatNavigation()
  var navigationRecueLe = 0.0

  // Boîtier Teslogic : dernières valeurs connues
  var boitier = DonneesTeslogic()
  public private(set) var dernierBoitier = -Double.infinity

  /// Depuis le dernier mouvement : true = mise en P ou voiture endormie, false = rapport connu et jamais P, nil = inconnu.
  public private(set) var parque: Bool?
  /// Dernier rapport de boîte connu (boîtier, Teslemetry ; « P » aussi quand la voiture s'endort).
  public private(set) var dernierRapport: String?

  public init(trajet: Trajet = Trajet()) { self.trajet = trajet }

  public func boitierRecent(_ maintenant: Double) -> Bool { maintenant - dernierBoitier < Self.boitierValideMs }

  /// Position GPS reçue. Renvoie true si un nouveau trajet vient de commencer (l'ancien est terminé).
  @discardableResult
  public mutating func recevoirPosition(_ p: PositionGPS, maintenant: Double) -> Bool {
    position = p
    positionRecueLe = maintenant
    entreeZoneDanger = false
    // Voiture garée et déplacement lent, ou boîtier hors de portée : c'est le conducteur sans sa voiture
    // (à pied, en RER… app restée ouverte), pas un trajet.
    let boitierPerdu = dernierBoitier.isFinite && !boitierRecent(maintenant)
    if deplacementAPied(dernierRapport: dernierRapport, vitesseKmh: (p.vitesse ?? 0) * 3.6, boitierPerdu: boitierPerdu) { return false }
    var nouveau = false
    let roule = (p.vitesse ?? 0) * 3.6 >= vitesseDepartKmh
    let arretFini = nouveauTrajetAuDepart(dernierMouvement: trajet.dernierMouvement, maintenant: p.t, parque: parque)
    if roule {
      // On roule : après un vrai arrêt (garé, voiture endormie, ou longue immobilité), c'est un nouveau trajet.
      if arretFini {
        trajet = Trajet()
        nouveau = true
      }
      parque = boitierRecent(maintenant) && boitier.rapport != nil ? false : nil
    }
    // Après un vrai arrêt, les déplacements lents (sortie de place au pas) n'appartiennent plus à l'ancien trajet :
    // ils repoussaient sa fin, et le départ suivant n'était plus reconnu comme un nouveau trajet.
    if roule || !arretFini { trajet.ajouterPosition(p) }
    // radar devant, sur la route où l'on roule, et sur l'itinéraire de la Tesla s'il y en a un
    let zone = suivreZoneDanger(position: Point(lat: p.lat, lon: p.lon), cap: p.cap, route: limite, trace: navigation.trace,
                                radars: radars, radarEnCours: radarZone)
    radarZone = zone.radar
    entreeZoneDanger = zone.entree
    return nouveau
  }

  /// Rapport de boîte : la mise en P marque la fin probable du trajet. Renvoie true au moment où la voiture se gare.
  @discardableResult
  public mutating func noterRapport(_ r: String) -> Bool {
    dernierRapport = r
    if r == "P" {
      let vientDeSeGarer = parque != true
      parque = true
      return vientDeSeGarer
    }
    if parque != true { parque = false }
    return false
  }

  /// Paquet du boîtier Teslogic. Renvoie true si la voiture vient de se garer.
  @discardableResult
  public mutating func recevoirBoitier(_ d: DonneesTeslogic, t: Double) -> Bool {
    let gare = d.rapport.map { noterRapport($0) } ?? false
    if let v = d.puissanceKw { boitier.puissanceKw = v }
    if let v = d.vitesseKmh { boitier.vitesseKmh = v }
    if let v = d.batteriePct { boitier.batteriePct = v }
    if let v = d.tempBatterieC { boitier.tempBatterieC = v }
    if let v = d.autopilotActif { boitier.autopilotActif = v }
    if let v = d.angleMortGauche { boitier.angleMortGauche = v }
    if let v = d.angleMortDroit { boitier.angleMortDroit = v }
    if let v = d.regulateurKmh { boitier.regulateurKmh = v }
    if let v = d.limiteKmh { boitier.limiteKmh = v }
    if let v = d.rapport { boitier.rapport = v }
    dernierBoitier = t
    if let kw = d.puissanceKw {
      trajet.ajouterPuissance(kw, t: t)
      puissanceLissee.ajouter(kw, t: t)
    }
    return gare
  }

  /// État de la voiture Teslemetry : endormie ou hors ligne = garée. Renvoie true si elle vient de se garer.
  @discardableResult
  public mutating func recevoirEtatVoiture(_ etat: String) -> Bool {
    guard ["asleep", "offline"].contains(etat) else { return false }
    chauffageBatterie = false // voiture endormie : plus de chauffage
    return noterRapport("P")
  }

  /// Données Tesla. Renvoie la bascule automatique de l'écran de navigation, s'il y en a une.
  @discardableResult
  public mutating func recevoirTesla(_ m: MessageTesla, t: Double) -> (bascule: Bascule?, gare: Bool) {
    let gare = m.donnees.rapport.map { noterRapport($0) } ?? false
    if let kw = m.donnees.puissanceKw {
      puissanceTesla = kw
      if !boitierRecent(t) { // le boîtier, bien plus précis, s'en charge
        trajet.ajouterPuissance(kw, t: t)
        puissanceLissee.ajouter(kw, t: t)
      }
    }
    if let r = m.donnees.regulateurKmh { regulateurTesla = r }
    if let a = m.autopilotActif { autopilotTesla = a }
    if let tb = m.tempBatterieC { tempBatterieTesla = tb }
    if let a = m.angleMortGauche { angleMortDemo.gauche = a }
    if let a = m.angleMortDroit { angleMortDemo.droit = a }
    if let c = m.donnees.chauffageBatterie { chauffageBatterie = c }
    if let b = m.donnees.batteriePct { batterieTesla = b; batterieTeslaLe = t }
    let avait = navigation.active
    navigation.appliquer(m.navigation)
    if m.navigation.minutesArrivee != nil { navigationRecueLe = t }
    derniereTesla = t
    return (basculeAuto(avaitDestination: avait, aDestination: navigation.active), gare)
  }

  /// Itinéraire calculé par l'app vers la destination lue dans la voiture en Bluetooth (voir Itineraire.swift).
  public mutating func recevoirItineraire(_ trace: [Point]) {
    if navigation.destinationPos != nil { navigation.trace = trace }
  }

  /// Tout ce que l'écran affiche à l'instant `maintenant`.
  public func ecran(maintenant: Double, demo: Bool = false) -> Ecran {
    let boitierOk = boitierRecent(maintenant)
    let b = boitierOk ? boitier : DonneesTeslogic()
    // vitesse affichée par la voiture si le boîtier émet, sinon celle du GPS
    let vitesse = b.vitesseKmh ?? ((position?.vitesse ?? 0) * 3.6).rounded()
    let teslaOk = maintenant - derniereTesla < Self.teslaValideMs
    let limiteVoiture = (b.limiteKmh ?? nil) != nil
    let puissance = b.puissanceKw ?? (teslaOk ? puissanceTesla : nil)
    var vent: VentRelatif?
    if let m = meteo, let cap = position?.cap { vent = ventRelatif(ventVientDe: m.ventVientDe, vitesse: m.vitesseVent, cap: cap) }
    var nav = navigation
    // les minutes restantes arrivent au plus une fois par minute : on décompte le temps écoulé depuis
    if let m = nav.minutesArrivee { nav.minutesArrivee = max(0, m - (maintenant - navigationRecueLe) / 60000) }
    let regulateur: Double? = b.regulateurKmh != nil ? (b.regulateurKmh ?? nil) : (teslaOk ? regulateurTesla : nil)
    return Ecran(
      vitesseKmh: vitesse,
      limiteKmh: limiteVoiture ? b.limiteKmh! : limite?.limiteKmh,
      sourceLimite: limiteVoiture ? .voiture : sourceLimite,
      nomRoute: [limite?.ref, limite?.nom].compactMap { $0 }.joined(separator: " · ").nilSiVide,
      regulateurKmh: regulateur,
      autopilotActif: b.autopilotActif ?? (teslaOk && autopilotTesla == true),
      // boîtier muet : pas d'alerte (elle resterait figée)
      angleMortGauche: b.angleMortGauche ?? (demo && angleMortDemo.gauche),
      angleMortDroit: b.angleMortDroit ?? (demo && angleMortDemo.droit),
      puissanceKw: puissance,
      // puissance moyennée sur 3 s : chiffre plus stable (la puissance affichée, elle, reste instantanée)
      consoInstantanee: puissance.flatMap { consoInstantanee(puissanceKw: puissanceLissee.moyenne ?? $0, vitesseKmh: vitesse) },
      batteriePct: b.batteriePct ?? (maintenant - batterieTeslaLe < Self.batterieValideMs ? batterieTesla : nil),
      tempBatterieC: b.tempBatterieC ?? (demo ? tempBatterieTesla : nil),
      chauffageBatterie: chauffageBatterie,
      moyenneKwh100: trajet.moyenneKwh100,
      distanceKm: trajet.distanceKm,
      energieKwh: trajet.energieKwh,
      dureeS: trajet.dureeS(maintenant: maintenant),
      vent: vent,
      ventKmh: vent == nil ? nil : meteo?.vitesseVent,
      temperature: meteo?.temperature,
      navigation: nav,
      heureArrivee: heureArrivee(maintenantMs: navigationRecueLe, minutes: navigation.minutesArrivee),
      teslaRecente: teslaOk,
      boitierRecent: boitierOk,
      zoneDanger: radarZone != nil
    )
  }

  /// Résumé du trajet pour l'historique, à partir du résumé précédent du même trajet (nil si rien à enregistrer).
  public func resumePourHistorique(precedent: ResumeTrajet?, maintenant: Double) -> ResumeTrajet? {
    guard let debut = trajet.debut, let fin = trajet.dernierMouvement else { return nil }
    let e = ecran(maintenant: maintenant)
    return resumeTrajet(precedent, MesuresTrajet(
      debut: debut, maintenant: fin, distanceKm: trajet.distanceKm, energieKwh: trajet.energieKwh,
      batteriePct: e.batteriePct, destination: navigation.destinationNom, temperature: e.temperature,
      ventKmh: e.ventKmh, ventFaceKmh: e.vent?.face, temperatureBatterie: e.tempBatterieC))
  }
}

extension String {
  var nilSiVide: String? { isEmpty ? nil : self }
}
