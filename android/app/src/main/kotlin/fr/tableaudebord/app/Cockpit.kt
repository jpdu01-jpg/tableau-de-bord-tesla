// Tableau de bord en conduite : limitation, régulateur et batterie à gauche, compteur au centre,
// puissance et consommation à droite, trajet en bas ; ou carte et compteurs côte à côte (toucher l'écran pour changer).
// Affichage seulement. Portage de Cockpit.swift.
package fr.tableaudebord.app

import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.displayCutoutPadding
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.min
import androidx.compose.ui.unit.sp
import fr.tableaudebord.coeur.Ecran
import fr.tableaudebord.coeur.VentRelatif
import fr.tableaudebord.coeur.texteConsoInstantanee
import fr.tableaudebord.coeur.texteHeure
import fr.tableaudebord.coeur.textePuissance
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.sin

@Composable
fun Cockpit(t: Tableau) {
  val e = t.ecran
  Box(Modifier.fillMaxSize().clickable(interactionSource = null, indication = null) { t.modeCarte = !t.modeCarte }) {
    if (t.modeCarte) {
      Row(Modifier.fillMaxSize().displayCutoutPadding().padding(horizontal = 8.dp, vertical = 6.dp), Arrangement.spacedBy(10.dp)) {
        Carte(e, t.position, t.infoItineraire, t.prechauffage, Modifier.weight(1f).fillMaxHeight())
        CompteursCompacts(t, e, Modifier.width(330.dp).fillMaxHeight())
      }
    } else Column(Modifier.fillMaxSize().displayCutoutPadding().padding(horizontal = 16.dp, vertical = 6.dp), Arrangement.spacedBy(4.dp)) {
      BarreHaut(t, e)
      Row(Modifier.weight(1f), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
        ColonneGauche(e, Modifier.width(160.dp))
        Compteur(e, Modifier.weight(1f).fillMaxHeight())
        ColonneDroite(e, Modifier.width(190.dp))
      }
      BarreBas(t, e)
    }
    if (e.angleMortGauche || e.angleMortDroit) AngleMort(e.angleMortGauche, e.angleMortDroit)
  }
}

/** Alerte d'angle mort : bord de l'écran orange clignotant du côté du véhicule. */
@Composable
private fun AngleMort(gauche: Boolean, droit: Boolean) {
  val force by rememberInfiniteTransition(label = "angle mort")
    .animateFloat(0.2f, 1f, infiniteRepeatable(tween(500), RepeatMode.Reverse), label = "clignotement")
  Box(Modifier.fillMaxSize().alpha(force)) {
    if (gauche) Bandeau(Alignment.CenterStart, listOf(Orange, Color.Transparent))
    if (droit) Bandeau(Alignment.CenterEnd, listOf(Color.Transparent, Orange))
  }
}

@Composable
private fun androidx.compose.foundation.layout.BoxScope.Bandeau(cote: Alignment, couleurs: List<Color>) {
  Box(Modifier.align(cote).fillMaxHeight().width(50.dp).background(Brush.horizontalGradient(couleurs)))
}

// ---------- À côté de la carte : compteur, puis 4 cases ----------

@Composable
private fun CompteursCompacts(t: Tableau, e: Ecran, modifier: Modifier) {
  Column(modifier, Arrangement.spacedBy(8.dp)) {
    Box(Modifier.fillMaxWidth().weight(1f)) {
      Compteur(e, Modifier.fillMaxSize(), chiffres = false)
      Box(Modifier.align(Alignment.TopStart)) { PanneauLimite(e.limiteKmh, 58.dp) }
      if (e.regulateurKmh != null) Column(Modifier.align(Alignment.TopEnd), horizontalAlignment = Alignment.End) {
        Legende("Régulateur")
        Valeur(nombre(e.regulateurKmh), "km/h", 22.sp, Accent)
      }
    }
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
      Tuile("Puissance", textePuissance(e.puissanceKw).trim(), "kW", if ((e.puissanceKw ?: 0.0) < 0) "récupération" else "")
      val pct = e.batteriePct
      Tuile("Batterie", nombre(pct), "%", listOfNotNull(e.tempBatterieC?.let { "${nombre(it)} °C" }, if (e.chauffageBatterie) "préchauffage" else null).joinToString(" · "),
        couleur = if (pct == null) Texte else if (pct <= 10) Rouge else if (pct <= 20) Ambre else Texte,
        chauffe = e.chauffageBatterie)
    }
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
      Tuile("Conso", texteConsoInstantanee(e.consoInstantanee).trim(), "kWh/100", "moyenne ${nombre(e.moyenneKwh100, 1)}",
        teinte = if ((e.consoInstantanee ?: 0.0) < 0) Vert else null) // vert en récupération
      Box(Modifier.weight(1f)) {
        Row { Tuile("Trajet", nombre(e.distanceKm, 1), "km", e.vent?.let { "${it.libelle.lowercase()} ${nombre(e.ventKmh)} km/h" } ?: "vent --") }
        Box(Modifier.align(Alignment.TopEnd).padding(6.dp)) { BoutonPetit("■") { t.arreter() } }
      }
    }
  }
}

