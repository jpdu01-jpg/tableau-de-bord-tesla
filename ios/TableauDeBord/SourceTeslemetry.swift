// Données de la voiture via Teslemetry (flux SSE « Server-Sent Events »).
// Une app native n'est pas bloquée comme une page web : on lit api.teslemetry.com directement, sans le relais
// Cloudflare. Le jeton (trousseau) est envoyé dans l'en-tête « Authorization: Bearer ».
import Foundation
import TableauDeBordCore

enum ErreurTeslemetry: LocalizedError {
  case jetonRefuse, reponse(Int), aucunVehicule
  var errorDescription: String? {
    switch self {
    case .jetonRefuse: "Jeton Teslemetry refusé : vérifie-le dans la console Teslemetry"
    case .reponse(let code): "Teslemetry a répondu \(code)"
    case .aucunVehicule: "Aucun véhicule sur ce compte Teslemetry"
    }
  }
}

enum Teslemetry {
  static let api = URL(string: "https://api.teslemetry.com")!

  static func requete(_ chemin: String, jeton: String, requeteSup: [URLQueryItem] = []) -> URLRequest {
    var c = URLComponents(url: api.appending(path: chemin), resolvingAgainstBaseURL: false)!
    if !requeteSup.isEmpty { c.queryItems = requeteSup }
    var r = URLRequest(url: c.url!)
    r.setValue("Bearer \(jeton)", forHTTPHeaderField: "Authorization")
    return r
  }

  static func json(_ chemin: String, jeton: String) async throws -> [String: Any] {
    var r = requete(chemin, jeton: jeton)
    r.timeoutInterval = 15
    let (donnees, rep) = try await URLSession.shared.data(for: r)
    let code = (rep as? HTTPURLResponse)?.statusCode ?? 0
    if code == 401 { throw ErreurTeslemetry.jetonRefuse }
    guard (200..<300).contains(code) else { throw ErreurTeslemetry.reponse(code) }
    return (try JSONSerialization.jsonObject(with: donnees)) as? [String: Any] ?? [:]
  }

  /// VIN du premier véhicule du compte (ne réveille pas la voiture, gratuit).
  static func vin(jeton: String) async throws -> String {
    let m = try await json("/api/metadata", jeton: jeton)
    guard let vin = (m["vehicles"] as? [String: Any])?.keys.sorted().first else { throw ErreurTeslemetry.aucunVehicule }
    return vin
  }

  static func config(vin: String, jeton: String) async throws -> [String: Any] { try await json("/api/config/\(vin)", jeton: jeton) }

  /// Résultat d'une commande : ok, ou refus (raison de la voiture) ; `reseau` : erreur passagère, à réessayer.
  struct Resultat { var ok: Bool; var reseau = false; var raison: String? }

  /// Démarre le préchauffage de la batterie pour la recharge rapide (logiciel 2026.44 ou plus, clé virtuelle).
  static func demarrerPrechauffage(vin: String, jeton: String) async -> Resultat {
    var r = requete("/api/1/vehicles/\(vin)/custom_command/start_manual_preconditioning", jeton: jeton)
    r.httpMethod = "POST"
    r.setValue("application/json", forHTTPHeaderField: "Content-Type")
    r.httpBody = Data("{}".utf8)
    r.timeoutInterval = 30
    guard let (donnees, rep) = try? await URLSession.shared.data(for: r) else { return Resultat(ok: false, reseau: true, raison: "réseau injoignable") }
    let code = (rep as? HTTPURLResponse)?.statusCode ?? 0
    let corps = (try? JSONSerialization.jsonObject(with: donnees)) as? [String: Any] ?? [:]
    if code == 401 || code == 403 { return Resultat(ok: false, raison: "accès refusé (\(code)) : vérifier les droits du jeton Teslemetry") }
    guard (200..<300).contains(code) else {
      return Resultat(ok: false, reseau: code >= 500, raison: corps["error"] as? String ?? "Teslemetry a répondu \(code)")
    }
    let reponse = corps["response"] as? [String: Any] ?? corps
    if reponse["result"] as? Bool == false { return Resultat(ok: false, raison: reponse["reason"] as? String ?? "") }
    return Resultat(ok: true)
  }
}

@MainActor
final class SourceTeslemetry {
  enum Etat { case connexion, ok, erreur }
  private(set) var etat = Etat.connexion
  private(set) var journal: [String] = []
  /// VIN de la voiture, connu une fois le flux ouvert (sert aux commandes).
  private(set) var vin: String?
  private var jeton = ""
  /// Fournie par l'app : sert à deviner l'unité du régulateur.
  var vitesseGpsKmh: Double?
  private var tache: Task<Void, Never>?
  private var memoire = MemoireTesla()

