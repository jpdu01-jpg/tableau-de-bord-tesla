// Préchauffage automatique de la batterie avant une borne rapide qui n'est pas un Superchargeur Tesla
// (portage de src/lib/prechauffage.js, mêmes tests).
//
// La voiture préchauffe d'elle-même vers un Superchargeur, jamais vers Electra, Ionity… Depuis la version 2026.44,
// Teslemetry peut lancer ce préchauffage (commande start_manual_preconditioning). La destination envoyée par la
// voiture est toujours le prochain arrêt : si c'est une borne non Tesla, on lance le préchauffage quand l'arrivée
// approche, une seule fois par borne.
import Foundation

/// Distance maximale entre la destination et une borne de la liste, quand le nom de la destination parle d'une borne.
public let rayonBorneM = 400.0
/// Sans ce nom (adresse, coordonnées envoyées par la commande Siri) : il faut viser la borne elle-même.
public let rayonBorneExactM = 30.0

/// Arrivée trop proche : la commande arriverait trop tard pour servir.
public let minutesMinPrechauffage = 2.0

private let nomsNonTesla = ["electra", "ionity", "atlante", "fastned", "allego", "totalenergies", "powerdot", "power dot",
                            "zunder", "vianeo", "ewiva", "enbw", "aral pulse", "shell recharge"]
/// Mots qui désignent une borne, sans nom de réseau.
private let motsBorne: Set<String> = ["recharge", "charging", "charger", "chargeur", "chargeurs", "borne", "bornes"]
private let nomsReseaux = ["electra": "Electra", "ionity": "Ionity", "atlante": "Atlante"]

/// Borne non Tesla reconnue : réseau de la liste (ou « autre ») et nom affiché.
public struct BorneNonTesla: Equatable, Sendable {
  public var reseau: String
  public var nom: String
}

/// La destination est-elle une borne rapide non Tesla ? Être près d'une borne ne suffit pas (un magasin a souvent des
/// bornes sur son parking) : le nom de la destination doit parler d'une borne, ou la destination être la borne
/// elle-même. La borne la plus proche de la liste donne le réseau (un Superchargeur au même endroit : la voiture s'en
/// charge) ; sans borne proche, le nom seul décide.
public func borneNonTesla(destinationPos: Point?, destinationNom: String?, bornes: [Borne]) -> BorneNonTesla? {
  guard let pos = destinationPos else { return nil }
  let nom = (destinationNom ?? "").folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR"))
  if nom.contains("supercharg") || nom.contains("tesla") { return nil }
  let reseauDuNom = nomsNonTesla.first { nom.contains($0) }
  var proche: Borne?
  var dMin = Double.infinity
  for b in bornes {
    let d = distanceM(pos, b.point)
    if d < dMin { (proche, dMin) = (b, d) }
  }
  if let proche, dMin <= rayonBorneM {
    if proche.reseau == "tesla" { return nil }
    let parleDeBorne = reseauDuNom != nil || !motsBorne.isDisjoint(with: nom.components(separatedBy: CharacterSet.alphanumerics.inverted))
    if !parleDeBorne && dMin > rayonBorneExactM { return nil }
    return BorneNonTesla(reseau: proche.reseau, nom: nomsReseaux[proche.reseau] ?? proche.reseau)
  }
  guard let trouve = reseauDuNom else { return nil }
  return BorneNonTesla(reseau: "autre", nom: nomsReseaux[trouve] ?? trouve.capitalized)
}

/// Minutes avant l'arrivée où lancer le préchauffage : plus tôt quand il fait froid. Une fois chaude, la voiture
/// garde la batterie à température 30 min : partir trop tôt ne sert à rien.
public func minutesAvantArrivee(temperatureC: Double?) -> Double {
  guard let t = temperatureC else { return 40 }
  if t < 5 { return 45 }
  if t < 15 { return 35 }
  return 25
}

/// Clé d'une destination (≈ 100 m) : sert à n'envoyer la commande qu'une fois par borne.
public func cleDestination(_ p: Point) -> String { String(format: "%.3f,%.3f", p.lat, p.lon) }

public struct DecisionPrechauffage: Equatable, Sendable {
  public enum Action: Sendable { case attendre, demarrer }
  public var cle: String
  public var borne: BorneNonTesla
  /// nil : déjà fait pour cette borne.
  public var action: Action?
  public var dansMin: Double
}

/// Que faire maintenant ? nil = rien à afficher. `faites` : clés de destination déjà traitées.
public func deciderPrechauffage(destinationPos: Point?, destinationNom: String?, minutesArrivee: Double?, temperatureC: Double?,
                                bornes: [Borne], faites: Set<String>) -> DecisionPrechauffage? {
  guard let pos = destinationPos,
        let borne = borneNonTesla(destinationPos: pos, destinationNom: destinationNom, bornes: bornes),
        let minutes = minutesArrivee else { return nil }
  let cle = cleDestination(pos)
  if faites.contains(cle) { return DecisionPrechauffage(cle: cle, borne: borne, action: nil, dansMin: 0) }
  let seuil = minutesAvantArrivee(temperatureC: temperatureC)
  if minutes > seuil { return DecisionPrechauffage(cle: cle, borne: borne, action: .attendre, dansMin: minutes - seuil) }
  if minutes < minutesMinPrechauffage { return nil }
  return DecisionPrechauffage(cle: cle, borne: borne, action: .demarrer, dansMin: 0)
}

/// Réponse de la voiture (raison d'un refus) en français.
public func texteRefus(_ raison: String?) -> String {
  let r = raison ?? ""
  if r.contains("low_battery") { return "batterie trop basse" }
  if r.contains("dc_charger_connected") { return "déjà branchée sur une borne rapide" }
  if r.contains("navigating_to_supercharger") { return "la voiture va vers un Superchargeur (elle préchauffe seule)" }
  if r.contains("not_supported") { return "non pris en charge par la voiture" }
  return r.isEmpty ? "refus sans raison" : r
}
