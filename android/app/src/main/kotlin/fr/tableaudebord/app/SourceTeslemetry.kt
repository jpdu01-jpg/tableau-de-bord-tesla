// Données de la voiture via Teslemetry (flux SSE), et commande de préchauffage. Portage de SourceTeslemetry.swift.
// Utilisé seulement si un jeton est enregistré dans les Réglages ; il n'est envoyé qu'à api.teslemetry.com.
package fr.tableaudebord.app

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import fr.tableaudebord.coeur.EvenementTeslemetry
import fr.tableaudebord.coeur.MemoireTesla
import fr.tableaudebord.coeur.MessageTesla
import fr.tableaudebord.coeur.ResultatCommande
import fr.tableaudebord.coeur.UniteRegulateur
import fr.tableaudebord.coeur.choisirVin
import fr.tableaudebord.coeur.devinerUniteRegulateur
import fr.tableaudebord.coeur.donneesTesla
import fr.tableaudebord.coeur.interpreterTeslemetry
import fr.tableaudebord.coeur.lireReponseCommande
import fr.tableaudebord.coeur.navigationDepuisChamps
import fr.tableaudebord.coeur.resumerConfigTeslemetry
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL

private const val API = "https://api.teslemetry.com"

private class ErreurTeslemetry(message: String) : Exception(message)

class SourceTeslemetry(private val portee: CoroutineScope, private val reglages: Reglages) {
  var etat by mutableStateOf(EtatSource.ATTENTE)
    private set
  var message by mutableStateOf("Non connecté")
    private set
  /** Fournie par l'app : sert à deviner l'unité du régulateur. */
  var vitesseGpsKmh: Double? = null
  private var travail: Job? = null
  private var liaison: HttpURLConnection? = null // flux ouvert
  private var vin: String? = null // connu une fois le flux ouvert (sert aux commandes)

  /** Écoute le flux jusqu'à arreter(). En cas de coupure : nouvel essai dans 10 s (30 s si erreur de compte). */
  fun demarrer(surMessage: (MessageTesla) -> Unit, surEtatVoiture: (String) -> Unit) {
    arreter()
    val jeton = reglages.jetonTeslemetry
    if (jeton.isEmpty()) return
    dire(EtatSource.ATTENTE, "Connexion…")
    travail = portee.launch {
      val memoire = MemoireTesla()
      while (true) {
        val attente = try {
          val v = trouverVin(jeton)
          vin = v
          ecouter(v, jeton, memoire, surMessage, surEtatVoiture)
          dire(EtatSource.ATTENTE, "Flux terminé, reconnexion…")
          10000L
        } catch (e: ErreurTeslemetry) {
          dire(EtatSource.ERREUR, e.message.orEmpty())
          30000L
        } catch (_: IOException) {
          currentCoroutineContext().ensureActive() // liaison fermée par arreter() : ce n'est pas une panne
          dire(EtatSource.ERREUR, "Teslemetry injoignable, nouvel essai…")
          10000L
        }
        delay(attente)
      }
    }
  }

  fun arreter() {
    travail?.cancel()
    travail = null
    fermerLiaison()
    vin = null
    dire(EtatSource.ATTENTE, "Non connecté")
  }

  /** Interrompt la lecture en cours, qui ne s'arrête pas toute seule (hors du fil de l'écran : c'est du réseau). */
  private fun fermerLiaison() {
    liaison?.let { Thread(it::disconnect).start() }
    liaison = null
  }

  private fun dire(e: EtatSource, m: String) {
    etat = e
    message = m
  }

  private suspend fun ecouter(vin: String, jeton: String, memoire: MemoireTesla, surMessage: (MessageTesla) -> Unit, surEtatVoiture: (String) -> Unit) {
    val c = ouvrir("/sse/$vin?topics=data,state", jeton, delaiMs = 120000) // le flux peut rester silencieux, voiture endormie
    c.setRequestProperty("Accept", "text/event-stream")
    c.setRequestProperty("Accept-Encoding", "identity") // sans compression, qui retarderait les messages
    liaison = c
    try {
      withContext(Dispatchers.IO) {
        verifier(c.responseCode)
        withContext(Dispatchers.Main) { dire(EtatSource.ATTENTE, "Connecté, en attente de la voiture") }
        c.inputStream.bufferedReader().use { flux ->
          while (true) {
            val ligne = flux.readLine() ?: break
            ensureActive()
            if (!ligne.startsWith("data:")) continue // chaque événement tient sur une ligne « data: … »
            withContext(Dispatchers.Main) { traiter(ligne.drop(5).trim(), vin, memoire, surMessage, surEtatVoiture) }
          }
        }
      }
    } finally {
      Thread(c::disconnect).start()
      if (liaison === c) liaison = null
    }
  }

