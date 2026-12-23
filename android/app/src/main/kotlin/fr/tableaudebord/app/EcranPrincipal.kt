// Accueil (démarrer / démo / réglages) puis tableau de bord.
package fr.tableaudebord.app

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.displayCutoutPadding
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

@Composable
fun EcranPrincipal(tableau: Tableau, demarrer: (reprendre: Boolean) -> Unit, connecterVoiture: () -> Unit) {
  // Taille de texte fixe : agrandie par les réglages du téléphone, elle déborderait des cadrans
  CompositionLocalProvider(LocalDensity provides Density(LocalDensity.current.density, fontScale = 1f)) {
    Box(Modifier.fillMaxSize().background(Fond)) {
      if (tableau.reglagesOuverts) EcranReglages(tableau, connecterVoiture)
      else if (tableau.mode == Mode.ACCUEIL) Accueil(tableau, demarrer)
      else {
        if (tableau.garderEcranAllume) EcranAllume()
        BackHandler { } // le bouton retour ne ferme pas le trajet par accident : utiliser ■
        Cockpit(tableau)
      }
    }
  }
}

/** L'écran reste allumé pendant le trajet, jusqu'à ce que la voiture se mette en veille. */
@Composable
private fun EcranAllume() {
  val vue = LocalView.current
  DisposableEffect(vue) {
    vue.keepScreenOn = true
    onDispose { vue.keepScreenOn = false }
  }
}

@Composable
private fun Accueil(tableau: Tableau, demarrer: (Boolean) -> Unit) {
  Column(Modifier.fillMaxSize().displayCutoutPadding().padding(16.dp),
    verticalArrangement = Arrangement.spacedBy(12.dp, Alignment.CenterVertically), horizontalAlignment = Alignment.CenterHorizontally) {
    Text("Tableau de bord", color = Texte, fontSize = 32.sp, fontWeight = FontWeight.SemiBold)
    Text("Tesla Model Y · Voyage", color = Doux, fontSize = 16.sp)
    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
      Bouton("Démarrer le trajet", principal = true) { demarrer(false) }
      if (tableau.trajetARreprendre) Bouton("Reprendre le trajet en cours") { demarrer(true) }
    }
    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
      Bouton("Mode démonstration") { tableau.demarrer(demo = true) }
      Bouton("Réglages") { tableau.ouvrirReglages() }
    }
  }
}

@Composable
fun Bouton(texte: String, principal: Boolean = false, action: () -> Unit) {
  val forme = RoundedCornerShape(14.dp)
  val fond = if (principal) Brush.horizontalGradient(listOf(Bleu, Accent)) else Brush.horizontalGradient(listOf(Verre, Verre))
  Text(texte, color = if (principal) Color.White else Texte, fontSize = 17.sp, fontWeight = FontWeight.SemiBold,
    modifier = Modifier.clip(forme).background(fond).border(1.dp, Bord, forme).clickable(onClick = action)
      .padding(horizontal = if (principal) 40.dp else 18.dp, vertical = 13.dp))
}