/** Case titrée : gros chiffre et unité, détail plus petit dessous. */
@Composable
private fun androidx.compose.foundation.layout.RowScope.Tuile(legende: String, valeur: String, unite: String, detail: String, couleur: Color = Texte, teinte: Color? = null, chauffe: Boolean = false) {
  Column(Modifier.weight(1f).cadre(12.dp, teinte?.copy(alpha = 0.14f) ?: Verre, teinte ?: Bord).padding(horizontal = 12.dp, vertical = 6.dp)) {
    Legende(legende)
    Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
      Valeur(valeur, unite, 24.sp, couleur)
      if (chauffe) Text("♨", color = Ambre, fontSize = 20.sp) // préchauffage en marche, comme sur l'écran sans carte
    }
    Text(detail.ifEmpty { " " }, color = Doux, fontSize = 11.sp, lineHeight = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
  }
}

// ---------- Éléments communs ----------

@Composable
private fun Legende(texte: String) =
  Text(texte.uppercase(), color = Doux, fontSize = 9.sp, lineHeight = 11.sp, fontWeight = FontWeight.Medium, letterSpacing = 1.sp,
    maxLines = 1, overflow = TextOverflow.Ellipsis)

/** Gros chiffre et son unité, alignés sur la même ligne de base. */
@Composable
private fun Valeur(valeur: String, unite: String?, taille: TextUnit, couleur: Color = Texte, police: FontFamily? = null) {
  Row(horizontalArrangement = Arrangement.spacedBy(3.dp)) {
    Text(valeur, color = couleur, fontSize = taille, lineHeight = taille * 1.15f, fontWeight = FontWeight.SemiBold, fontFamily = police,
      style = TextStyle(fontFeatureSettings = "tnum"), maxLines = 1, modifier = Modifier.alignByBaseline())
    if (unite != null) Text(unite, color = Doux, fontSize = 11.sp, maxLines = 1, modifier = Modifier.alignByBaseline())
  }
}

private fun Modifier.cadre(rayon: Dp, fond: Color = Verre, bord: Color = Bord): Modifier {
  val forme = RoundedCornerShape(rayon)
  return clip(forme).background(fond).border(1.dp, bord, forme)
}

// ---------- Haut : état des sources et nom de la route ----------

@Composable
private fun BarreHaut(t: Tableau, e: Ecran) {
  Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(6.dp), Alignment.CenterVertically) {
    if (t.mode == Mode.DEMO) Pastille("Démo", Accent)
    else {
      Pastille("GPS", couleur(t.etatGps))
      Pastille("Cartes", couleur(t.etatCartes))
      Pastille("Météo", couleur(t.etatMeteo))
      if (t.avecTeslemetry) Pastille("Teslemetry", couleur(t.teslemetry.etat), Modifier.clickable { t.ouvrirReglages() })
      Pastille("Voiture", t.voiture.etat.couleur, Modifier.clickable { t.ouvrirReglages() })
    }
    Box(Modifier.weight(1f), Alignment.Center) { Text(e.nomRoute.orEmpty(), color = Doux, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis) }
    Text(texteHeure(t.maintenantMs), color = Texte, fontSize = 13.sp)
  }
}

private fun couleur(etat: EtatSource) = when (etat) { EtatSource.OK -> Vert; EtatSource.ATTENTE -> Ambre; EtatSource.ERREUR -> Rouge }

@Composable
private fun Pastille(texte: String, couleur: Color, modifier: Modifier = Modifier) {
  Row(modifier.cadre(20.dp).padding(horizontal = 8.dp, vertical = 3.dp), Arrangement.spacedBy(4.dp), Alignment.CenterVertically) {
    Box(Modifier.size(6.dp).background(couleur, CircleShape))
    Text(texte, color = Texte, fontSize = 11.sp, lineHeight = 13.sp, fontWeight = FontWeight.Medium)
  }
}

