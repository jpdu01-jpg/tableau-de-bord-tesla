// Préchauffage automatique de la batterie avant une borne rapide qui n'est pas un Superchargeur Tesla
// (portage de Prechauffage.swift et src/lib/prechauffage.js, mêmes tests).
//
// La voiture préchauffe d'elle-même vers un Superchargeur, jamais vers Electra, Ionity… La destination envoyée par la
// voiture est toujours le prochain arrêt : si c'est une borne non Tesla, on lance le préchauffage quand l'arrivée
// approche, une seule fois par borne.
package fr.tableaudebord.coeur

import java.text.Normalizer
import java.util.Locale

/** Distance maximale entre la destination et une borne de la liste, quand le nom de la destination parle d'une borne. */
const val RAYON_BORNE_M = 400.0
/** Sans ce nom (adresse, coordonnées envoyées par la commande Siri) : il faut viser la borne elle-même. */
const val RAYON_BORNE_EXACT_M = 30.0

/** Arrivée trop proche : la commande arriverait trop tard pour servir. */
const val MINUTES_MIN_PRECHAUFFAGE = 2.0

private val NOMS_NON_TESLA = listOf("electra", "ionity", "atlante", "fastned", "allego", "totalenergies", "powerdot", "power dot",
  "zunder", "vianeo", "ewiva", "enbw", "aral pulse", "shell recharge")
/** Mots qui désignent une borne, sans nom de réseau. */
private val MOTS_BORNE = Regex("\\b(recharge|charging|charger|chargeurs?|bornes?)\\b")
private val ACCENTS = Regex("\\p{M}+")
private val NOMS_RESEAUX = mapOf("electra" to "Electra", "ionity" to "Ionity", "atlante" to "Atlante")

/** Borne non Tesla reconnue : réseau de la liste (ou « autre ») et nom affiché. */
data class BorneNonTesla(val reseau: String, val nom: String)

/**
 * La destination est-elle une borne rapide non Tesla ? Être près d'une borne ne suffit pas (un magasin a souvent des
 * bornes sur son parking) : le nom de la destination doit parler d'une borne, ou la destination être la borne
 * elle-même. La borne la plus proche de la liste donne le réseau (un Superchargeur au même endroit : la voiture s'en
 * charge) ; sans borne proche, le nom seul décide.
 */
fun borneNonTesla(destinationPos: Point?, destinationNom: String?, bornes: List<Borne>): BorneNonTesla? {
  if (destinationPos == null) return null
  val nom = Normalizer.normalize(destinationNom.orEmpty(), Normalizer.Form.NFD).replace(ACCENTS, "").lowercase()
  if ("supercharg" in nom || "tesla" in nom) return null
  val reseauDuNom = NOMS_NON_TESLA.firstOrNull { it in nom }
  val proche = bornes.minByOrNull { distanceM(destinationPos, it.point) }
  val distance = proche?.let { distanceM(destinationPos, it.point) }
  if (proche != null && distance != null && distance <= RAYON_BORNE_M) {
    if (proche.reseau == "tesla") return null
    if (reseauDuNom == null && !MOTS_BORNE.containsMatchIn(nom) && distance > RAYON_BORNE_EXACT_M) return null
    return BorneNonTesla(proche.reseau, NOMS_RESEAUX[proche.reseau] ?: proche.reseau)
  }
  val trouve = reseauDuNom ?: return null
  return BorneNonTesla("autre", NOMS_RESEAUX[trouve] ?: trouve.split(' ').joinToString(" ") { m -> m.replaceFirstChar { it.uppercase() } })
}

/**
 * Minutes avant l'arrivée où lancer le préchauffage : plus tôt quand il fait froid. Une fois chaude, la voiture
 * garde la batterie à température 30 min : partir trop tôt ne sert à rien.
 */
fun minutesAvantArrivee(temperatureC: Double?): Double = when {
  temperatureC == null -> 40.0
  temperatureC < 5 -> 45.0
  temperatureC < 15 -> 35.0
  else -> 25.0
}

/** Clé d'une destination (≈ 100 m) : sert à n'envoyer la commande qu'une fois par borne. */
fun cleDestination(p: Point): String = String.format(Locale.US, "%.3f,%.3f", p.lat, p.lon)

enum class ActionPrechauffage { ATTENDRE, DEMARRER }

/** action null : déjà fait pour cette borne. */
data class DecisionPrechauffage(val cle: String, val borne: BorneNonTesla, val action: ActionPrechauffage?, val dansMin: Double)

/** Que faire maintenant ? null = rien à afficher. `faites` : clés de destination déjà traitées. */
fun deciderPrechauffage(
  destinationPos: Point?, destinationNom: String?, minutesArrivee: Double?, temperatureC: Double?,
  bornes: List<Borne>, faites: Set<String>,
): DecisionPrechauffage? {
  if (destinationPos == null || minutesArrivee == null) return null
  val borne = borneNonTesla(destinationPos, destinationNom, bornes) ?: return null
  val cle = cleDestination(destinationPos)
  if (cle in faites) return DecisionPrechauffage(cle, borne, null, 0.0)
  val seuil = minutesAvantArrivee(temperatureC)
  if (minutesArrivee > seuil) return DecisionPrechauffage(cle, borne, ActionPrechauffage.ATTENDRE, minutesArrivee - seuil)
  if (minutesArrivee < MINUTES_MIN_PRECHAUFFAGE) return null
  return DecisionPrechauffage(cle, borne, ActionPrechauffage.DEMARRER, 0.0)
}

/** Réponse de la voiture (raison d'un refus) en français. */
fun texteRefus(raison: String?): String {
  val r = raison.orEmpty()
  return when {
    "low_battery" in r -> "batterie trop basse"
    "dc_charger_connected" in r -> "déjà branchée sur une borne rapide"
    "navigating_to_supercharger" in r -> "la voiture va vers un Superchargeur (elle préchauffe seule)"
    "not_supported" in r -> "non pris en charge par la voiture"
    else -> r.ifEmpty { "refus sans raison" }
  }
}