  private func noter(_ texte: String) {
    journal = Array((journal + ["\(Date().formatted(date: .omitted, time: .standard)) \(texte)"]).suffix(10))
  }

  /// Écoute le flux jusqu'à arreter(). En cas de coupure : nouvel essai dans 10 s (30 s si erreur de compte).
  func demarrer(jeton: String, surMessage: @escaping (MessageTesla) -> Void, surEtatVoiture: @escaping (String) -> Void) {
    arreter()
    self.jeton = jeton
    tache = Task { [weak self] in
      while !Task.isCancelled {
        var attente: UInt64 = 10
        do {
          let vin = try await Teslemetry.vin(jeton: jeton)
          self?.vin = vin
          try await self?.ecouter(vin: vin, jeton: jeton, surMessage: surMessage, surEtatVoiture: surEtatVoiture)
          self?.noter("flux terminé, reconnexion")
        } catch is CancellationError {
          return
        } catch {
          if Task.isCancelled { return }
          self?.etat = .erreur
          self?.noter("erreur : \(error.localizedDescription)")
          attente = error is ErreurTeslemetry ? 30 : 10
        }
        try? await Task.sleep(nanoseconds: attente * 1_000_000_000)
      }
    }
  }

  private func ecouter(vin: String, jeton: String, surMessage: @escaping (MessageTesla) -> Void,
                       surEtatVoiture: @escaping (String) -> Void) async throws {
    var r = Teslemetry.requete("/sse/\(vin)", jeton: jeton, requeteSup: [URLQueryItem(name: "topics", value: "data,state")])
    r.timeoutInterval = 120 // le flux peut rester silencieux voiture endormie
    r.setValue("text/event-stream", forHTTPHeaderField: "Accept")
    let (octets, rep) = try await URLSession.shared.bytes(for: r)
    let code = (rep as? HTTPURLResponse)?.statusCode ?? 0
    if code == 401 { throw ErreurTeslemetry.jetonRefuse }
    guard (200..<300).contains(code) else { throw ErreurTeslemetry.reponse(code) }
    noter("flux ouvert (VIN …\(vin.suffix(4)))")
    var donnees = ""
    for try await ligne in octets.lines {
      // Format SSE : lignes « data: … », événement terminé par une ligne vide (que .lines peut sauter :
      // on traite donc chaque ligne data dès qu'elle forme un JSON complet).
      guard ligne.hasPrefix("data:") else { continue }
      donnees = String(ligne.dropFirst(5)).trimmingCharacters(in: .whitespaces)
      traiter(donnees, vin: vin, surMessage: surMessage, surEtatVoiture: surEtatVoiture)
    }
  }

  private func traiter(_ texte: String, vin: String, surMessage: (MessageTesla) -> Void, surEtatVoiture: (String) -> Void) {
    let maintenant = Date().timeIntervalSince1970 * 1000
    switch interpreterTeslemetry(texte, vin: vin, maintenantMs: maintenant) {
    case .etat(let e):
      noter("voiture : \(e)")
      surEtatVoiture(e)
    case .donnees(let champs, _, _):
      if etat != .ok { noter("données reçues") }
      etat = .ok
      if Reglages.uniteRegulateurMph == nil, let c = champs["CruiseSetSpeed"]?.nombre,
         let u = devinerUniteRegulateur(consigne: c, vitesseGpsKmh: vitesseGpsKmh) {
        Reglages.uniteRegulateurMph = u == .mph
      }
      var m = MessageTesla()
      // Teslemetry documente CruiseSetSpeed en mph tant que l'unité n'a pas été devinée
      m.donnees = donneesTesla(champs, &memoire, unite: Reglages.uniteRegulateurMph == false ? .kmh : .mph)
      m.navigation = navigationDepuisChamps(champs)
      surMessage(m)
    case .perime, .autre:
      break
    }
  }

  /// Préchauffage de la batterie (voir Teslemetry.demarrerPrechauffage).
  func prechauffer() async -> Teslemetry.Resultat {
    guard let vin else { return Teslemetry.Resultat(ok: false, reseau: true, raison: "voiture pas encore connue") }
    let r = await Teslemetry.demarrerPrechauffage(vin: vin, jeton: jeton)
    noter(r.ok ? "préchauffage batterie lancé" : "préchauffage refusé : \(r.raison ?? "")")
    return r
  }

  func arreter() {
    tache?.cancel()
    tache = nil
    etat = .connexion
  }
}
