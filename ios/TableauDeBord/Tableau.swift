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
  /// Écran partagé carte + compteurs. Toucher l'écran bascule ; une destination saisie dans la Tesla l'ouvre.
  var modeCarte = false

  // Sources
  @ObservationIgnored let gps = SourceGPS()
  let teslogic = SourceTeslogic()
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
    historique = Stockage.historique(demo: demo)
    dernierMouvementEnregistre = nil
    maintenantMs = Date().timeIntervalSince1970 * 1000
    UIApplication.shared.isIdleTimerDisabled = true // l'écran reste allumé pendant le trajet

    if demo {
      simulation = Simulation(maintenantMs: maintenantMs)
      ajouterMinuterie(1) { $0.tickDemo() }
    } else {
      gps.demarrer { [weak self] p in self?.surPosition(p, maintenant: Date().timeIntervalSince1970 * 1000) }
      teslogic.demarrer { [weak self] d in self?.surBoitier(d) }
      let jeton = Reglages.jetonTeslemetry
      if !jeton.isEmpty {
        teslemetry.demarrer(jeton: jeton,
                            surMessage: { [weak self] m in self?.surTesla(m, t: Date().timeIntervalSince1970 * 1000) },
                            surEtatVoiture: { [weak self] e in self?.surEtatVoiture(e) })
      }
      ajouterMinuterie(1) { $0.maintenantMs = Date().timeIntervalSince1970 * 1000 } // horloge et durée
    }
    ajouterMinuterie(10) { $0.sauvegarder() } // le trajet survit à une fermeture de l'app
  }

  func arreter() {
    sauvegarder()
    minuteries.forEach { $0.invalidate() }
    minuteries = []
    gps.arreter()
    teslogic.arreter()
    teslemetry.arreter()
    simulation = nil
    mode = .accueil
    historique = Stockage.historique(demo: false)
    UIApplication.shared.isIdleTimerDisabled = false
  }

  /// « Nouveau trajet » : le trajet en cours est déjà dans l'historique (résumé au dernier mouvement).
  func nouveauTrajet() {
    sauvegarder()
    conduite.trajet = Trajet()
    sauvegarder()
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
    }
    choisirLimite(p)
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
    conduite.recevoirBoitier(d, t: t)
    maintenantMs = t
  }

  private func surTesla(_ m: MessageTesla, t: Double) {
    if let b = conduite.recevoirTesla(m, t: t).bascule { modeCarte = b == .ouvrir }
  }

  private func surEtatVoiture(_ e: String) {
    conduite.recevoirEtatVoiture(e)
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
