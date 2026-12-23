// Relie les sources (GPS, limitations, météo, ou démo) à la logique de conduite (Conduite, testée dans « coeur »).
// Aucun calcul métier ici : on transmet et on enregistre. Portage de Tableau.swift.
// À venir : boîtier Teslogic, sauvegarde en ligne.
package fr.tableaudebord.app

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import fr.tableaudebord.coeur.ActionPrechauffage
import fr.tableaudebord.coeur.Conduite
import fr.tableaudebord.coeur.Bascule
import fr.tableaudebord.coeur.ChangementsNavigation
import fr.tableaudebord.coeur.DonneesTesla
import fr.tableaudebord.coeur.Ecran
import fr.tableaudebord.coeur.FusionTesla
import fr.tableaudebord.coeur.MessageTesla
import fr.tableaudebord.coeur.PositionGPS
import fr.tableaudebord.coeur.Recu
import fr.tableaudebord.coeur.ResumeTrajet
import fr.tableaudebord.coeur.Simulation
import fr.tableaudebord.coeur.SourceLimite
import fr.tableaudebord.coeur.Trajet
import fr.tableaudebord.coeur.bornesRecharge
import fr.tableaudebord.coeur.deciderPrechauffage
import fr.tableaudebord.coeur.majHistorique
import fr.tableaudebord.coeur.radarsFrance
import fr.tableaudebord.coeur.texteRefus
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlin.math.roundToInt

enum class Mode { ACCUEIL, DEMO, REEL }

class Tableau(private val contexte: Context) {
  private val portee = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
  private val stockage = Stockage(contexte)
  private var conduite = Conduite()
  private var historique: List<ResumeTrajet> = stockage.historique(demo = false)
  private var dernierMouvementEnregistre: Double? = null
  private var minuteries = emptyList<Job>()
  val reglages = Reglages(contexte)
  val voiture = SourceVoiture(contexte, portee, reglages)
  val teslemetry = SourceTeslemetry(portee, reglages)
  private var fusion = FusionTesla()
  private val gps = SourceGPS(contexte)
  private val mapbox = SourceMapbox(portee, reglages)
  private val itineraire = SourceItineraire(portee, reglages)
  private val osm = SourceOSM(portee)
  private val meteo = SourceMeteo(portee)
  private val son = Son(contexte, portee)

  // Ce que l'écran lit : il se redessine à chaque changement
  var mode by mutableStateOf(Mode.ACCUEIL)
    private set
  var maintenantMs by mutableStateOf(System.currentTimeMillis().toDouble())
    private set
  var ecran by mutableStateOf<Ecran>(conduite.ecran(maintenantMs))
    private set
  var etatGps by mutableStateOf(EtatSource.ATTENTE)
    private set
  var etatCartes by mutableStateOf(EtatSource.ATTENTE)
    private set
  var etatMeteo by mutableStateOf(EtatSource.ATTENTE)
    private set
  var trajetARreprendre by mutableStateOf(stockage.trajetEnCours(demo = false) != null)
    private set

  var infoItineraire by mutableStateOf<String?>(null)
    private set
  /** Un jeton Teslemetry est enregistré (sinon : Bluetooth et itinéraire Mapbox seulement, aucun préchauffage). */
  var avecTeslemetry by mutableStateOf(reglages.jetonTeslemetry.isNotEmpty())
    private set
  /** Préchauffage batterie avant une borne non Tesla : texte affiché sur la carte (null : rien). */
  var prechauffage by mutableStateOf<String?>(null)
    private set
  private var prechauffageFaites = emptySet<String>()
  private var prechauffageCle: String? = null
  private var prechauffageEnCours: Job? = null
  private var prechauffageEssaiApres = 0.0
  /** Carte et compteurs côte à côte, au lieu du compteur seul. */
  var modeCarte by mutableStateOf(false)
  var reglagesOuverts by mutableStateOf(false)
    private set
  /** Faux quand la voiture est en veille : le téléphone peut éteindre son écran. */
  var garderEcranAllume by mutableStateOf(true)
    private set
  val position: PositionGPS? get() = conduite.position

  private val demo get() = mode == Mode.DEMO

  // ---------- Démarrage / arrêt ----------

