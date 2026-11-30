// Fichiers de l'app (dossier « Application Support ») : historique des trajets et trajet en cours.
// Les trajets de démonstration ont leurs propres fichiers, pour ne pas fausser le vrai historique.
import Foundation
import TableauDeBordCore

enum Stockage {
  static let dossier: URL = {
    let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
  }()

  static func fichierHistorique(demo: Bool) -> URL { dossier.appending(path: demo ? "historique-demo.json" : "historique.json") }
  static func fichierTrajet(demo: Bool) -> URL { dossier.appending(path: demo ? "trajet-demo.json" : "trajet.json") }

  static func historique(demo: Bool) -> [ResumeTrajet] {
    (try? Data(contentsOf: fichierHistorique(demo: demo))).map(lireTrajets) ?? []
  }
  static func enregistrerHistorique(_ liste: [ResumeTrajet], demo: Bool) {
    try? JSONEncoder().encode(liste).write(to: fichierHistorique(demo: demo), options: .atomic)
  }

  static func trajetEnCours(demo: Bool) -> Trajet? {
    guard var t = (try? Data(contentsOf: fichierTrajet(demo: demo))).flatMap({ try? JSONDecoder().decode(Trajet.self, from: $0) })
    else { return nil }
    t.arrondirHeures() // enregistré par une version qui gardait les fractions de milliseconde
    return t
  }
  static func enregistrerTrajet(_ t: Trajet, demo: Bool) {
    try? JSONEncoder().encode(t).write(to: fichierTrajet(demo: demo), options: .atomic)
  }
}