  private fun traiter(texte: String, vin: String, memoire: MemoireTesla, surMessage: (MessageTesla) -> Unit, surEtatVoiture: (String) -> Unit) {
    when (val e = interpreterTeslemetry(texte, vin, System.currentTimeMillis().toDouble())) {
      is EvenementTeslemetry.Etat -> {
        if (e.etat == "asleep" || e.etat == "offline") dire(etat, if (e.etat == "asleep") "Connecté, voiture endormie" else "Connecté, voiture hors ligne")
        surEtatVoiture(e.etat)
      }
      is EvenementTeslemetry.Donnees -> {
        dire(EtatSource.OK, "Données reçues")
        if (reglages.regulateurEnMph == null) {
          devinerUniteRegulateur(e.champs["CruiseSetSpeed"]?.nombre, vitesseGpsKmh)?.let { reglages.regulateurEnMph = it == UniteRegulateur.MPH }
        }
        // Teslemetry documente CruiseSetSpeed en mph tant que l'unité n'a pas été devinée
        val unite = if (reglages.regulateurEnMph == false) UniteRegulateur.KMH else UniteRegulateur.MPH
        surMessage(MessageTesla(donneesTesla(e.champs, memoire, unite), navigationDepuisChamps(e.champs)))
      }
      EvenementTeslemetry.Perime, EvenementTeslemetry.Autre -> Unit
    }
  }

  /** Démarre le préchauffage de la batterie pour la recharge rapide (logiciel 2026.44 ou plus, clé virtuelle). */
  suspend fun prechauffer(): ResultatCommande {
    val v = vin ?: return ResultatCommande(false, reseau = true, raison = "voiture pas encore connue")
    return try {
      val (code, texte) = appeler("/api/1/vehicles/$v/custom_command/start_manual_preconditioning", reglages.jetonTeslemetry, commande = true)
      lireReponseCommande(code, texte)
    } catch (_: IOException) {
      lireReponseCommande(0, null)
    }
  }

  /** Voiture et champs configurés dans la console Teslemetry (gratuit, la voiture n'est pas réveillée). */
  suspend fun tester(): String = try {
    val jeton = reglages.jetonTeslemetry
    val v = trouverVin(jeton)
    val r = resumerConfigTeslemetry(lire("/api/config/$v", jeton))
    "Voiture trouvée : VIN …${v.takeLast(4)}\n" + when {
      r == null -> "Aucun champ configuré dans la console Teslemetry."
      r.manquants.isEmpty() -> "${r.nbChamps} champs configurés : tous ceux du tableau de bord sont là ✓"
      else -> "${r.nbChamps} champs configurés. À ajouter dans la console : ${r.manquants.joinToString(", ")}"
    }
  } catch (e: ErreurTeslemetry) {
    "Échec : ${e.message}"
  } catch (_: IOException) {
    "Échec : Teslemetry injoignable"
  }

  // ---------- Requêtes ----------

  private suspend fun trouverVin(jeton: String): String {
    val regle = reglages.vin
    return choisirVin(lire("/api/metadata", jeton), regle)
      ?: throw ErreurTeslemetry(if (regle.isEmpty()) "Aucune voiture sur ce compte Teslemetry" else "La voiture des Réglages n'est pas sur ce compte Teslemetry")
  }

  private suspend fun lire(chemin: String, jeton: String): String {
    val (code, texte) = appeler(chemin, jeton)
    verifier(code)
    return texte
  }

  private fun verifier(code: Int) {
    if (code == 401) throw ErreurTeslemetry("Jeton Teslemetry refusé : vérifie-le dans la console Teslemetry")
    if (code !in 200..299) throw ErreurTeslemetry("Teslemetry a répondu $code")
  }

  private suspend fun appeler(chemin: String, jeton: String, commande: Boolean = false): Pair<Int, String> = withContext(Dispatchers.IO) {
    val c = ouvrir(chemin, jeton, delaiMs = if (commande) 30000 else 15000)
    try {
      if (commande) {
        c.doOutput = true // requête POST
        c.setRequestProperty("Content-Type", "application/json")
        c.outputStream.use { it.write("{}".toByteArray()) }
      }
      val code = c.responseCode
      code to (if (code < 400) c.inputStream else c.errorStream)?.bufferedReader()?.use { it.readText() }.orEmpty()
    } finally {
      c.disconnect()
    }
  }

  private fun ouvrir(chemin: String, jeton: String, delaiMs: Int) = (URL(API + chemin).openConnection() as HttpURLConnection).apply {
    connectTimeout = 15000
    readTimeout = delaiMs
    instanceFollowRedirects = false // le jeton ne part jamais vers une autre adresse
    setRequestProperty("User-Agent", "TableauDeBord-Android/0.1")
    setRequestProperty("Authorization", "Bearer $jeton")
  }
}
