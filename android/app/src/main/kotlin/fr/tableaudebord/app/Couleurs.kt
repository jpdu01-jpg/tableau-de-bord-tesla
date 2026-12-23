// Couleurs du tableau de bord (les mêmes que l'app web et l'app iPhone) et mise en forme des nombres.
package fr.tableaudebord.app

import androidx.compose.ui.graphics.Color
import java.util.Locale

val Fond = Color(0xFF05070A)
val Verre = Color.White.copy(alpha = 0.035f)
val Bord = Color.White.copy(alpha = 0.08f)
val Texte = Color(0xFFEEF3F8)
val Doux = Color(0xFF7D8A99)
val Accent = Color(0xFF5FE3FF)
val Bleu = Color(0xFF1E6BFF)
val BleuTesla = Color(0xFF3E82FF)
val Vert = Color(0xFF3EE6A0)
val Ambre = Color(0xFFFFB547)
val Rouge = Color(0xFFFF4D5E)
val Orange = Color(0xFFFF9500)

val EtatVoiture.couleur: Color
  get() = when (this) {
    EtatVoiture.CONNECTEE -> Vert
    EtatVoiture.RECHERCHE, EtatVoiture.CLE_A_AJOUTER -> Ambre
    EtatVoiture.ERREUR -> Rouge
    EtatVoiture.ETEINTE -> Doux
  }

/** Nombre à la française (« 12,3 ») ou « -- » si inconnu. */
fun nombre(v: Double?, decimales: Int = 0): String {
  if (v == null || !v.isFinite()) return "--"
  val texte = String.format(Locale.FRANCE, "%.${decimales}f", v)
  return if (texte.none { it in '1'..'9' }) texte.removePrefix("-") else texte // évite « -0 »
}
