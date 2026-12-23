// Données de la voiture par son propre Bluetooth (sans boîtier, sans abonnement, sans internet).
// Lecture seule : la clé de l'app n'a pas le droit de commander la voiture. Protocole : Voiture.kt (coeur).
package fr.tableaudebord.app

import android.Manifest.permission.BLUETOOTH_CONNECT
import android.Manifest.permission.BLUETOOTH_SCAN
import android.bluetooth.BluetoothDevice
import android.content.Context
import android.content.pm.PackageManager.PERMISSION_GRANTED
import android.os.Build
import android.os.SystemClock
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import fr.tableaudebord.coeur.Demande
import fr.tableaudebord.coeur.Donnees
import fr.tableaudebord.coeur.MessageTesla
import fr.tableaudebord.coeur.Reponse
import fr.tableaudebord.coeur.SessionVoiture
import fr.tableaudebord.coeur.demandeAjoutCle
import fr.tableaudebord.coeur.demandeDonnees
import fr.tableaudebord.coeur.demanderPresence
import fr.tableaudebord.coeur.lireDonneesVoiture
import fr.tableaudebord.coeur.lirePresence
import fr.tableaudebord.coeur.nomBluetooth
import fr.tableaudebord.coeur.vinValide
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.ClosedReceiveChannelException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import java.security.SecureRandom

enum class EtatVoiture { ETEINTE, RECHERCHE, CLE_A_AJOUTER, CONNECTEE, ERREUR }

class SourceVoiture(private val contexte: Context, private val portee: CoroutineScope, private val reglages: Reglages) {
  var etat by mutableStateOf(EtatVoiture.ETEINTE)
    private set
  var message by mutableStateOf("Non connectée")
    private set
  /** Dernière destination lue, pour la montrer dans les réglages. */
  var derniereDestination by mutableStateOf<String?>(null)
    private set
  private var travail: Job? = null
  private var appareil: BluetoothDevice? = null // déjà trouvé : reconnexion sans nouvelle recherche, même écran éteint
  private var vinConnu = ""
  private var ajouterCle = false
  private var surPresence: (Boolean) -> Unit = {}
  private val aleatoire = SecureRandom()
  private fun hasard(n: Int) = ByteArray(n).also(aleatoire::nextBytes)
  private fun horloge() = SystemClock.elapsedRealtime().toDouble()

  val autorisee: Boolean
    get() = Build.VERSION.SDK_INT < 31 ||
      listOf(BLUETOOTH_SCAN, BLUETOOTH_CONNECT).all { contexte.checkSelfPermission(it) == PERMISSION_GRANTED }

  /** `surMessage` : appelé à chaque lecture ; `surPresence` : voiture en P, quelqu'un à bord ? Se reconnecte tout seul jusqu'à arreter(). */
  fun demarrer(surMessage: (MessageTesla) -> Unit, surPresence: (Boolean) -> Unit) {
    arreter()
    this.surPresence = surPresence
    val vin = reglages.vin
    if (!vinValide(vin)) return
    if (!autorisee) {
      dire(EtatVoiture.ERREUR, "Bluetooth non autorisé pour l'app")
      return
    }
    if (vin != vinConnu) appareil = null // autre voiture
    vinConnu = vin
    travail = portee.launch {
      while (true) {
        try {
          dialoguer(vin, surMessage)
        } catch (e: ErreurVoiture) {
          dire(EtatVoiture.ERREUR, e.message ?: "Liaison coupée")
        } catch (_: SecurityException) {
          dire(EtatVoiture.ERREUR, "Bluetooth non autorisé pour l'app") // autorisation retirée en route
        } catch (_: ClosedReceiveChannelException) {
          dire(EtatVoiture.ERREUR, "Liaison coupée, nouvel essai…")
        }
        delay(8000) // Android bloque les recherches trop rapprochées
      }
    }
  }

  fun arreter() {
    travail?.cancel()
    travail = null
    ajouterCle = false
    derniereDestination = null
    dire(EtatVoiture.ETEINTE, "Non connectée")
  }

  /** À lancer à bord, carte Tesla en main. */
  fun demanderAjoutCle() { ajouterCle = true }

  private fun dire(e: EtatVoiture, m: String) {
    etat = e
    message = m
  }

  private suspend fun dialoguer(vin: String, surMessage: (MessageTesla) -> Unit) {
    val connu = appareil
    if (connu == null) {
      dire(EtatVoiture.RECHERCHE, "Recherche de la voiture…")
      appareil = chercherVoiture(contexte, nomBluetooth(vin), 25000)
    }
    val lien = LienBluetooth(contexte, appareil ?: throw ErreurVoiture("Voiture introuvable (trop loin, ou VIN incorrect)"))
    try {
      if (etat != EtatVoiture.RECHERCHE) dire(EtatVoiture.RECHERCHE, "Connexion…")
      try {
        lien.ouvrir()
      } catch (e: ErreurVoiture) {
        appareil = null // la prochaine fois, on cherche à nouveau
        throw e
      }
      lire(lien, vin, surMessage)
    } finally {
      lien.fermer()
    }
  }

