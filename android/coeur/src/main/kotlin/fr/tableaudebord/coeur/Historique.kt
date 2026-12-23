// Historique des trajets : un résumé par trajet, mis à jour pendant le trajet, et export CSV
// (portage de Historique.swift et src/lib/historique.js).
//
// Un trajet est identifié par son heure de départ (debut, en ms). Les noms des champs JSON sont ceux de l'app web :
// toutes les apps partagent la même sauvegarde en ligne.
package fr.tableaudebord.coeur

import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import java.math.BigDecimal
import java.math.RoundingMode
import java.time.Instant
import java.time.ZoneId
import java.time.ZonedDateTime
import java.util.Locale
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow

const val DISTANCE_MIN_KM = 0.5 // en dessous, ce n'est pas un trajet (app ouverte à l'arrêt)
const val TAILLE_MAX_HISTORIQUE = 1000 // trajets conservés au plus

data class ResumeTrajet(
  val debut: Double,
  val fin: Double,
  val distanceKm: Double,
  val energieKwh: Double = 0.0,
  val batterieDebutPct: Double? = null,
  val batterieFinPct: Double? = null,
  val destination: String? = null,
  // sommes pondérées par les km (pour les moyennes météo)
  val kmTemp: Double = 0.0,
  val sommeTemp: Double = 0.0,
  val tempMin: Double? = null,
  val tempMax: Double? = null,
  val kmVent: Double = 0.0,
  val sommeVent: Double = 0.0,
  val sommeVentFace: Double = 0.0,
  val kmTempBatterie: Double = 0.0, // cellules les plus froides (boîtier)
  val sommeTempBatterie: Double = 0.0,
) {
  fun versJson(): JsonObject = buildJsonObject {
    put("debut", nombreJson(debut)); put("fin", nombreJson(fin))
    put("distanceKm", nombreJson(distanceKm)); put("energieKwh", nombreJson(energieKwh))
    batterieDebutPct?.let { put("batterieDebutPct", nombreJson(it)) }
    batterieFinPct?.let { put("batterieFinPct", nombreJson(it)) }
    put("destination", destination?.let(::JsonPrimitive) ?: JsonNull)
    put("kmTemp", nombreJson(kmTemp)); put("sommeTemp", nombreJson(sommeTemp))
    tempMin?.let { put("tempMin", nombreJson(it)) }
    tempMax?.let { put("tempMax", nombreJson(it)) }
    put("kmVent", nombreJson(kmVent)); put("sommeVent", nombreJson(sommeVent)); put("sommeVentFace", nombreJson(sommeVentFace))
    put("kmTempBatterie", nombreJson(kmTempBatterie)); put("sommeTempBatterie", nombreJson(sommeTempBatterie))
  }

  companion object {
    /** Lecture tolérante : les champs absents (anciens trajets) prennent leur valeur par défaut ; null sans heures. */
    fun depuisJson(o: JsonObject): ResumeTrajet? = ResumeTrajet(
      debut = arrondiJS(o.nombre("debut") ?: return null), // heures entières : clé de la sauvegarde en ligne
      fin = arrondiJS(o.nombre("fin") ?: return null),
      distanceKm = o.nombre("distanceKm") ?: 0.0,
      energieKwh = o.nombre("energieKwh") ?: 0.0,
      batterieDebutPct = o.nombre("batterieDebutPct"),
      batterieFinPct = o.nombre("batterieFinPct"),
      destination = o["destination"].texte(),
      kmTemp = o.nombre("kmTemp") ?: 0.0,
      sommeTemp = o.nombre("sommeTemp") ?: 0.0,
      tempMin = o.nombre("tempMin"),
      tempMax = o.nombre("tempMax"),
      kmVent = o.nombre("kmVent") ?: 0.0,
      sommeVent = o.nombre("sommeVent") ?: 0.0,
      sommeVentFace = o.nombre("sommeVentFace") ?: 0.0,
      kmTempBatterie = o.nombre("kmTempBatterie") ?: 0.0,
      sommeTempBatterie = o.nombre("sommeTempBatterie") ?: 0.0,
    )
  }
}