// ---------- Gauche ----------

@Composable
private fun ColonneGauche(e: Ecran, modifier: Modifier) {
  Column(modifier, Arrangement.spacedBy(4.dp), Alignment.CenterHorizontally) {
    PanneauLimite(e.limiteKmh)
    Legende(e.sourceLimite?.let { "Limitation · ${it.nom}" } ?: "Limitation")
    Spacer(Modifier.height(4.dp))
    Valeur(nombre(e.regulateurKmh), "km/h", 24.sp, if (e.regulateurKmh != null) Accent else Doux)
    Legende("Régulateur")
    Spacer(Modifier.height(4.dp))
    Batterie(e)
    Legende("Batterie")
  }
}

@Composable
private fun PanneauLimite(limiteKmh: Double?, taille: Dp = 76.dp) {
  Box(Modifier.alpha(if (limiteKmh == null) 0.4f else 1f).size(taille).background(Color.White, CircleShape).border(taille * 0.12f, Rouge, CircleShape), Alignment.Center) {
    Text(nombre(limiteKmh), color = Color.Black, fontSize = (taille.value * 0.4f).sp, fontWeight = FontWeight.Bold)
  }
}

@Composable
private fun Batterie(e: Ecran) {
  val pct = e.batteriePct
  val couleur = when { pct == null -> Doux; pct <= 10 -> Rouge; pct <= 20 -> Ambre; else -> Vert }
  Row(horizontalArrangement = Arrangement.spacedBy(5.dp), verticalAlignment = Alignment.CenterVertically) {
    Box(Modifier.size(28.dp, 14.dp).border(1.5.dp, Doux, RoundedCornerShape(3.dp)).padding(2.5.dp)) {
      Box(Modifier.fillMaxHeight().fillMaxWidth(((pct ?: 0.0) / 100).coerceIn(0.0, 1.0).toFloat()).background(couleur, RoundedCornerShape(1.dp)))
    }
    Valeur(nombre(pct), "%", 24.sp)
    e.tempBatterieC?.let { c ->
      // sous 20 °C la recharge rapide est bridée ; vers 30 °C et plus, la batterie est préchauffée
      Text("${nombre(c)} °C", color = if (c < 20) Accent else if (c >= 30) Ambre else Texte, fontSize = 16.sp, maxLines = 1)
    }
    if (e.chauffageBatterie) Text("♨", color = Ambre, fontSize = 16.sp) // préchauffage en marche
  }
}

// ---------- Compteur ----------

private const val VITESSE_MAX = 200.0
private const val ARC_DEBUT = -135f // arc de 270°, 0° = en haut
private const val ARC_ETENDUE = 270f
private fun part(kmh: Double) = (kmh.coerceIn(0.0, VITESSE_MAX) / VITESSE_MAX * ARC_ETENDUE).toFloat()

private fun pointArc(centre: Offset, r: Float, angleDeg: Float): Offset {
  val a = (angleDeg - 90) * PI / 180 // 0° = en haut, sens horaire
  return Offset(centre.x + r * cos(a).toFloat(), centre.y + r * sin(a).toFloat())
}

private fun DrawScope.arc(couleur: Brush, centre: Offset, r: Float, debut: Float, etendue: Float, epaisseur: Float, bout: StrokeCap = StrokeCap.Butt) =
  drawArc(couleur, debut - 90, etendue, false, Offset(centre.x - r, centre.y - r), Size(2 * r, 2 * r), style = Stroke(epaisseur, cap = bout))

private fun DrawScope.trait(couleur: Color, centre: Offset, r1: Float, r2: Float, angle: Float, epaisseur: Float, bout: StrokeCap = StrokeCap.Butt) =
  drawLine(couleur, pointArc(centre, r1, angle), pointArc(centre, r2, angle), epaisseur, bout)