  fun demarrer(demo: Boolean, reprendre: Boolean = false) {
    arreter()
    val enCours = if (reprendre) stockage.trajetEnCours(demo) else null
    conduite = Conduite(enCours ?: Trajet())
    conduite.radars = radarsFrance
    historique = stockage.historique(demo)
    dernierMouvementEnregistre = null
    itineraire.remettreAZero(attendreVoiture = avecTeslemetry)
    fusion = FusionTesla()
    prechauffage = null
    prechauffageFaites = emptySet()
    prechauffageCle = null
    prechauffageEssaiApres = 0.0
    modeCarte = false
    mode = if (demo) Mode.DEMO else Mode.REEL
    rafraichir(System.currentTimeMillis().toDouble())
    if (demo) {
      val simulation = Simulation(maintenantMs = maintenantMs)
      minuteries = listOf(toutesLes(1000) { avancerDemo(simulation) })
    } else {
      if (gps.autorise) ServiceTrajet.demarrer(contexte) // garde le GPS actif écran verrouillé
      gps.demarrer { surPosition(it, System.currentTimeMillis().toDouble()) }
      voiture.demarrer(::surVoiture, ::surPresence)
      teslemetry.demarrer(::surTeslemetry, ::surEtatVoiture) // sans jeton : ne fait rien
      minuteries = listOf(toutesLes(1000) { rafraichir(System.currentTimeMillis().toDouble()) }) // horloge et durée
    }
    minuteries += toutesLes(10000) { sauvegarder() } // le trajet survit à une fermeture de l'app
  }

  fun arreter() {
    sauvegarder()
    minuteries.forEach { it.cancel() }
    minuteries = emptyList()
    gps.arreter()
    voiture.arreter()
    teslemetry.arreter()
    prechauffageEnCours?.cancel()
    prechauffageEnCours = null
    if (mode == Mode.REEL) ServiceTrajet.arreter(contexte)
    mode = Mode.ACCUEIL
    trajetARreprendre = stockage.trajetEnCours(demo = false) != null
  }

  /** « Nouveau trajet » : le trajet en cours est déjà dans l'historique (résumé au dernier mouvement). */
  fun nouveauTrajet() {
    sauvegarder()
    conduite.trajet = Trajet()
    sauvegarder()
    rafraichir(maintenantMs)
  }

  // ---------- Réglages ----------

  fun ouvrirReglages() {
    reglagesOuverts = true
  }

  /** Hors trajet, la voiture n'est connectée que pendant les réglages. */
  fun fermerReglages() {
    reglagesOuverts = false
    if (mode != Mode.REEL) voiture.arreter()
  }

  fun connecterVoiture() = voiture.demarrer(::surVoiture, ::surPresence)

  /** Jeton vide : retour au fonctionnement sans Teslemetry, tout de suite. */
  fun enregistrerJetonTeslemetry(jeton: String) {
    reglages.jetonTeslemetry = jeton
    avecTeslemetry = jeton.isNotEmpty()
    teslemetry.arreter()
    prechauffage = null
    if (mode == Mode.REEL) teslemetry.demarrer(::surTeslemetry, ::surEtatVoiture)
  }

  private fun toutesLes(ms: Long, action: () -> Unit) = portee.launch {
    while (isActive) {
      delay(ms)
      action()
    }
  }

  // ---------- Réception des données ----------

  private fun rafraichir(maintenant: Double) {
    maintenantMs = maintenant
    ecran = conduite.ecran(maintenant, demo)
    garderEcranAllume = demo || !conduite.voitureEnVeille(maintenant)
    etatGps = gps.etat
    etatCartes = if (conduite.sourceLimite == SourceLimite.MAPBOX) mapbox.etat else osm.etat
    infoItineraire = if (demo) null else itineraire.info
    etatMeteo = meteo.etat
  }

  private fun surPosition(p: PositionGPS, maintenant: Double) {
    val ancien = conduite.trajet
    if (conduite.recevoirPosition(p, maintenant)) {
      enregistrerHistorique(ancien) // l'ancien trajet est fini : on fige son résumé
      sauvegarder()
    }
    if (conduite.entreeZoneDanger) son.zoneDanger() // distinct des bips de la voiture, une fois à l'entrée
    // Mapbox d'abord ; OpenStreetMap sans clé, ou quand Mapbox ne répond pas
    val parMapbox = if (!demo && mapbox.disponible) mapbox.mettreAJour(p) else null
    val secours = parMapbox == null && (demo || !mapbox.disponible || mapbox.etat == EtatSource.ERREUR)
    conduite.limite = if (secours) osm.mettreAJour(p) else parMapbox
    conduite.sourceLimite = if (secours) SourceLimite.OSM else SourceLimite.MAPBOX
    if (!demo) {
      val n = conduite.navigation
      itineraire.mettreAJour(p, n.destinationPos, n.kmArrivee, maintenant) { trace -> conduite.recevoirItineraire(trace) }
    }
    conduite.meteo = meteo.mettreAJour(p)
    teslemetry.vitesseGpsKmh = (p.vitesse ?: 0.0) * 3.6
    rafraichir(maintenant)
  }

  /** Lecture reçue de la voiture par son Bluetooth. Ignorée hors trajet (réglages) et en démo. */
  private fun surVoiture(m: MessageTesla) {
    if (mode != Mode.REEL) return
    val maintenant = System.currentTimeMillis().toDouble()
    surTesla(fusion.parBluetooth(m, maintenant), maintenant)
  }

  private fun surPresence(aBord: Boolean) {
    if (mode == Mode.REEL) conduite.recevoirPresence(aBord, System.currentTimeMillis().toDouble())
  }