/** Mesures du trajet en cours, à l'instant du résumé. */
data class MesuresTrajet(
  val debut: Double,
  val maintenant: Double,
  val distanceKm: Double,
  val energieKwh: Double,
  val batteriePct: Double? = null,
  val destination: String? = null,
  val temperature: Double? = null,
  val ventKmh: Double? = null,
  /** Composante de face (positive = vent de face, négative = arrière). */
  val ventFaceKmh: Double? = null,
  /** Température des cellules les plus froides (boîtier Teslogic). */
  val temperatureBatterie: Double? = null,
)

/**
 * Résumé du trajet en cours, complété à partir du résumé précédent du même trajet (appelé toutes les 10 s).
 * Batterie au départ = première valeur connue ; destination = dernière connue ; météo moyennée par les km.
 */
fun resumeTrajet(precedent: ResumeTrajet?, m: MesuresTrajet): ResumeTrajet {
  val p = precedent ?: ResumeTrajet(0.0, 0.0, 0.0)
  val km = max(0.0, m.distanceKm - p.distanceKm) // km parcourus depuis le résumé précédent
  val temp = m.temperature?.takeIf { km > 0 }
  val vent = m.ventKmh?.takeIf { km > 0 && m.ventFaceKmh != null }
  val tempBatterie = m.temperatureBatterie?.takeIf { km > 0 }
  return ResumeTrajet(
    debut = arrondiJS(m.debut), // heures entières : clé de la sauvegarde en ligne
    fin = arrondiJS(m.maintenant),
    distanceKm = m.distanceKm,
    energieKwh = m.energieKwh,
    batterieDebutPct = p.batterieDebutPct ?: m.batteriePct,
    batterieFinPct = m.batteriePct ?: p.batterieFinPct,
    destination = m.destination ?: p.destination,
    kmTemp = p.kmTemp + if (temp != null) km else 0.0,
    sommeTemp = p.sommeTemp + (temp ?: 0.0) * km,
    tempMin = m.temperature?.let { min(it, p.tempMin ?: it) } ?: p.tempMin,
    tempMax = m.temperature?.let { max(it, p.tempMax ?: it) } ?: p.tempMax,
    kmVent = p.kmVent + if (vent != null) km else 0.0,
    sommeVent = p.sommeVent + (vent ?: 0.0) * km,
    sommeVentFace = p.sommeVentFace + (if (vent != null) m.ventFaceKmh ?: 0.0 else 0.0) * km,
    kmTempBatterie = p.kmTempBatterie + if (tempBatterie != null) km else 0.0,
    sommeTempBatterie = p.sommeTempBatterie + (tempBatterie ?: 0.0) * km,
  )
}

/** Ajoute ou remplace le résumé (même départ), le plus récent en tête. */
fun majHistorique(liste: List<ResumeTrajet>, resume: ResumeTrajet): List<ResumeTrajet> {
  if (resume.distanceKm < DISTANCE_MIN_KM) return liste
  return (listOf(resume) + liste.filter { it.debut != resume.debut }).sortedByDescending { it.debut }.take(TAILLE_MAX_HISTORIQUE)
}

data class DetailsTrajet(
  val dureeMin: Double,
  val kwh100: Double?,
  val vitesseMoyKmh: Double?,
  val batterieUtiliseePct: Double?,
  val temperatureMoy: Double?,
  val ventMoyKmh: Double?,
  val ventFaceMoyKmh: Double?,
  val temperatureBatterieMoy: Double?,
)

/** Valeurs calculées d'un trajet, pour l'affichage et l'export. */
fun detailsTrajet(r: ResumeTrajet): DetailsTrajet {
  val dureeMin = max(0.0, (r.fin - r.debut) / 60000)
  fun moyenne(somme: Double, km: Double) = if (km > 0) somme / km else null
  return DetailsTrajet(
    dureeMin = dureeMin,
    kwh100 = if (r.distanceKm >= 1) r.energieKwh / r.distanceKm * 100 else null,
    vitesseMoyKmh = if (dureeMin > 0) r.distanceKm / (dureeMin / 60) else null,
    batterieUtiliseePct = if (r.batterieDebutPct != null && r.batterieFinPct != null) r.batterieDebutPct - r.batterieFinPct else null,
    temperatureMoy = moyenne(r.sommeTemp, r.kmTemp),
    ventMoyKmh = moyenne(r.sommeVent, r.kmVent),
    ventFaceMoyKmh = moyenne(r.sommeVentFace, r.kmVent),
    temperatureBatterieMoy = moyenne(r.sommeTempBatterie, r.kmTempBatterie),
  )
}

