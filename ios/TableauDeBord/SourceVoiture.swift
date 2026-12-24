// Données de la voiture par son propre Bluetooth (sans boîtier, sans abonnement, sans internet). Portage de SourceVoiture.kt.
// Lecture seule : la clé de l'app n'a pas le droit de commander la voiture. Protocole : Voiture.swift (paquet).
import Foundation
import Observation
import TableauDeBordCore

@MainActor
@Observable
final class SourceVoiture {
  enum Etat { case eteinte, recherche, cleAAjouter, connectee, erreur }
  private static let gareeLongtempsMs = 10 * 60000.0

  private(set) var etat = Etat.eteinte
  private(set) var message = "Non connectée"
  /// Dernière destination lue, pour la montrer dans les réglages.
  private(set) var derniereDestination: String?

  @ObservationIgnored private var lien: LienVoiture? // créé au premier usage : pas de demande d'autorisation inutile
  @ObservationIgnored private var travail: Task<Void, Never>?
  @ObservationIgnored private var ajouterCle = false

  /// `surMessage` : appelé à chaque lecture. Se reconnecte tout seul jusqu'à arreter().
  func demarrer(_ surMessage: @escaping (MessageTesla) -> Void) {
    let precedent = travail
    arreter()
    let vin = Reglages.vin
    guard vinValide(vin) else { return dire(.erreur, "VIN à saisir dans les Réglages") }
    guard let cle = Reglages.cleVoiture else { return dire(.erreur, "Clé de l'app impossible à enregistrer dans le trousseau") }
    dire(.recherche, "Recherche de la voiture…")
    let lien = self.lien ?? LienVoiture()
    self.lien = lien
    travail = Task { [weak self] in
      await precedent?.value // la liaison précédente finit de se fermer
      while !Task.isCancelled {
        do {
          try await self?.dialoguer(lien, vin: vin, cle: cle, surMessage: surMessage)
        } catch let e as ErreurVoiture {
          if !Task.isCancelled { self?.dire(.erreur, e.message) }
        } catch {} // arrêt demandé
        lien.fermer()
        try? await Task.sleep(for: .seconds(5))
      }
    }
  }

  func arreter() {
    travail?.cancel()
    ajouterCle = false
    derniereDestination = nil
    dire(.eteinte, "Non connectée")
  }

  /// À lancer à bord, carte Tesla en main.
  func demanderAjoutDeCle() { ajouterCle = true }

  /// Appelé jusqu'à 1 fois par seconde : ne redessine l'écran que si le texte change.
  private func dire(_ e: Etat, _ m: String) {
    if etat != e { etat = e }
    if message != m { message = m }
  }

  private func horloge() -> Double { ProcessInfo.processInfo.systemUptime * 1000 }