@Composable
private fun Compteur(e: Ecran, modifier: Modifier, chiffres: Boolean = true) {
  val limite = e.limiteKmh
  val depasse = limite != null && e.vitesseKmh > limite + 3
  val mesureur = rememberTextMeasurer()
  BoxWithConstraints(modifier, Alignment.Center) {
    val taille = min(maxWidth, maxHeight)
    Canvas(Modifier.fillMaxSize()) {
      val centre = center
      val r = size.minDimension / 2 * 0.86f
      arc(Brush.linearGradient(listOf(Color.White.copy(0.07f), Color.White.copy(0.07f))), centre, r, ARC_DEBUT, ARC_ETENDUE, 12.dp.toPx(), StrokeCap.Round)
      if (e.vitesseKmh >= 1) {
        val couleur = Brush.horizontalGradient(if (depasse) listOf(Rouge, Rouge) else listOf(Bleu, Accent), centre.x - r, centre.x + r)
        arc(couleur, centre, r, ARC_DEBUT, part(e.vitesseKmh), 12.dp.toPx(), StrokeCap.Round)
      }
      for (v in 0..VITESSE_MAX.toInt() step 10) {
        val majeure = v % 20 == 0
        val angle = ARC_DEBUT + part(v.toDouble())
        trait(Color.White.copy(if (majeure) 0.5f else 0.25f), centre, r - 14.dp.toPx(), r - (if (majeure) 24 else 19).dp.toPx(), angle, (if (majeure) 2 else 1).dp.toPx())
        if (majeure && chiffres) {
          val texte = mesureur.measure(v.toString(), TextStyle(color = Doux, fontSize = 10.sp))
          val p = pointArc(centre, r - 36.dp.toPx(), angle)
          drawText(texte, topLeft = Offset(p.x - texte.size.width / 2, p.y - texte.size.height / 2))
        }
      }
      if (limite != null) trait(Rouge, centre, r - 10.dp.toPx(), r + 10.dp.toPx(), ARC_DEBUT + part(limite), 4.dp.toPx(), StrokeCap.Round)
    }
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
      val corps = (taille.value * 0.3f).sp
      Text(nombre(e.vitesseKmh), color = if (depasse) Rouge else Texte, fontSize = corps, lineHeight = corps, fontWeight = FontWeight.SemiBold,
        style = TextStyle(fontFeatureSettings = "tnum"))
      Text("KM/H", color = Doux, fontSize = (taille.value * 0.05f).sp, lineHeight = (taille.value * 0.06f).sp, letterSpacing = 2.sp)
      Volant(Modifier.padding(top = 4.dp).size(taille * 0.1f).alpha(if (e.autopilotActif) 1f else 0f))
    }
    if (e.zoneDanger) {
      // dans l'ouverture en bas du compteur ; jamais la position du radar (interdit)
      Text("⚠ ZONE DE DANGER", color = Ambre, fontSize = max(11f, taille.value * 0.045f).sp, fontWeight = FontWeight.SemiBold, letterSpacing = 1.sp,
        modifier = Modifier.offset(y = taille * 0.4f).cadre(20.dp, Ambre.copy(0.14f), Ambre).padding(horizontal = 10.dp, vertical = 4.dp))
    }
  }
}

/** Volant bleu : Autopilot actif. */
@Composable
private fun Volant(modifier: Modifier) = Canvas(modifier) {
  val r = size.minDimension / 2 * 0.88f
  val epaisseur = r * 0.22f
  drawCircle(BleuTesla, r, style = Stroke(epaisseur))
  drawCircle(BleuTesla, r * 0.3f)
  for (angle in listOf(-90f, 90f, 180f)) trait(BleuTesla, center, 0f, r, angle, epaisseur)
}

// ---------- Droite ----------

@Composable
private fun ColonneDroite(e: Ecran, modifier: Modifier) {
  val recup = (e.consoInstantanee ?: 0.0) < 0
  Column(modifier, Arrangement.spacedBy(6.dp), Alignment.CenterHorizontally) {
    JaugePuissance(e.puissanceKw, Modifier.fillMaxWidth().height(80.dp))
    Valeur(textePuissance(e.puissanceKw), "kW", 26.sp, police = FontFamily.Monospace)
    Column(Modifier.fillMaxWidth().cadre(12.dp, if (recup) Vert.copy(0.14f) else Verre, if (recup) Vert else Bord).padding(10.dp), Arrangement.spacedBy(5.dp)) {
      Legende("Instantanée")
      Valeur(texteConsoInstantanee(e.consoInstantanee), "kWh/100 km", 22.sp, police = FontFamily.Monospace)
      Canvas(Modifier.fillMaxWidth().height(5.dp)) {
        val y = size.height / 2
        drawLine(Color.White.copy(0.07f), Offset(y, y), Offset(size.width - y, y), size.height, StrokeCap.Round)
        val part = ((e.consoInstantanee ?: 0.0) / 40).coerceIn(0.0, 1.0).toFloat()
        if (part > 0) drawLine(Brush.horizontalGradient(listOf(Vert, Ambre, Rouge)), Offset(y, y), Offset(max(y, size.width * part - y), y), size.height, StrokeCap.Round)
      }
      Legende("Moyenne du trajet")
      Valeur(nombre(e.moyenneKwh100, 1), "kWh/100 km", 22.sp, Accent)
    }
  }
}

