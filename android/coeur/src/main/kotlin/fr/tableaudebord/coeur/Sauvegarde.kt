// Sauvegarde en ligne de l'historique (Worker Cloudflare relais/sauvegarde-worker.js) — portage de Sauvegarde.swift
// et src/lib/sauvegarde.js.
// On n'envoie que ce qui a changé : pour chaque trajet déjà sauvegardé, on retient l'heure de fin envoyée.
package fr.tableaudebord.coeur

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject

const val TAILLE_PAQUET = 200 // trajets par envoi

/** Trajets déjà envoyés : heure de départ → heure de fin envoyée. */
typealias TrajetsEnvoyes = Map<Double, Double>

/** Trajets à envoyer : nouveaux, ou modifiés depuis le dernier envoi réussi. */
fun aEnvoyer(liste: List<ResumeTrajet>, envoyes: TrajetsEnvoyes = emptyMap()): List<ResumeTrajet> =
  liste.filter { envoyes[it.debut] != it.fin }

/** Mémorise les trajets envoyés avec succès. */
fun marquerEnvoyes(envoyes: TrajetsEnvoyes, lot: List<ResumeTrajet>): TrajetsEnvoyes = envoyes + lot.associate { it.debut to it.fin }

/** Découpe une liste en paquets de taille donnée. */
fun <T> paquets(liste: List<T>, taille: Int = TAILLE_PAQUET): List<List<T>> = liste.chunked(taille)

/**
 * Réunit l'historique du téléphone et celui de la sauvegarde : pour un même départ, la version la plus avancée
 * (fin la plus tardive) l'emporte ; à égalité, celle du téléphone. Plus récent en tête, taille limitée.
 */
fun fusionnerHistoriques(local: List<ResumeTrajet>, distant: List<ResumeTrajet>): List<ResumeTrajet> {
  val parDebut = mutableMapOf<Double, ResumeTrajet>()
  for (r in local + distant) {
    if (!r.debut.isFinite() || !r.fin.isFinite()) continue
    val deja = parDebut[r.debut]
    if (deja == null || r.fin > deja.fin) parDebut[r.debut] = r
  }
  return parDebut.values.sortedByDescending { it.debut }.take(TAILLE_MAX_HISTORIQUE)
}

/** Lit une liste de trajets JSON (sauvegarde ou stockage) en ignorant les éléments illisibles. */
fun lireTrajets(json: String): List<ResumeTrajet> =
  runCatching { Json.parseToJsonElement(json) as? JsonArray }.getOrNull().orEmpty()
    .mapNotNull { (it as? JsonObject)?.let(ResumeTrajet::depuisJson) }

fun ecrireTrajets(liste: List<ResumeTrajet>): String = JsonArray(liste.map { it.versJson() }).toString()

/** Retire les trajets supprimés (heures de départ, liste tenue par la sauvegarde en ligne). */
fun retirerSupprimes(liste: List<ResumeTrajet>, supprimes: List<Double>): List<ResumeTrajet> {
  val s = supprimes.toSet()
  return liste.filter { it.debut !in s }
}
