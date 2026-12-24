// Relie les sources (GPS, boîtier, Teslemetry, limitations, météo, ou démo) à la logique de conduite
// (TableauDeBordCore.Conduite, testée). Aucun calcul métier ici : on transmet et on enregistre.
import Foundation
import Observation
import TableauDeBordCore
import UIKit

@Observable
@MainActor
final class Tableau {
  enum Mode { case accueil, demo, reel }

  private(set) var mode = Mode.accueil
  private(set) var conduite = Conduite()
  private(set) var maintenantMs = Date().timeIntervalSince1970 * 1000
  private(set) var historique: [ResumeTrajet] = Stockage.historique(demo: false)
  private(set) var message: String?
  /// État de la sauvegarde en ligne, affiché dans l'historique.
  private(set) var infoSauvegarde = ""
  /// Écran partagé carte + compteurs. Toucher l'écran bascule ; une destination saisie dans la Tesla l'ouvre.
  var modeCarte = false
  /// Préchauffage batterie avant une borne non Tesla : texte affiché sur la carte (nil : rien).
  private(set) var prechauffage: String?
  @ObservationIgnored private var prechauffageFaites: Set<String> = []
  @ObservationIgnored private var prechauffageCle: String?
  @ObservationIgnored private var prechauffageEnCours = false
  @ObservationIgnored private var prechauffageEssaiApres = 0.0

  // Sources
  @ObservationIgnored let gps = SourceGPS()
  let teslogic = SourceTeslogic()
  /// Bluetooth de la voiture elle-même, à la place du boîtier (choix dans les Réglages).
  let voiture = SourceVoiture()
  private(set) var lectureVoiture = Reglages.lectureVoiture
  @ObservationIgnored private var fusion = FusionTesla()
  @ObservationIgnored private let itineraire = SourceItineraire()
  /// Message court sur l'itinéraire calculé par l'app (Bluetooth Tesla), affiché sur la carte.
  private(set) var infoItineraire: String?
  @ObservationIgnored let teslemetry = SourceTeslemetry()
  @ObservationIgnored let mapbox = SourceMapbox()
  @ObservationIgnored let osm = SourceOSM()
  @ObservationIgnored let meteo = SourceMeteo()
  @ObservationIgnored private var simulation: Simulation?
  @ObservationIgnored private var minuteries: [Timer] = []
  @ObservationIgnored private var dernierMouvementEnregistre: Double?

  var demo: Bool { mode == .demo }
  var ecran: Ecran { conduite.ecran(maintenant: maintenantMs, demo: demo) }
  var trajetARreprendre: Bool { Stockage.trajetEnCours(demo: false) != nil }

  // ---------- Démarrage / arrêt ----------

  func demarrer(demo: Bool, reprendre: Bool = false) {
    arreter()
    mode = demo ? .demo : .reel
    modeCarte = false
    conduite = Conduite(trajet: reprendre ? Stockage.trajetEnCours(demo: demo) ?? Trajet() : Trajet())
    conduite.radars = radarsFrance
    prechauffage = nil
    prechauffageFaites = []
    prechauffageCle = nil
    historique = Stockage.historique(demo: demo)
    dernierMouvementEnregistre = nil
    lectureVoiture = Reglages.lectureVoiture
    fusion = FusionTesla()
    infoItineraire = nil
    maintenantMs = Date().timeIntervalSince1970 * 1000
    UIApplication.shared.isIdleTimerDisabled = true // l'écran reste allumé pendant le trajet

    if demo {
      simulation = Simulation(maintenantMs: maintenantMs)
      ajouterMinuterie(1) { $0.tickDemo() }
    } else {
      gps.demarrer { [weak self] p in self?.surPosition(p, maintenant: Date().timeIntervalSince1970 * 1000) }
      let jeton = Reglages.jetonTeslemetry
      if lectureVoiture == .teslogic {
        teslogic.demarrer { [weak self] d in self?.surBoitier(d) }
      } else {
        itineraire.remettreAZero(attendreVoiture: !jeton.isEmpty)
        connecterVoiture()
      }
      if !jeton.isEmpty {
        teslemetry.demarrer(jeton: jeton,
                            surMessage: { [weak self] m in self?.surTeslemetry(m) },
                            surEtatVoiture: { [weak self] e in self?.surEtatVoiture(e) })
      }
      ajouterMinuterie(1) { $0.maintenantMs = Date().timeIntervalSince1970 * 1000 } // horloge et durée
    }
    ajouterMinuterie(10) { $0.sauvegarder() } // le trajet survit à une fermeture de l'app
    if !demo { ajouterMinuterie(5 * 60) { $0.sauvegarderEnLigne() } } // copie en ligne régulière en route
  }

