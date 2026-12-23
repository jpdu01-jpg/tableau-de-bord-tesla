// Mise en forme des valeurs affichées (portage de Format.swift et src/lib/format.js).
package fr.tableaudebord.coeur

import java.util.Locale
import kotlin.math.abs
import kotlin.math.floor

/** Arrondi « au plus proche, .5 vers le haut », comme Math.round en JavaScript. */
internal fun arrondiJS(v: Double): Double = floor(v + 0.5)

/** Consommation instantanée sur 4 caractères : une décimale sous 10, entier au-delà, bornée à -99 / 999. */
fun texteConsoInstantanee(v: Double?): String {
  if (v == null || !v.isFinite()) return "  --"
  val borne = v.coerceIn(-99.0, 999.0)
  val arrondi1 = arrondiJS(borne * 10) / 10
  var texte = if (abs(arrondi1) < 10) String.format(Locale.US, "%.1f", arrondi1).replace('.', ',')
  else arrondiJS(borne).toInt().toString()
  if (texte == "-0,0") texte = "0,0"
  return texte.padStart(4)
}

/** Puissance en kW, entière, sur 4 caractères, bornée entre -99 (récupération) et 999. */
fun textePuissance(v: Double?): String {
  if (v == null || !v.isFinite()) return "  --"
  return arrondiJS(v.coerceIn(-99.0, 999.0)).toInt().toString().padStart(4)
}
