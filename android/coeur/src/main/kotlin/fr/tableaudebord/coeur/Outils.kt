// Petits outils communs aux calculs.
package fr.tableaudebord.coeur

import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.doubleOrNull

/**
 * Valeur reçue, éventuellement vide. Un champ `Recu<T>?` distingue « pas reçu » (null) de « reçu, mais vide »
 * (Recu(null)) : par exemple une destination supprimée, ou une route sans limitation connue.
 */
data class Recu<T>(val valeur: T?)

internal fun ressource(nom: String): String? =
  Recu::class.java.getResource("/$nom")?.readText(Charsets.UTF_8)

internal fun JsonObject.nombre(cle: String): Double? = this[cle].nombre()
internal fun JsonElement?.nombre(): Double? = (this as? JsonPrimitive)?.takeIf { !it.isString }?.doubleOrNull
internal fun JsonElement?.texte(): String? = (this as? JsonPrimitive)?.takeIf { it.isString }?.content

/** Nombre JSON : sans « .0 » quand il est entier (les heures sont des clés entières dans la sauvegarde en ligne). */
internal fun nombreJson(v: Double?): JsonElement = when {
  v == null || !v.isFinite() -> JsonNull
  v == Math.rint(v) && kotlin.math.abs(v) < 1e15 -> JsonPrimitive(v.toLong())
  else -> JsonPrimitive(v)
}
