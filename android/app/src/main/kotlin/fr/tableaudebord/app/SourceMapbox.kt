// Services Mapbox (clé saisie dans les Réglages) : limitation de vitesse, et itinéraire vers la destination de la voiture.
package fr.tableaudebord.app

import fr.tableaudebord.coeur.Itineraire
import fr.tableaudebord.coeur.LimiteRoute
import fr.tableaudebord.coeur.Point
import fr.tableaudebord.coeur.PositionGPS
import fr.tableaudebord.coeur.SuiviItineraire
import fr.tableaudebord.coeur.ajouterATrace
import fr.tableaudebord.coeur.choisirItineraire
import fr.tableaudebord.coeur.compterRequete
import fr.tableaudebord.coeur.distanceM
import fr.tableaudebord.coeur.limiteFinDeTrace
import fr.tableaudebord.coeur.lireItineraires
import fr.tableaudebord.coeur.quotaAtteint
import fr.tableaudebord.coeur.urlItineraire
import fr.tableaudebord.coeur.urlMapMatching
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch

/** Limitation de vitesse (Map Matching) : une requête au plus toutes les 3 s, en roulant. Portage de SourceLimites.swift. */
class SourceMapbox(private val portee: CoroutineScope, private val reglages: Reglages) {
  var etat = EtatSource.ATTENTE
    private set
  private var cleRefusee: String? = null
  private var trace = emptyList<PositionGPS>()
  private var resultat: LimiteRoute? = null
  private var recuLe = 0L
  private var derniereRequete = 0L
  private var enCours = false

  /** Clé présente, non refusée, quota du mois non atteint. */
  val disponible: Boolean
    get() = reglages.jetonMapbox.let { it.isNotEmpty() && it != cleRefusee } &&
      !quotaAtteint(reglages.compteurMapbox, System.currentTimeMillis().toDouble())

  /** À chaque position : dernière limitation connue, ou null. */
  fun mettreAJour(p: PositionGPS): LimiteRoute? {
    val maintenant = System.currentTimeMillis()
    trace = ajouterATrace(trace, p)
    if ((p.vitesse ?: 0.0) > 2 && trace.size >= 2 && !enCours && maintenant - derniereRequete >= 3000) {
      enCours = true
      derniereRequete = maintenant
      reglages.compteurMapbox = compterRequete(reglages.compteurMapbox, maintenant.toDouble())
      val cle = reglages.jetonMapbox
      val adresse = urlMapMatching(trace, cle)
      portee.launch {
        val r = telecharger(adresse, 8000)
        if (r.code == 401 || r.code == 403) cleRefusee = cle // OpenStreetMap prend le relais
        r.texte?.let(::limiteFinDeTrace)?.let {
          resultat = LimiteRoute(it.limite, nom = it.nom)
          recuLe = System.currentTimeMillis()
        }
        etat = if (r.texte != null) EtatSource.OK else EtatSource.ERREUR
        enCours = false
      }
    }
    return resultat.takeIf { maintenant - recuLe <= 30000 } // trop ancienne : plus affichée
  }
}

/** Itinéraire vers la destination lue dans la voiture : une requête par destination, puis seulement si l'on quitte le tracé. */
class SourceItineraire(private val portee: CoroutineScope, private val reglages: Reglages) {
  /** Message court sous le nom de la destination, ou null. */
  var info: String? = null
    private set
  private var suivi = SuiviItineraire()
  private var demandee: Point? = null

  /** `attendreVoiture` : Teslemetry donne l'itinéraire de la voiture, on n'en calcule un que s'il manque. */
  fun remettreAZero(attendreVoiture: Boolean) {
    suivi = SuiviItineraire(attendreVoiture)
    demandee = null
    info = null
  }

  /** Itinéraire reçu de la voiture elle-même (Teslemetry) : il remplace celui de Mapbox. */
  fun fourni(trace: List<Point>) {
    suivi.fourni(trace)
    demandee = null // une réponse de Mapbox en route ne l'écrasera pas
    info = null
  }

  /** `surTrace` : liste vide quand la destination vient de changer, puis le nouveau tracé. */
  fun mettreAJour(p: PositionGPS, arrivee: Point?, kmVoiture: Double?, maintenant: Double, surTrace: (List<Point>) -> Unit) {
    if (arrivee == null) info = null
    if (!suivi.faut(p, arrivee, maintenant) || arrivee == null) return
    demandee = arrivee
    if (suivi.sansTrace) surTrace(emptyList())
    val cle = reglages.jetonMapbox
    if (cle.isEmpty()) {
      info = "clé Mapbox nécessaire pour l'itinéraire"
      return
    }
    val enRoute = (p.vitesse ?: 0.0) > 1.5
    val adresse = urlItineraire(p.point, if (enRoute) p.cap else null, arrivee, cle)
    portee.launch {
      val r = telecharger(adresse, 15000)
      if (demandee?.let { distanceM(it, arrivee) > 1 } != false) return@launch // destination changée ou itinéraire reçu entre-temps
      val i = r.texte?.let { choisirItineraire(lireItineraires(it), kmVoiture) }
      if (i == null) {
        info = if (r.code == 401 || r.code == 403) "clé Mapbox refusée" else "itinéraire indisponible, nouvel essai…"
      } else {
        suivi.recu(i)
        info = comparer(i, kmVoiture)
        surTrace(i.trace)
      }
    }
  }

  /** Une longueur très différente montre que la voiture prend une autre route. */
  private fun comparer(i: Itineraire, kmVoiture: Double?) =
    "itinéraire calculé : ${nombre(i.km)} km" + (kmVoiture?.let { " · voiture : ${nombre(it)} km" } ?: "")
}