  private fun surTeslemetry(m: MessageTesla) {
    if (mode != Mode.REEL) return
    val maintenant = System.currentTimeMillis().toDouble()
    surTesla(fusion.parTeslemetry(m, maintenant), maintenant)
  }

  private fun surTesla(m: MessageTesla, maintenant: Double) {
    val suite = conduite.recevoirTesla(m, maintenant)
    m.navigation.trace?.let { itineraire.fourni(it.valeur.orEmpty()) } // tracé reçu de la voiture, par Teslemetry
    basculer(suite.bascule)
    if (suite.gare) sauvegarder()
    if (m.navigation.minutesArrivee != null || m.navigation.destinationPos != null) verifierPrechauffage(maintenant)
    rafraichir(maintenant)
  }

  /** Voiture endormie ou hors ligne selon Teslemetry : garée, sauf si son Bluetooth répond encore. */
  private fun surEtatVoiture(etat: String) {
    val maintenant = System.currentTimeMillis().toDouble()
    if (mode != Mode.REEL || fusion.bluetoothRecent(maintenant)) return
    if (conduite.recevoirEtatVoiture(etat)) sauvegarder()
  }

  /**
   * Préchauffage de la batterie : la voiture le fait seule vers un Superchargeur, pas vers Electra, Ionity…
   * Quand le prochain arrêt est une borne non Tesla et que l'arrivée approche, on le demande, une fois par borne.
   */
  private fun verifierPrechauffage(maintenant: Double) {
    if (!avecTeslemetry) return // la commande passe par Teslemetry
    val nav = conduite.navigation
    val d = if (nav.active) deciderPrechauffage(nav.destinationPos, nav.destinationNom, nav.minutesArrivee, conduite.meteo?.temperature,
      bornesRecharge, prechauffageFaites) else null
    if (d == null) {
      prechauffageCle = null
      prechauffage = null
      return
    }
    if (d.cle != prechauffageCle) {
      prechauffageCle = d.cle
      prechauffage = null
    }
    if (d.action == ActionPrechauffage.ATTENDRE) prechauffage = "Préchauffage ${d.borne.nom} dans ${d.dansMin.roundToInt()} min"
    if (d.action != ActionPrechauffage.DEMARRER || prechauffageEnCours?.isActive == true || maintenant < prechauffageEssaiApres) return
    if (demo) { // mode démo : pas de commande envoyée
      prechauffageFaites += d.cle
      prechauffage = "Préchauffage ${d.borne.nom} lancé (démo)"
      return
    }
    prechauffage = "Préchauffage ${d.borne.nom} : envoi…"
    prechauffageEnCours = portee.launch {
      val r = teslemetry.prechauffer()
      if (r.ok || !r.reseau) prechauffageFaites += d.cle // refus de la voiture : on ne réessaie pas
      else prechauffageEssaiApres = System.currentTimeMillis() + 60000.0 // réseau : nouvel essai dans 1 min
      if (prechauffageCle == d.cle) prechauffage = if (r.ok) "Préchauffage ${d.borne.nom} lancé" else "Préchauffage impossible : ${texteRefus(r.raison)}"
    }
  }

  /** Une destination saisie dans la voiture ouvre la carte, sa suppression la ferme. */
  private fun basculer(b: Bascule?) {
    if (b != null) modeCarte = b == Bascule.OUVRIR
  }

  private fun avancerDemo(simulation: Simulation) {
    simulation.ventDeFaceMs = (ecran.vent?.face ?: 0.0) / 3.6
    val (p, v) = simulation.avancer()
    surTesla(MessageTesla(
      donnees = DonneesTesla(v.puissanceKw, Recu(v.regulateurKmh), v.rapport, v.batteriePct, v.chauffageBatterie),
      navigation = v.navigation ?: ChangementsNavigation(),
      autopilotActif = v.autopilotActif,
      tempBatterieC = v.tempBatterieC,
      angleMortGauche = v.angleMortGauche,
      angleMortDroit = v.angleMortDroit,
    ), p.t)
    surPosition(p, p.t)
  }

  // ---------- Enregistrement ----------

  private fun sauvegarder() {
    if (mode == Mode.ACCUEIL) return
    stockage.enregistrerTrajet(conduite.trajet, demo)
    enregistrerHistorique(conduite.trajet)
  }

  /** Résumé mis à jour seulement quand on a roulé depuis la dernière fois. */
  private fun enregistrerHistorique(trajet: Trajet) {
    val mouvement = trajet.dernierMouvement
    if (mouvement == null || mouvement == dernierMouvementEnregistre) return
    val resume = conduite.resumePourHistorique(historique.firstOrNull { it.debut == trajet.debut }, maintenantMs, trajet) ?: return
    dernierMouvementEnregistre = mouvement
    historique = majHistorique(historique, resume)
    stockage.enregistrerHistorique(historique, demo)
  }
}