@Composable
private fun JaugePuissance(kw: Double?, modifier: Modifier) = Canvas(modifier) {
  fun angle(v: Double) = (-90 + (v.coerceIn(-60.0, 150.0) + 60) / 210 * 180).toFloat()
  val r = minOf(size.width / 2, size.height) * 0.85f
  val centre = Offset(size.width / 2, size.height * 0.95f)
  val zero = angle(0.0)
  val valeur = angle(kw ?: 0.0)
  fun uni(c: Color) = Brush.linearGradient(listOf(c, c))
  arc(uni(Color.White.copy(0.07f)), centre, r, -90f, 180f, 9.dp.toPx())
  if (abs(valeur - zero) >= 0.5f) arc(uni(if ((kw ?: 0.0) < 0) Vert else Accent), centre, r, minOf(zero, valeur), abs(valeur - zero), 9.dp.toPx())
  trait(Color.White.copy(0.6f), centre, r - 9.dp.toPx(), r + 9.dp.toPx(), zero, 2.dp.toPx())
}

// ---------- Bas ----------

@Composable
private fun BarreBas(t: Tableau, e: Ecran) {
  val minutes = (e.dureeS / 60).toInt()
  Row(Modifier.fillMaxWidth().cadre(14.dp).padding(horizontal = 14.dp, vertical = 7.dp), Arrangement.spacedBy(16.dp), Alignment.CenterVertically) {
    Info("Trajet", nombre(e.distanceKm, 1), "km")
    Info("Durée", "${minutes / 60}:${(minutes % 60).toString().padStart(2, '0')}", null)
    Info("Énergie", nombre(e.energieKwh, 1), "kWh")
    if (e.navigation.active) {
      Info(e.navigation.destinationNom ?: "Itinéraire", nombre(e.navigation.kmArrivee), "km")
      Info("Arrivée", e.heureArriveeMs?.let(::texteHeure) ?: "--:--", null)
    }
    Vent(e.vent, e.ventKmh)
    Info("Extérieur", nombre(e.temperature), "°C")
    Spacer(Modifier.weight(1f))
    BoutonPetit("Nouveau") { t.nouveauTrajet() }
    BoutonPetit("■") { t.arreter() }
  }
}

@Composable
fun Info(legende: String, valeur: String, unite: String?) = Column { Legende(legende); Valeur(valeur, unite, 18.sp) }

/** Vent vu du dessus, avant de la voiture en haut : la flèche montre d'où il vient. */
@Composable
private fun Vent(vent: VentRelatif?, vitesse: Double?) {
  Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
    Canvas(Modifier.size(34.dp)) {
      drawCircle(Bord, size.minDimension / 2 - 1.dp.toPx(), style = Stroke(1.5.dp.toPx()))
      drawLine(Doux.copy(0.6f), Offset(center.x, center.y - 4.dp.toPx()), Offset(center.x, center.y + 4.dp.toPx()), 8.dp.toPx(), StrokeCap.Round)
      if (vent != null) {
        val couleur = if (vent.face > 5) Ambre else if (vent.face < -5) Vert else Accent
        val pointe = Offset(center.x, 8.dp.toPx())
        val e = 2.dp.toPx()
        rotate(vent.angleRelatif.toFloat()) { // flèche dessinée venant de l'avant, tournée de l'angle d'où vient le vent
          drawLine(couleur, Offset(center.x, 0f), pointe, e, StrokeCap.Round)
          drawLine(couleur, Offset(pointe.x - 2 * e, pointe.y - 2 * e), pointe, e, StrokeCap.Round)
          drawLine(couleur, Offset(pointe.x + 2 * e, pointe.y - 2 * e), pointe, e, StrokeCap.Round)
        }
      }
    }
    Info(vent?.libelle ?: "Vent", nombre(vitesse), "km/h")
  }
}

@Composable
private fun BoutonPetit(texte: String, action: () -> Unit) =
  Text(texte, color = Texte, fontSize = 15.sp, maxLines = 1,
    modifier = Modifier.clip(RoundedCornerShape(9.dp)).background(Color.White.copy(0.07f)).clickable(onClick = action).padding(horizontal = 12.dp, vertical = 7.dp))
