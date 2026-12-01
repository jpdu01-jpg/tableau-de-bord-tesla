// Sauvegarde en ligne de l'historique (Worker Cloudflare relais/sauvegarde-worker.js) — portage de src/lib/sauvegarde.js.
// On n'envoie que ce qui a changé : pour chaque trajet déjà sauvegardé, on retient l'heure de fin envoyée.
import Foundation

public let taillePaquet = 200 // trajets par envoi

/// Trajets déjà envoyés : heure de départ → heure de fin envoyée.
public typealias TrajetsEnvoyes = [Double: Double]

/// Trajets à envoyer : nouveaux, ou modifiés depuis le dernier envoi réussi.
public func aEnvoyer(_ liste: [ResumeTrajet], _ envoyes: TrajetsEnvoyes = [:]) -> [ResumeTrajet] {
  liste.filter { envoyes[$0.debut] != $0.fin }
}

/// Mémorise les trajets envoyés avec succès.
public func marquerEnvoyes(_ envoyes: TrajetsEnvoyes, _ lot: [ResumeTrajet]) -> TrajetsEnvoyes {
  var copie = envoyes
  for r in lot { copie[r.debut] = r.fin }
  return copie
}

/// Découpe une liste en paquets de taille donnée.
public func paquets<T>(_ liste: [T], taille: Int = taillePaquet) -> [[T]] {
  stride(from: 0, to: liste.count, by: taille).map { Array(liste[$0..<min($0 + taille, liste.count)]) }
}

/// Réunit l'historique du téléphone et celui de la sauvegarde : pour un même départ, la version la plus avancée
/// (fin la plus tardive) l'emporte ; à égalité, celle du téléphone. Plus récent en tête, taille limitée.
public func fusionnerHistoriques(_ local: [ResumeTrajet], _ distant: [ResumeTrajet]) -> [ResumeTrajet] {
  var parDebut: [Double: ResumeTrajet] = [:]
  for r in local + distant where r.debut.isFinite && r.fin.isFinite {
    if let deja = parDebut[r.debut], r.fin <= deja.fin { continue }
    parDebut[r.debut] = r
  }
  return Array(parDebut.values.sorted { $0.debut > $1.debut }.prefix(tailleMaxHistorique))
}

/// Lit une liste de trajets JSON (sauvegarde ou ancien stockage) en ignorant les éléments illisibles.
public func lireTrajets(_ donnees: Data) -> [ResumeTrajet] {
  guard let elements = (try? JSONSerialization.jsonObject(with: donnees)) as? [Any] else { return [] }
  return elements.compactMap { e in
    guard JSONSerialization.isValidJSONObject(e), let d = try? JSONSerialization.data(withJSONObject: e) else { return nil }
    return try? JSONDecoder().decode(ResumeTrajet.self, from: d)
  }
}

/// Retire les trajets supprimés (heures de départ, liste tenue par la sauvegarde en ligne).
public func retirerSupprimes(_ liste: [ResumeTrajet], _ supprimes: [Double]) -> [ResumeTrajet] {
  guard !supprimes.isEmpty else { return liste }
  let s = Set(supprimes)
  return liste.filter { !s.contains($0.debut) }
}