private fun heureLocale(ms: Double): ZonedDateTime = Instant.ofEpochMilli(ms.toLong()).atZone(ZoneId.systemDefault())

/** Date locale « 24/11/2026 ». */
fun texteDate(ms: Double): String = heureLocale(ms).let { String.format(Locale.US, "%02d/%02d/%d", it.dayOfMonth, it.monthValue, it.year) }

/** Heure locale « 08:05 ». */
fun texteHeure(ms: Double): String = heureLocale(ms).let { String.format(Locale.US, "%02d:%02d", it.hour, it.minute) }

// Nombres à la française (virgule) : Excel et Numbers en France les lisent directement.
// Arrondi comme toFixed en JavaScript (valeur binaire exacte, égalité vers le haut).
private fun nombreCsv(v: Double?, decimales: Int): String {
  if (v == null || !v.isFinite()) return ""
  val w = if (abs(v) < 0.5 * 10.0.pow(-decimales)) 0.0 else v // pas de « -0 »
  return BigDecimal(w).setScale(decimales, RoundingMode.HALF_UP).toPlainString().replace('.', ',')
}

// Texte entre guillemets s'il contient « ; », des guillemets ou un retour à la ligne.
private fun texteCsv(v: String?): String =
  if (v != null && v.any { it in ";\"\r\n" }) "\"${v.replace("\"", "\"\"")}\"" else v.orEmpty()

val ENTETES_CSV = listOf(
  "Date", "Départ", "Arrivée", "Durée (min)", "Distance (km)", "Énergie (kWh)", "Consommation (kWh/100 km)",
  "Vitesse moyenne (km/h)", "Batterie départ (%)", "Batterie arrivée (%)", "Batterie utilisée (%)",
  "Température moyenne (°C)", "Température min (°C)", "Température max (°C)", "Température batterie moyenne (°C)", "Vent moyen (km/h)",
  "Vent de face moyen (km/h, négatif = arrière)", "Destination",
)

/** Texte CSV de l'historique (du plus ancien au plus récent), séparateur « ; », fins de ligne Windows. */
fun historiqueCsv(liste: List<ResumeTrajet>): String {
  val lignes = liste.sortedBy { it.debut }.map { r ->
    val d = detailsTrajet(r)
    listOf(
      texteDate(r.debut), texteHeure(r.debut), texteHeure(r.fin), nombreCsv(d.dureeMin, 0), nombreCsv(r.distanceKm, 1),
      nombreCsv(r.energieKwh, 2), nombreCsv(d.kwh100, 1), nombreCsv(d.vitesseMoyKmh, 0), nombreCsv(r.batterieDebutPct, 0),
      nombreCsv(r.batterieFinPct, 0), nombreCsv(d.batterieUtiliseePct, 0), nombreCsv(d.temperatureMoy, 1), nombreCsv(r.tempMin, 1),
      nombreCsv(r.tempMax, 1), nombreCsv(d.temperatureBatterieMoy, 1), nombreCsv(d.ventMoyKmh, 0), nombreCsv(d.ventFaceMoyKmh, 0),
      texteCsv(r.destination),
    ).joinToString(";")
  }
  return (listOf(ENTETES_CSV.joinToString(";")) + lignes).joinToString("\r\n") + "\r\n"
}

data class TotauxHistorique(val trajets: Int, val distanceKm: Double, val energieKwh: Double, val dureeMin: Double, val kwh100: Double?)

/** Totaux d'une liste de trajets (consommation moyenne pondérée par les km). */
fun totauxHistorique(liste: List<ResumeTrajet>): TotauxHistorique {
  val km = liste.sumOf { it.distanceKm }
  val kwh = liste.sumOf { it.energieKwh }
  return TotauxHistorique(liste.size, km, kwh, liste.sumOf { detailsTrajet(it).dureeMin }, if (km >= 1) kwh / km * 100 else null)
}
