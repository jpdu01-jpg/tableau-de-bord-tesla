// Fichiers privés de l'app : historique des trajets et trajet en cours.
// Les trajets de démonstration ont leurs propres fichiers, pour ne pas fausser le vrai historique.
package fr.tableaudebord.app

import android.content.Context
import android.util.AtomicFile
import fr.tableaudebord.coeur.ResumeTrajet
import fr.tableaudebord.coeur.Trajet
import fr.tableaudebord.coeur.ecrireTrajets
import fr.tableaudebord.coeur.lireTrajets
import java.io.File
import java.io.IOException

class Stockage(private val contexte: Context) {
  private fun fichier(nom: String, demo: Boolean) = AtomicFile(File(contexte.filesDir, if (demo) "$nom-demo.json" else "$nom.json"))
  private fun lire(f: AtomicFile): String? = try { f.readFully().toString(Charsets.UTF_8) } catch (_: IOException) { null }

  /** Écriture complète ou pas du tout : une coupure en plein milieu ne perd pas l'ancien fichier. */
  private fun ecrire(f: AtomicFile, texte: String) {
    val flux = try { f.startWrite() } catch (_: IOException) { return }
    try {
      flux.write(texte.toByteArray())
      f.finishWrite(flux)
    } catch (_: IOException) {
      f.failWrite(flux)
    }
  }

  fun historique(demo: Boolean): List<ResumeTrajet> = lire(fichier("historique", demo))?.let(::lireTrajets).orEmpty()
  fun enregistrerHistorique(liste: List<ResumeTrajet>, demo: Boolean) = ecrire(fichier("historique", demo), ecrireTrajets(liste))
  fun trajetEnCours(demo: Boolean): Trajet? = lire(fichier("trajet", demo))?.let(Trajet::depuisJson)
  fun enregistrerTrajet(t: Trajet, demo: Boolean) = ecrire(fichier("trajet", demo), t.versJson())
}