  private func dialoguer(_ lien: LienVoiture, vin: String, cle: CleVoiture, surMessage: (MessageTesla) -> Void) async throws {
    dire(.recherche, "Recherche de la voiture…")
    Reglages.voitureBluetooth = try await lien.ouvrir(nom: nomBluetooth(vin: vin), connu: Reglages.voitureBluetooth)
    let session = SessionVoiture(vin: vin, cle: cle)
    var echecs = 0
    var prochaineLente = 0.0 // charge et climatisation : toutes les 30 s
    var lente = DonneesVoiture.charge
    var gareeDepuis: Double?
    while true {
      try Task.checkCancellation()
      if !session.prete { try await ouvrirSession(lien, session, clePublique: octetsClePublique(cle)) }

      // Garée depuis longtemps : on n'interroge plus l'écran, pour laisser la voiture s'endormir.
      if let g = gareeDepuis, horloge() - g > Self.gareeLongtempsMs {
        dire(.connectee, "Voiture garée : lecture en pause")
        if try await presence(lien) == true { gareeDepuis = nil } else { try await Task.sleep(for: .seconds(10)) }
        continue
      }

      let quoi = horloge() >= prochaineLente ? lente : .conduite
      guard let demande = session.chiffrer(demandeDonnees(quoi), maintenantMs: horloge(), compression: true) else { continue }
      switch try await demander(lien, session, demande) {
      case .contenu(let octets):
        echecs = 0
        dire(.connectee, "Connectée")
        if let m = lireDonneesVoiture(octets) {
          if quoi == .conduite {
            let d = m.navigation.destinationNom ?? nil
            if d != derniereDestination { derniereDestination = d }
            gareeDepuis = m.donnees.rapport == "P" ? gareeDepuis ?? horloge() : nil
          }
          surMessage(m)
        }
        if quoi != .conduite { // la conduite tout de suite après
          if quoi == .charge { lente = .climat } else { lente = .charge; prochaineLente = horloge() + 30000 }
          continue
        }
        try await Task.sleep(for: .milliseconds(gareeDepuis == nil ? 700 : 3000))
      case .cleInconnue:
        session.fermer()
      case .refus(let erreur, let rouvrir):
        if rouvrir { session.fermer() }
        echecs += 1
        if echecs >= 5 { throw ErreurVoiture(message: texteErreur(erreur)) }
        try await Task.sleep(for: .seconds(1))
      default: // pas de réponse
        echecs += 1
        if echecs >= 3 { throw ErreurVoiture(message: "La voiture ne répond plus") }
        session.fermer()
      }
    }
  }

  /// Échange de clés ; si la voiture ne connaît pas encore l'app, attend que la clé soit ajoutée.
  private func ouvrirSession(_ lien: LienVoiture, _ session: SessionVoiture, clePublique: [UInt8]) async throws {
    var silences = 0
    while true {
      if ajouterCle {
        ajouterCle = false
        try await lien.envoyer(demandeAjoutCle(clePublique))
        dire(.cleAAjouter, "Pose ta carte Tesla sur la console centrale, puis accepte sur l'écran de la voiture.")
        try await Task.sleep(for: .seconds(3))
      }
      switch try await demander(lien, session, session.demanderSession()) {
      case .sessionPrete: return
      case .cleInconnue:
        if etat != .cleAAjouter { dire(.cleAAjouter, "Voiture trouvée. Il reste à ajouter la clé de l'app.") }
        silences = 0
        try await Task.sleep(for: .seconds(2))
      case .refus(let erreur, _):
        silences += 1
        if silences >= 5 { throw ErreurVoiture(message: texteErreur(erreur)) }
        try await Task.sleep(for: .seconds(1))
      default:
        silences += 1
        if silences >= 5 { throw ErreurVoiture(message: "La voiture ne répond pas (endormie ? ouvre une porte)") }
      }
    }
  }

  /// Envoie une demande et attend sa réponse ; nil au bout de 3 s.
  private func demander(_ lien: LienVoiture, _ session: SessionVoiture, _ d: DemandeVoiture) async throws -> ReponseVoiture? {
    try await lien.envoyer(d.octets)
    return try await lien.recevoir(3) { octets in
      let r = session.lire(octets, demande: d, maintenantMs: self.horloge())
      return r == .ignoree ? nil : r
    }
  }

  private func presence(_ lien: LienVoiture) async throws -> Bool? {
    let d = demanderPresence()
    try await lien.envoyer(d.octets)
    return try await lien.recevoir(3) { lirePresence($0, demande: d) }
  }

  private func texteErreur(_ n: Int) -> String {
    switch n {
    case 1, 2, 11: "La voiture est occupée, nouvel essai…"
    case 7: "La voiture refuse la lecture avec cette clé"
    case 12: "Ce VIN n'est pas celui de la voiture"
    case 21: "L'accès mobile est désactivé dans la voiture"
    case 25: "Réponse de la voiture trop longue pour le Bluetooth"
    default: "La voiture refuse la demande (erreur \(n))"
    }
  }
}
