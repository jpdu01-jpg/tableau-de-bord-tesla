// Réglages de l'app. Les clés et jetons vont dans le trousseau de l'iPhone (chiffré), jamais dans le code ni dans git.
import Foundation
import Security

enum Trousseau {
  static let service = "fr.tableau-de-bord-tesla"

  static func lire(_ cle: String) -> String {
    let requete: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                  kSecAttrAccount as String: cle, kSecReturnData as String: true]
    var resultat: AnyObject?
    guard SecItemCopyMatching(requete as CFDictionary, &resultat) == errSecSuccess, let d = resultat as? Data else { return "" }
    return String(data: d, encoding: .utf8) ?? ""
  }

  /// Valeur vide = effacer.
  static func ecrire(_ cle: String, _ valeur: String) {
    let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                               kSecAttrAccount as String: cle]
    SecItemDelete(base as CFDictionary)
    let v = valeur.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !v.isEmpty else { return }
    var ajout = base
    ajout[kSecValueData as String] = Data(v.utf8)
    ajout[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock // lisible écran verrouillé, en route
    SecItemAdd(ajout as CFDictionary, nil)
  }
}

enum Reglages {
  static var jetonMapbox: String { get { Trousseau.lire("mapbox") } set { Trousseau.ecrire("mapbox", newValue) } }
  static var jetonTeslemetry: String { get { Trousseau.lire("teslemetry") } set { Trousseau.ecrire("teslemetry", newValue) } }
  static var motDePasseSauvegarde: String { get { Trousseau.lire("sauvegarde") } set { Trousseau.ecrire("sauvegarde", newValue) } }

  // Pas des secrets : réglages ordinaires.
  static var adresseSauvegarde: String {
    get { UserDefaults.standard.string(forKey: "sauvegarde-adresse") ?? "" }
    set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "sauvegarde-adresse") }
  }
  /// Identifiant du boîtier Teslogic choisi (donné par iOS, pas un secret) : reconnexion sans le rechoisir.
  static var boitier: UUID? {
    get { UserDefaults.standard.string(forKey: "teslogic-boitier").flatMap(UUID.init) }
    set { UserDefaults.standard.set(newValue?.uuidString, forKey: "teslogic-boitier") }
  }
  /// Unité de la consigne du régulateur Teslemetry (devinée en roulant).
  static var uniteRegulateurMph: Bool? {
    get { UserDefaults.standard.object(forKey: "tesla-unite-mph") as? Bool }
    set { UserDefaults.standard.set(newValue, forKey: "tesla-unite-mph") }
  }
}
