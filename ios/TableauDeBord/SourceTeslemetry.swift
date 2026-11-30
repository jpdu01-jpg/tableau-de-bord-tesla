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
}

@MainActor
final class SourceTeslemetry {
  enum Etat { case connexion, ok, erreur }
  private(set) var etat = Etat.connexion
  private(set) var journal: [String] = []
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
    tache = Task { [weak self] in
      while !Task.isCancelled {
        var attente: UInt64 = 10
        do {
          let vin = try await Teslemetry.vin(jeton: jeton)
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

  func arreter() {
    tache?.cancel()
    tache = nil
    etat = .connexion
  }
}
