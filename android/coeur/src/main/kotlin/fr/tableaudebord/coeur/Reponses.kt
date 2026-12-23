// Lecture des réponses des services en ligne gratuits (Overpass / OpenStreetMap et Open-Meteo).
package fr.tableaudebord.coeur

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject

/** Réponse Overpass (« out tags geom ») → routes, ou null si le texte est illisible (serveur saturé, page d'erreur…). */
fun lireRoutesOSM(json: String): List<RouteOSM>? {
  val o = runCatching { Json.parseToJsonElement(json) as? JsonObject }.getOrNull() ?: return null
  val elements = o["elements"] as? JsonArray ?: return null
  return elements.filterIsInstance<JsonObject>().filter { it["type"].texte() == "way" }.map { e ->
    val tags = (e["tags"] as? JsonObject).orEmpty().mapNotNull { (cle, v) -> v.texte()?.let { cle to it } }.toMap()
    val geometrie = (e["geometry"] as? JsonArray).orEmpty().filterIsInstance<JsonObject>().mapNotNull { p ->
      Point(p.nombre("lat") ?: return@mapNotNull null, p.nombre("lon") ?: return@mapNotNull null)
    }
    RouteOSM(tags, geometrie)
  }
}

/** Réponse Open-Meteo → vent et température actuels, ou null si une valeur manque. */
fun lireMeteo(json: String): Meteo? {
  val o = runCatching { Json.parseToJsonElement(json) as? JsonObject }.getOrNull() ?: return null
  val c = o["current"] as? JsonObject ?: return null
  return Meteo(c.nombre("wind_direction_10m") ?: return null, c.nombre("wind_speed_10m") ?: return null, c.nombre("temperature_2m") ?: return null)
}