  func arreter() {
    sauvegarder()
    minuteries.forEach { $0.invalidate() }
    minuteries = []
    gps.arreter()
    teslogic.arreter()
    voiture.arreter()
    teslemetry.arreter()
    simulation = nil
    let etaitReel = mode == .reel
    mode = .accueil
    historique = Stockage.historique(demo: false)
    UIApplication.shared.isIdleTimerDisabled = false
    if etaitReel { sauvegarderEnLigne() } // fin du trajet : copie dans la sauvegarde Cloudflare
  }

  /// « Nouveau trajet » : le trajet en cours est déjà dans l'historique (résumé au dernier mouvement).
  func nouveauTrajet() {
    sauvegarder()
    conduite.trajet = Trajet()
    sauvegarder()
    sauvegarderEnLigne()
  }

  /// Bluetooth Tesla : pendant un trajet, ou depuis les Réglages (pour ajouter la clé et essayer).
  func connecterVoiture() {
    voiture.demarrer { [weak self] m in self?.surVoiture(m) }
  }

  /// Hors trajet, la voiture n'est connectée que pendant que les Réglages sont ouverts.
  func fermerReglages() {
    lectureVoiture = Reglages.lectureVoiture
    if mode != .reel { voiture.arreter() }
  }

  private func ajouterMinuterie(_ secondes: TimeInterval, _ action: @escaping (Tableau) -> Void) {
    minuteries.append(Timer.scheduledTimer(withTimeInterval: secondes, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { if let self { action(self) } }
    })
  }

  // ---------- Réception des données ----------

  private func surPosition(_ p: PositionGPS, maintenant: Double) {
    maintenantMs = maintenant
    let ancien = conduite.trajet
    if conduite.recevoirPosition(p, maintenant: maintenant) {
      enregistrerHistorique(ancien) // l'ancien trajet est fini : son résumé est déjà à jour, on le fige
      sauvegarder()
      sauvegarderEnLigne()
    }
    if conduite.entreeZoneDanger { Son.zoneDanger() } // son distinct des bips de la voiture, une fois à l'entrée
    choisirLimite(p)
    if mode == .reel && lectureVoiture == .bluetoothTesla {
      let nav = conduite.navigation
      itineraire.mettreAJour(p, arrivee: nav.destinationPos, kmVoiture: nav.kmArrivee, maintenant: maintenant) { [weak self] trace in
        self?.conduite.recevoirItineraire(trace)
      }
      if infoItineraire != itineraire.info { infoItineraire = itineraire.info }
    }
    conduite.meteo = meteo.mettreAJour(p)
    teslemetry.vitesseGpsKmh = (p.vitesse ?? 0) * 3.6
    simulation?.ventDeFaceMs = (conduite.ecran(maintenant: maintenant).vent?.face ?? 0) / 3.6
  }

  /// Mapbox si disponible ; OpenStreetMap si pas de clé, quota atteint, clé refusée ou Mapbox injoignable.
  private func choisirLimite(_ p: PositionGPS) {
    if mapbox.disponible {
      let r = mapbox.mettreAJour(p)
      if r != nil || mapbox.etat != .erreur {
        conduite.limite = r
        conduite.sourceLimite = .mapbox
        return
      }
    }
    conduite.limite = osm.mettreAJour(p)
    conduite.sourceLimite = .osm
  }

  private func surBoitier(_ d: DonneesTeslogic) {
    let t = Date().timeIntervalSince1970 * 1000
    if conduite.recevoirBoitier(d, t: t) { garee() }
    maintenantMs = t
  }