  private suspend fun lire(lien: LienBluetooth, vin: String, surMessage: (MessageTesla) -> Unit) {
    val cle = reglages.cleVoiture
    val session = SessionVoiture(vin, cle.privee, cle.publique, hasard = ::hasard)
    var echecs = 0
    var prochaineLente = 0.0 // charge et climatisation : toutes les 30 s
    var lente = Donnees.CHARGE
    var gareeDepuis: Double? = null
    var prochainePresence = 0.0 // voiture en P : toutes les 10 s
    while (true) {
      if (!session.prete) ouvrirSession(lien, session, cle.publique)

      // Garée depuis longtemps : on n'interroge plus l'écran, pour laisser la voiture s'endormir.
      if (gareeDepuis?.let { horloge() - it > GAREE_LONGTEMPS_MS } == true) {
        dire(EtatVoiture.CONNECTEE, "Voiture garée : lecture en pause")
        if (presence(lien)?.also(surPresence) == true) gareeDepuis = null else delay(10000)
        continue
      }

      val quoi = if (horloge() >= prochaineLente) lente else Donnees.CONDUITE
      when (val r = demander(lien, session, session.chiffrer(demandeDonnees(quoi), horloge(), compression = true))) {
        is Reponse.Contenu -> {
          echecs = 0
          dire(EtatVoiture.CONNECTEE, "Connectée")
          val m = lireDonneesVoiture(r.octets)
          if (m != null) {
            if (quoi == Donnees.CONDUITE) {
              derniereDestination = m.navigation.destinationNom?.valeur
              gareeDepuis = if (m.donnees.rapport == "P") gareeDepuis ?: horloge() else null
            }
            surMessage(m)
          }
          if (quoi != Donnees.CONDUITE) {
            if (quoi == Donnees.CHARGE) lente = Donnees.CLIMAT
            else { lente = Donnees.CHARGE; prochaineLente = horloge() + 30000 }
            continue // la conduite tout de suite après
          }
          if (gareeDepuis != null && horloge() >= prochainePresence) {
            prochainePresence = horloge() + 10000
            presence(lien)?.let(surPresence)
          }
          delay(if (gareeDepuis == null) 700 else 3000)
        }
        Reponse.CleInconnue -> session.fermer()
        is Reponse.Refus -> {
          if (r.rouvrir) session.fermer()
          if (++echecs >= 5) throw ErreurVoiture(texteErreur(r.erreur))
          delay(1000)
        }
        else -> { // pas de réponse
          if (++echecs >= 3) throw ErreurVoiture("La voiture ne répond plus")
          session.fermer()
        }
      }
    }
  }

  /** Échange de clés ; si la voiture ne connaît pas encore l'app, attend que la clé soit ajoutée. */
  private suspend fun ouvrirSession(lien: LienBluetooth, session: SessionVoiture, clePublique: ByteArray) {
    var silences = 0
    while (true) {
      if (ajouterCle) {
        ajouterCle = false
        lien.envoyer(demandeAjoutCle(clePublique))
        dire(EtatVoiture.CLE_A_AJOUTER, "Pose ta carte Tesla sur la console centrale, puis accepte sur l'écran de la voiture.")
        delay(3000)
      }
      when (val r = demander(lien, session, session.demanderSession())) {
        Reponse.SessionPrete -> return
        Reponse.CleInconnue -> {
          if (etat != EtatVoiture.CLE_A_AJOUTER) dire(EtatVoiture.CLE_A_AJOUTER, "Voiture trouvée. Il reste à ajouter la clé de l'app.")
          silences = 0
          delay(2000)
        }
        is Reponse.Refus -> if (++silences >= 5) throw ErreurVoiture(texteErreur(r.erreur)) else delay(1000)
        else -> if (++silences >= 5) throw ErreurVoiture("La voiture ne répond pas (endormie ? ouvre une porte)")
      }
    }
  }

  /** Envoie une demande et attend sa réponse ; null au bout de 3 s. */
  private suspend fun demander(lien: LienBluetooth, session: SessionVoiture, d: Demande): Reponse? {
    lien.envoyer(d.octets)
    return withTimeoutOrNull(3000) {
      var r: Reponse
      do r = session.lire(lien.recus.receive(), d, horloge()) while (r == Reponse.Ignoree)
      r
    }
  }

  private suspend fun presence(lien: LienBluetooth): Boolean? {
    val d = demanderPresence(::hasard)
    lien.envoyer(d.octets)
    return withTimeoutOrNull(3000) {
      var r: Boolean?
      do r = lirePresence(lien.recus.receive(), d) while (r == null)
      r
    }
  }

  private fun texteErreur(n: Int) = when (n) {
    1, 2, 11 -> "La voiture est occupée, nouvel essai…"
    7 -> "La voiture refuse la lecture avec cette clé"
    12 -> "Ce VIN n'est pas celui de la voiture"
    21 -> "L'accès mobile est désactivé dans la voiture"
    25 -> "Réponse de la voiture trop longue pour le Bluetooth"
    else -> "La voiture refuse la demande (erreur $n)"
  }

  private companion object { const val GAREE_LONGTEMPS_MS = 10 * 60000.0 }
}
