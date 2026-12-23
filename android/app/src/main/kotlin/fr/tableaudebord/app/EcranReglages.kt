// Réglages : voiture (VIN, ajout de la clé, état de la liaison), clé Mapbox et jeton Teslemetry (facultatif).
package fr.tableaudebord.app

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.displayCutoutPadding
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import fr.tableaudebord.coeur.vinValide
import kotlinx.coroutines.launch

@Composable
fun EcranReglages(t: Tableau, connecterVoiture: () -> Unit) = MaterialTheme(darkColorScheme(primary = Accent)) {
  BackHandler { t.fermerReglages() }
  Column(Modifier.fillMaxSize().background(Fond).displayCutoutPadding().imePadding().verticalScroll(rememberScrollState()).padding(horizontal = 24.dp, vertical = 14.dp),
    Arrangement.spacedBy(10.dp)) {
    Row(verticalAlignment = Alignment.CenterVertically) {
      Text("Réglages", color = Texte, fontSize = 24.sp, fontWeight = FontWeight.SemiBold)
      Spacer(Modifier.weight(1f))
      Bouton("Fermer") { t.fermerReglages() }
    }
    Voiture(t, connecterVoiture)
    Mapbox(t)
    Teslemetry(t)
    Note("Les clés et le VIN restent dans ce téléphone, chiffrés. Pour les effacer : laisser vide et enregistrer.")
  }
}

@Composable
private fun Voiture(t: Tableau, connecter: () -> Unit) {
  var vin by remember { mutableStateOf(t.reglages.vin) }
  var probleme by remember { mutableStateOf<String?>(null) }
  Titre("Voiture (Bluetooth)")
  Saisie(if (vin.isEmpty()) "VIN de la voiture (17 caractères)" else "VIN enregistré : …${vin.takeLast(4)} (saisir pour remplacer)") { saisi ->
    val v = saisi.trim().uppercase()
    if (v.isEmpty() || vinValide(v)) {
      if (v != vin) t.voiture.arreter()
      t.reglages.vin = v
      vin = v
      probleme = null
    } else probleme = "Un VIN a 17 lettres et chiffres, sans I, O ni Q. Il est sur l'écran de la voiture : Contrôles → Logiciel."
    probleme == null
  }
  probleme?.let { Text(it, color = Rouge, fontSize = 13.sp) }
  if (vin.isEmpty()) return

  val v = t.voiture
  Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
    if (v.etat == EtatVoiture.ETEINTE) Bouton("Connecter la voiture", principal = true, connecter)
    if (v.etat == EtatVoiture.CLE_A_AJOUTER) Bouton("Ajouter la clé", principal = true) { v.demanderAjoutCle() }
    Text(v.message, color = v.etat.couleur, fontSize = 14.sp, modifier = Modifier.weight(1f))
  }
  if (v.etat == EtatVoiture.CONNECTEE) Text("Destination dans la voiture : ${v.derniereDestination ?: "aucune"}", color = Texte, fontSize = 14.sp)
  Note("La première fois, à bord : « Connecter », « Ajouter la clé », puis carte Tesla sur la console centrale et accord sur l'écran de la voiture. " +
    "Cette clé permet seulement de lire les données : elle ne peut ni ouvrir ni démarrer la voiture. On la retire dans la voiture : Contrôles → Serrures.")
}

@Composable
private fun Mapbox(t: Tableau) {
  var presente by remember { mutableStateOf(t.reglages.jetonMapbox.isNotEmpty()) }
  var probleme by remember { mutableStateOf(false) }
  Titre("Clé Mapbox (itinéraire et limitations)")
  Saisie(if (presente) "Clé enregistrée (saisir pour remplacer)" else "pk.…", secret = true) { saisi ->
    val cle = saisi.trim()
    probleme = cle.isNotEmpty() && !cle.startsWith("pk.")
    if (!probleme) {
      t.reglages.jetonMapbox = cle
      presente = cle.isNotEmpty()
    }
    !probleme
  }
  if (probleme) Text("Il faut la clé publique, qui commence par « pk. ».", color = Rouge, fontSize = 13.sp)
  Note(if (presente) "${t.reglages.compteurMapbox?.n ?: 0} demandes de limitation ce mois-ci depuis ce téléphone (gratuit jusqu'à 100 000)."
    else "Sans clé : pas d'itinéraire, et des limitations OpenStreetMap moins fiables.")
}

@Composable
private fun Teslemetry(t: Tableau) {
  var probleme by remember { mutableStateOf(false) }
  var resultat by remember { mutableStateOf("") }
  var test by remember { mutableStateOf(false) }
  val portee = rememberCoroutineScope()
  Titre("Jeton Teslemetry (facultatif)")
  Saisie(if (t.avecTeslemetry) "Jeton enregistré (saisir pour remplacer)" else "Jeton de la console Teslemetry", secret = true) { saisi ->
    val jeton = saisi.trim()
    probleme = jeton.any { it !in '!'..'~' } // un jeton n'a ni espace ni accent
    if (!probleme) t.enregistrerJetonTeslemetry(jeton)
    resultat = ""
    !probleme
  }
  if (probleme) Text("Ce jeton contient un espace ou un caractère inattendu.", color = Rouge, fontSize = 13.sp)
  if (t.avecTeslemetry) {
    Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
      Bouton(if (test) "Test en cours…" else "Tester la connexion") {
        if (!test) portee.launch {
          test = true
          try { resultat = t.teslemetry.tester() } finally { test = false }
        }
      }
      Text(if (t.mode == Mode.REEL) t.teslemetry.message else "", color = Doux, fontSize = 14.sp, modifier = Modifier.weight(1f))
    }
    if (resultat.isNotEmpty()) Text(resultat, color = Texte, fontSize = 13.sp)
  }
  Note(if (t.avecTeslemetry) "Teslemetry ajoute l'itinéraire exact de la voiture, lance le préchauffage avant une borne non Tesla, et prend le relais si le Bluetooth ne répond pas."
    else "Sans jeton : la voiture est lue en Bluetooth et l'itinéraire est calculé par Mapbox. Teslemetry n'est jamais appelé.")
}

/** Champ et bouton « Enregistrer » ; le champ se vide si `enregistrer` renvoie true. */
@Composable
private fun Saisie(indication: String, secret: Boolean = false, enregistrer: (String) -> Boolean) {
  var texte by remember { mutableStateOf("") }
  val clavier = LocalFocusManager.current
  Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
    OutlinedTextField(texte, { texte = it }, Modifier.weight(1f), label = { Text(indication) }, singleLine = true,
      visualTransformation = if (secret) PasswordVisualTransformation() else VisualTransformation.None,
      keyboardOptions = KeyboardOptions(if (secret) KeyboardCapitalization.None else KeyboardCapitalization.Characters, autoCorrectEnabled = false,
        keyboardType = if (secret) KeyboardType.Password else KeyboardType.Ascii))
    Bouton("Enregistrer") {
      if (enregistrer(texte)) {
        texte = ""
        clavier.clearFocus() // ferme le clavier
      }
    }
  }
}

@Composable private fun Titre(t: String) = Text(t, color = Accent, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(top = 6.dp))
@Composable private fun Note(t: String) = Text(t, color = Doux, fontSize = 12.sp, lineHeight = 16.sp, modifier = Modifier.fillMaxWidth())
