// Stations de recharge affichées sur la carte : Superchargeurs Tesla et stations Electra (portage de Stations.swift et
// src/lib/stations.js ; liste fabriquée par outils/bornes.py à partir de la base nationale des bornes).
package fr.tableaudebord.coeur

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject

/** Une station rapide de la liste (réseau, nom, position, puissance maximale, nombre de points de charge). */
data class Borne(val reseau: String, val nom: String, val lat: Double, val lon: Double, val kw: Int? = null, val pdc: Int? = null) {
  val point: Point get() = Point(lat, lon)
}

/** Toutes les stations de la liste, lues une seule fois. */
val bornesRecharge: List<Borne> by lazy {
  val liste = runCatching { Json.parseToJsonElement(ressource("bornes.json") ?: "[]") as? JsonArray }.getOrNull().orEmpty()
  liste.mapNotNull { e ->
    val o = e as? JsonObject ?: return@mapNotNull null
    Borne(o["reseau"].texte() ?: return@mapNotNull null, o["nom"].texte() ?: return@mapNotNull null,
      o.nombre("lat") ?: return@mapNotNull null, o.nombre("lon") ?: return@mapNotNull null,
      o.nombre("kw")?.toInt(), o.nombre("pdc")?.toInt())
  }
}

/** Réseaux montrés sur la carte (la liste contient aussi Ionity et Atlante). */
val RESEAUX_CARTE = setOf("tesla", "electra")

/** Rayon autour de la voiture : au-delà, la station est hors de la carte même au zoom le plus large. */
const val RAYON_STATIONS_KM = 40.0

/** Stations Tesla et Electra à moins de `rayonKm` de la position, de la plus proche à la plus lointaine. */
fun stationsProches(bornes: List<Borne>, position: Point?, rayonKm: Double = RAYON_STATIONS_KM): List<Borne> {
  if (position == null) return emptyList()
  return bornes.filter { it.reseau in RESEAUX_CARTE }
    .map { it to distanceM(position, it.point) }
    .filter { it.second <= rayonKm * 1000 }
    .sortedBy { it.second }
    .map { it.first }
}