  /// Lecture reçue de la voiture par son Bluetooth. Ignorée hors trajet (Réglages).
  private func surVoiture(_ m: MessageTesla) {
    guard mode == .reel else { return }
    let t = Date().timeIntervalSince1970 * 1000
    surTesla(fusion.parBluetooth(m, t: t), t: t)
  }

  /// Avec le Bluetooth Tesla, Teslemetry complète seulement (itinéraire exact), ou prend le relais s'il ne répond plus.
  private func surTeslemetry(_ m: MessageTesla) {
    let t = Date().timeIntervalSince1970 * 1000
    surTesla(lectureVoiture == .bluetoothTesla ? fusion.parTeslemetry(m, t: t) : m, t: t)
  }

  private func surTesla(_ m: MessageTesla, t: Double) {
    let r = conduite.recevoirTesla(m, t: t)
    if !demo, let trace = m.navigation.trace { itineraire.fourni(trace ?? []) } // tracé de la voiture elle-même, par Teslemetry
    if let b = r.bascule { modeCarte = b == .ouvrir }
    if r.gare { garee() }
    if m.navigation.minutesArrivee != nil || m.navigation.destinationPos != nil { verifierPrechauffage(t: t) }
  }

  /// Préchauffage de la batterie : la voiture le fait seule vers un Superchargeur, pas vers Electra, Ionity…
  /// Quand le prochain arrêt est une borne non Tesla et que l'arrivée approche, on le demande, une fois par borne.
  private func verifierPrechauffage(t: Double) {
    guard demo || !Reglages.jetonTeslemetry.isEmpty else { return } // la commande passe par Teslemetry
    let nav = conduite.navigation
    guard nav.active, let d = deciderPrechauffage(destinationPos: nav.destinationPos, destinationNom: nav.destinationNom,
                                                  minutesArrivee: nav.minutesArrivee, temperatureC: conduite.meteo?.temperature,
                                                  bornes: bornesRecharge, faites: prechauffageFaites) else {
      prechauffageCle = nil
      prechauffage = nil
      return
    }
    if d.cle != prechauffageCle { prechauffageCle = d.cle; prechauffage = nil }
    if d.action == .attendre { prechauffage = "Préchauffage \(d.borne.nom) dans \(Int(d.dansMin.rounded())) min" }
    guard d.action == .demarrer, !prechauffageEnCours, t >= prechauffageEssaiApres else { return }
    if demo { // mode démo : pas de commande envoyée
      prechauffageFaites.insert(d.cle)
      prechauffage = "Préchauffage \(d.borne.nom) lancé (démo)"
      return
    }
    prechauffageEnCours = true
    prechauffage = "Préchauffage \(d.borne.nom) : envoi…"
    Task { [weak self] in
      guard let self else { return }
      let r = await self.teslemetry.prechauffer()
      self.prechauffageEnCours = false
      if r.ok || !r.reseau { self.prechauffageFaites.insert(d.cle) } // refus de la voiture : on ne réessaie pas
      else { self.prechauffageEssaiApres = Date().timeIntervalSince1970 * 1000 + 60000 } // réseau : nouvel essai dans 1 min
      self.prechauffage = r.ok ? "Préchauffage \(d.borne.nom) lancé" : "Préchauffage impossible : \(texteRefus(r.raison))"
    }
  }

  private func surEtatVoiture(_ e: String) {
    // le Bluetooth de la voiture répond encore : elle n'est pas endormie
    if lectureVoiture == .bluetoothTesla && fusion.bluetoothRecent(Date().timeIntervalSince1970 * 1000) { return }
    if conduite.recevoirEtatVoiture(e) { garee() }
  }

  /// La voiture vient de se garer : le trajet est sans doute fini, copie en ligne sans attendre.
  private func garee() {
    sauvegarder()
    sauvegarderEnLigne()
  }

