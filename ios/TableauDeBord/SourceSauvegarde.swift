// Sauvegarde en ligne de l'historique, via le Worker Cloudflare « sauvegarde-trajets » (relais/sauvegarde-worker.js).
// La même base que l'app web : les trajets des deux apps se retrouvent ensemble. Adresse dans les réglages,
// mot de passe dans le trousseau ; il voyage dans un en-tête, jamais dans l'adresse.
import Foundation
import TableauDeBordCore

enum ErreurSauvegarde: LocalizedError {
  case injoignable, motDePasse, origine, reponse(String)
  var errorDescription: String? {
    switch self {
    case .injoignable: "Sauvegarde injoignable : pas de réseau, ou adresse du Worker incorrecte"
    case .motDePasse: "Mot de passe de sauvegarde refusé"
    case .origine: "Le Worker refuse l'app (ORIGINES dans relais/sauvegarde-worker.js)"
    case .reponse(let m): m
    }
  }
}

@MainActor
enum Sauvegarde {
  /// Le Worker n'accepte que les requêtes venant de la page de l'app web (en-tête Origin) : l'app native se présente
  /// avec la même origine. La vraie protection reste le mot de passe.
  static let origine = "https://jpdu01-jpg.github.io"
  private static var enCours = false

  static var configuree: Bool { !Reglages.adresseSauvegarde.isEmpty && !Reglages.motDePasseSauvegarde.isEmpty }

  static var derniere: Date? {
    get { UserDefaults.standard.object(forKey: "sauvegarde-derniere") as? Date }
    set { UserDefaults.standard.set(newValue, forKey: "sauvegarde-derniere") }
  }

  /// Trajets déjà sauvegardés (départ → fin envoyée) : seuls les nouveaux ou prolongés sont renvoyés.
  static var envoyes: TrajetsEnvoyes {
    get {
      guard let d = UserDefaults.standard.data(forKey: "sauvegarde-envoyes"),
            let paires = try? JSONDecoder().decode([[Double]].self, from: d) else { return [:] }
      return Dictionary(paires.filter { $0.count == 2 }.map { ($0[0], $0[1]) }, uniquingKeysWith: { _, b in b })
    }
    set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue.map { [$0.key, $0.value] }), forKey: "sauvegarde-envoyes") }
  }

  /// Nouvelle adresse : tout sera renvoyé.
  static func changerAdresse(_ adresse: String) {
    var a = adresse.trimmingCharacters(in: .whitespacesAndNewlines)
    while a.hasSuffix("/") { a.removeLast() }
    if a != Reglages.adresseSauvegarde { envoyes = [:] }
    Reglages.adresseSauvegarde = a
  }

  private static func appeler(_ methode: String, corps: Data? = nil, chemin: String = "/trajets") async throws -> Data {
    guard let url = URL(string: "\(Reglages.adresseSauvegarde)\(chemin)") else { throw ErreurSauvegarde.injoignable }
    var r = URLRequest(url: url)
    r.httpMethod = methode
    r.timeoutInterval = 20
    r.setValue("Bearer \(Reglages.motDePasseSauvegarde)", forHTTPHeaderField: "Authorization")
    r.setValue("application/json", forHTTPHeaderField: "Content-Type")
    r.setValue(origine, forHTTPHeaderField: "Origin")
    r.httpBody = corps
    let donnees: Data, rep: URLResponse
    do { (donnees, rep) = try await URLSession.shared.data(for: r) } catch { throw ErreurSauvegarde.injoignable }
    switch (rep as? HTTPURLResponse)?.statusCode ?? 0 {
    case 200..<300: return donnees
    case 401: throw ErreurSauvegarde.motDePasse
    case 403: throw ErreurSauvegarde.origine
    case let code:
      let m = ((try? JSONSerialization.jsonObject(with: donnees)) as? [String: Any])?["erreur"] as? String
      throw ErreurSauvegarde.reponse(m ?? "Le Worker a répondu \(code)")
    }
  }

  /// Envoie les trajets nouveaux ou modifiés ; renvoie leur nombre. Un seul envoi à la fois.
  @discardableResult
  static func envoyer(_ liste: [ResumeTrajet]) async throws -> Int {
    guard configuree, !enCours else { return 0 }
    enCours = true
    defer { enCours = false }
    let lot = aEnvoyer(liste, envoyes)
    for paquet in paquets(lot) {
      _ = try await appeler("PUT", corps: try JSONEncoder().encode(paquet))
      envoyes = marquerEnvoyes(envoyes, paquet) // un paquet réussi n'est pas renvoyé
    }
    derniere = Date()
    return lot.count
  }

  /// Tous les trajets de la sauvegarde (notés comme déjà sauvegardés : inutile de les renvoyer).
  static func recuperer() async throws -> [ResumeTrajet] {
    let liste = lireTrajets(try await appeler("GET"))
    envoyes = marquerEnvoyes(envoyes, liste)
    return liste
  }

  /// Heures de départ des trajets supprimés (page historique web). Vide si le Worker n'a pas encore la suppression.
  static func supprimes() async -> [Double] {
    guard let d = try? await appeler("GET", chemin: "/supprimes") else { return [] }
    return (try? JSONDecoder().decode([Double].self, from: d)) ?? []
  }
}