  private func tickDemo() {
    guard var s = simulation else { return }
    let (p, v) = s.avancer()
    simulation = s
    surPosition(p, maintenant: p.t)
    var m = MessageTesla()
    m.donnees.puissanceKw = v.puissanceKw
    m.donnees.rapport = v.rapport
    m.donnees.regulateurKmh = .some(v.regulateurKmh)
    m.donnees.batteriePct = v.batteriePct
    m.autopilotActif = v.autopilotActif
    m.tempBatterieC = v.tempBatterieC
    m.angleMortGauche = v.angleMortGauche
    m.angleMortDroit = v.angleMortDroit
    m.donnees.chauffageBatterie = v.chauffageBatterie
    if let n = v.navigation { m.navigation = n }
    surTesla(m, t: p.t)
  }

  // ---------- Enregistrement ----------

  private func sauvegarder() {
    guard mode != .accueil else { return }
    Stockage.enregistrerTrajet(conduite.trajet, demo: demo)
    enregistrerHistorique(conduite.trajet)
  }

  /// Résumé mis à jour seulement quand on a roulé depuis la dernière fois.
  private func enregistrerHistorique(_ trajet: Trajet) {
    guard let mouvement = trajet.dernierMouvement, mouvement != dernierMouvementEnregistre else { return }
    var c = conduite
    c.trajet = trajet
    guard let resume = c.resumePourHistorique(precedent: historique.first { $0.debut == trajet.debut }, maintenant: maintenantMs) else { return }
    dernierMouvementEnregistre = mouvement
    historique = majHistorique(historique, resume)
    Stockage.enregistrerHistorique(historique, demo: demo)
  }

  // ---------- Sauvegarde en ligne (seulement l'historique réel, jamais celui de la démo) ----------

  func sauvegarderEnLigne(manuel: Bool = false) {
    guard Sauvegarde.configuree else { majInfoSauvegarde(); return }
    let liste = Stockage.historique(demo: false)
    Task {
      do {
        let n = try await Sauvegarde.envoyer(liste)
        majInfoSauvegarde(manuel ? "Sauvegarde réussie : \(n) trajet\(n > 1 ? "s" : "") envoyé\(n > 1 ? "s" : "")." : nil)
      } catch {
        majInfoSauvegarde("Sauvegarde en échec : \(error.localizedDescription)") // nouvel essai plus tard
      }
    }
  }

  /// Réunit l'historique de l'iPhone et celui de la sauvegarde (trajets de l'app web compris), puis renvoie
  /// ce qui manque en ligne.
  func recupererSauvegarde() {
    Task {
      do {
        let distant = try await Sauvegarde.recuperer()
        // trajets supprimés depuis la page historique web : retirés de cet iPhone aussi
        let avant = retirerSupprimes(Stockage.historique(demo: false), await Sauvegarde.supprimes())
        let fusion = fusionnerHistoriques(avant, distant)
        Stockage.enregistrerHistorique(fusion, demo: false)
        if mode == .accueil { historique = fusion }
        let ajoutes = fusion.count - avant.count
        majInfoSauvegarde("Récupéré : \(distant.count) trajets dans la sauvegarde, \(ajoutes) ajouté\(ajoutes > 1 ? "s" : "") ici.")
        _ = try? await Sauvegarde.envoyer(fusion)
      } catch {
        majInfoSauvegarde("Récupération impossible : \(error.localizedDescription)")
      }
    }
  }

  func majInfoSauvegarde(_ texte: String? = nil) {
    if let texte { infoSauvegarde = texte; return }
    if !Sauvegarde.configuree {
      infoSauvegarde = "Sauvegarde en ligne non configurée (Réglages) : l'historique est seulement sur cet iPhone."
    } else if let d = Sauvegarde.derniere {
      infoSauvegarde = "Dernière sauvegarde en ligne : \(d.formatted(date: .abbreviated, time: .shortened))"
    } else {
      infoSauvegarde = "Sauvegarde en ligne configurée."
    }
  }

  func effacerHistorique() {
    historique = []
    Stockage.enregistrerHistorique([], demo: false)
  }

  /// Fichier CSV de l'historique (lisible par Excel / Numbers), pour la feuille de partage.
  func fichierCsv() -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "trajets-\(Date().formatted(.iso8601.year().month().day())).csv")
    try? ("\u{feff}" + historiqueCsv(historique)).write(to: url, atomically: true, encoding: .utf8) // \u{feff} : accents lus par Excel
    return url
  }
}
