// Réunion des sources pendant un trajet : quelle valeur afficher, quand commencer un nouveau trajet.
// Portage de Conduite.swift (logique de src/app.js), ici pur et testé.
// Toutes les heures sont en millisecondes ; `maintenant` est toujours passé par l'app (horloge du téléphone,
// ou horloge simulée en démo).
package fr.tableaudebord.coeur

import kotlin.math.max

/** Limitation trouvée pour la route suivie (Mapbox ou OpenStreetMap), avec le nom de la route. */
data class LimiteRoute(val limiteKmh: Double?, val ref: String? = null, val nom: String? = null)

enum class SourceLimite(val nom: String) { VOITURE("Voiture"), MAPBOX("Mapbox"), OSM("OSM") }

/** Météo Open-Meteo à la position de la voiture. */
data class Meteo(val ventVientDe: Double, val vitesseVent: Double, val temperature: Double)

/** Données Tesla reçues (Teslemetry ou démo), déjà converties par donneesTesla / navigationDepuisChamps. */
data class MessageTesla(
  val donnees: DonneesTesla = DonneesTesla(),
  val navigation: ChangementsNavigation = ChangementsNavigation(),
  // démo seulement (en réel : boîtier)
  val autopilotActif: Boolean? = null,
  val tempBatterieC: Double? = null,
  val angleMortGauche: Boolean? = null,
  val angleMortDroit: Boolean? = null,
)

/** Ce que l'écran affiche, calculé à partir de toutes les sources. */
data class Ecran(
  val vitesseKmh: Double,
  val limiteKmh: Double?,
  val sourceLimite: SourceLimite?,
  val nomRoute: String?,
  val regulateurKmh: Double?,
  val autopilotActif: Boolean,
  val angleMortGauche: Boolean, // bord de l'écran orange clignotant
  val angleMortDroit: Boolean,
  val puissanceKw: Double?,
  val consoInstantanee: Double?,
  val batteriePct: Double?,
  val tempBatterieC: Double?,
  val chauffageBatterie: Boolean, // voyant de préchauffage
  val moyenneKwh100: Double?,
  val distanceKm: Double,
  val energieKwh: Double,
  val dureeS: Double,
  val vent: VentRelatif?,
  val ventKmh: Double?,
  val temperature: Double?,
  val navigation: EtatNavigation,
  val heureArriveeMs: Double?,
  val teslaRecente: Boolean,
  val boitierRecent: Boolean,
  val zoneDanger: Boolean, // radar fixe à proximité : « Zone de danger », jamais sa position
)

class Conduite(var trajet: Trajet = Trajet()) {
  /** Puissance des 3 dernières secondes, pour la consommation instantanée affichée. */
  private val puissanceLissee = PuissanceLissee()
  var position: PositionGPS? = null
    private set
  var limite: LimiteRoute? = null
  var sourceLimite: SourceLimite? = null
  var meteo: Meteo? = null
  /** Radars fixes de vitesse (radarsFrance dans l'app ; vide par défaut pour les tests). */
  var radars: List<Radar> = emptyList()
  /** Numéro du radar dont la zone de danger est ouverte (null : aucune). */
  private var radarZone: Int? = null
  /** Vrai si la dernière position vient d'entrer dans une zone de danger (l'app joue alors son son). */
  var entreeZoneDanger = false
    private set

  // Tesla (Teslemetry ou démo)
  private var puissanceTesla: Double? = null
  private var regulateurTesla: Double? = null
  private var autopilotTesla: Boolean? = null
  private var tempBatterieTesla: Double? = null
  private var angleMortDemoGauche = false
  private var angleMortDemoDroit = false
  private var chauffageBatterie = false // BatteryHeaterOn n'est envoyé que quand il change : on garde la dernière valeur
  private var batterieTesla: Double? = null
  private var batterieTeslaLe = 0.0
  private var derniereTesla = Double.NEGATIVE_INFINITY
  var navigation = EtatNavigation()
    private set
  private var navigationRecueLe = 0.0

  // Boîtier Teslogic : dernières valeurs connues
  private val boitier = DonneesTeslogic()
  private var dernierBoitier = Double.NEGATIVE_INFINITY

  /** Depuis le dernier mouvement : true = mise en P ou voiture endormie, false = rapport connu et jamais P, null = inconnu. */
  private var parque: Boolean? = null
  /** Dernier rapport de boîte connu (boîtier, Teslemetry ; « P » aussi quand la voiture s'endort). */
  private var dernierRapport: String? = null
  /** Voiture en P : quelqu'un à bord, d'après son Bluetooth (null : pas encore demandé), et heure de cette réponse. */
  private var conducteurABord: Boolean? = null
  private var presenceLe = 0.0
  private var endormie = false // d'après Teslemetry

  fun boitierRecent(maintenant: Double): Boolean = maintenant - dernierBoitier < BOITIER_VALIDE_MS

  /** Position GPS reçue. Renvoie true si un nouveau trajet vient de commencer (l'ancien est terminé). */
  fun recevoirPosition(p: PositionGPS, maintenant: Double): Boolean {
    position = p
    entreeZoneDanger = false
    // Voiture garée et déplacement lent, ou boîtier hors de portée : c'est le conducteur sans sa voiture
    // (à pied, en RER… app restée ouverte), pas un trajet.
    val boitierPerdu = dernierBoitier.isFinite() && !boitierRecent(maintenant)
    val kmh = (p.vitesse ?: 0.0) * 3.6
    if (deplacementAPied(dernierRapport, kmh, boitierPerdu)) return false
    var nouveau = false
    val roule = kmh >= VITESSE_DEPART_KMH
    val arretFini = nouveauTrajetAuDepart(trajet.dernierMouvement, p.t, parque)
    if (roule) {
      // On roule : après un vrai arrêt (garé, voiture endormie, ou longue immobilité), c'est un nouveau trajet.
      if (arretFini) {
        trajet = Trajet()
        nouveau = true
      }
      parque = if (boitierRecent(maintenant) && boitier.rapport != null) false else null
    }
    // Après un vrai arrêt, les déplacements lents (sortie de place au pas) n'appartiennent plus à l'ancien trajet :
    // ils repoussaient sa fin, et le départ suivant n'était plus reconnu comme un nouveau trajet.
    if (roule || !arretFini) trajet.ajouterPosition(p)
    // radar devant, sur la route où l'on roule, et sur l'itinéraire de la Tesla s'il y en a un
    val zone = suivreZoneDanger(p.point, p.cap, limite, navigation.trace, radars, radarZone)
    radarZone = zone.radar
    entreeZoneDanger = zone.entree
    return nouveau
  }

  /** Rapport de boîte : la mise en P marque la fin probable du trajet. Renvoie true au moment où la voiture se gare. */
  private fun noterRapport(r: String): Boolean {
    dernierRapport = r
    if (r != "P") {
      conducteurABord = null
      endormie = false
    }
    if (r == "P") {
      val vientDeSeGarer = parque != true
      parque = true
      return vientDeSeGarer
    }
    if (parque != true) parque = false
    return false
  }

  /** Paquet du boîtier Teslogic. Renvoie true si la voiture vient de se garer. */
  fun recevoirBoitier(d: DonneesTeslogic, t: Double): Boolean {
    val gare = d.rapport?.let(::noterRapport) ?: false
    d.puissanceKw?.let { boitier.puissanceKw = it }
    d.vitesseKmh?.let { boitier.vitesseKmh = it }
    d.batteriePct?.let { boitier.batteriePct = it }
    d.tempBatterieC?.let { boitier.tempBatterieC = it }
    d.autopilotActif?.let { boitier.autopilotActif = it }
    d.angleMortGauche?.let { boitier.angleMortGauche = it }
    d.angleMortDroit?.let { boitier.angleMortDroit = it }
    d.regulateurKmh?.let { boitier.regulateurKmh = it }
    d.limiteKmh?.let { boitier.limiteKmh = it }
    d.rapport?.let { boitier.rapport = it }
    dernierBoitier = t
    d.puissanceKw?.let {
      trajet.ajouterPuissance(it, t)
      puissanceLissee.ajouter(it, t)
    }
    return gare
  }

  /** État de la voiture Teslemetry : endormie ou hors ligne = garée. Renvoie true si elle vient de se garer. */
  fun recevoirEtatVoiture(etat: String): Boolean {
    endormie = etat == "asleep"
    if (etat != "asleep" && etat != "offline") return false
    chauffageBatterie = false // voiture endormie : plus de chauffage
    return noterRapport("P")
  }

  /** Réponse de la voiture garée, par Bluetooth : y a-t-il quelqu'un à bord ? */
  fun recevoirPresence(aBord: Boolean, t: Double) {
    conducteurABord = aBord
    presenceLe = t
    if (aBord) endormie = false
  }

  /**
   * Voiture en veille : en P, et plus personne à bord, ou son Bluetooth ne répond plus (endormie, ou téléphone emporté),
   * ou endormie selon Teslemetry. Jamais pendant que le GPS voit la voiture rouler. L'écran du téléphone peut s'éteindre.
   */
  fun voitureEnVeille(maintenant: Double): Boolean {
    if (dernierRapport != "P") return false
    val p = position
    if (p != null && maintenant - p.t < POSITION_RECENTE_MS && (p.vitesse ?: 0.0) * 3.6 >= VITESSE_DEPART_KMH) return false
    return endormie || conducteurABord == false || (conducteurABord == true && maintenant - presenceLe > PRESENCE_VALIDE_MS)
  }

  data class SuiteTesla(val bascule: Bascule?, val gare: Boolean)

  /** Données Tesla. Renvoie la bascule automatique de l'écran de navigation, s'il y en a une. */
  fun recevoirTesla(m: MessageTesla, t: Double): SuiteTesla {
    val gare = m.donnees.rapport?.let(::noterRapport) ?: false
    m.donnees.puissanceKw?.let {
      puissanceTesla = it
      if (!boitierRecent(t)) { // le boîtier, bien plus précis, s'en charge
        trajet.ajouterPuissance(it, t)
        puissanceLissee.ajouter(it, t)
      }
    }
    m.donnees.regulateurKmh?.let { regulateurTesla = it.valeur }
    m.autopilotActif?.let { autopilotTesla = it }
    m.tempBatterieC?.let { tempBatterieTesla = it }
    m.angleMortGauche?.let { angleMortDemoGauche = it }
    m.angleMortDroit?.let { angleMortDemoDroit = it }
    m.donnees.chauffageBatterie?.let { chauffageBatterie = it }
    m.donnees.batteriePct?.let {
      batterieTesla = it
      batterieTeslaLe = t
    }
    val avait = navigation.active
    navigation = navigation.appliquer(m.navigation)
    if (m.navigation.minutesArrivee != null) navigationRecueLe = t
    derniereTesla = t
    return SuiteTesla(basculeAuto(avait, navigation.active), gare)
  }

  /** Itinéraire calculé par l'app vers la destination donnée par la voiture (Android seulement, voir Itineraire.kt). */
  fun recevoirItineraire(trace: List<Point>) {
    if (navigation.destinationPos != null) navigation = navigation.copy(trace = trace)
  }

  /** Tout ce que l'écran affiche à l'instant `maintenant`. */
  fun ecran(maintenant: Double, demo: Boolean = false): Ecran {
    val boitierOk = boitierRecent(maintenant)
    val b = if (boitierOk) boitier else DonneesTeslogic()
    // vitesse affichée par la voiture si le boîtier émet, sinon celle du GPS
    val vitesse = b.vitesseKmh ?: arrondiJS((position?.vitesse ?: 0.0) * 3.6)
    val teslaOk = maintenant - derniereTesla < TESLA_VALIDE_MS
    val limiteVoiture = b.limiteKmh?.valeur
    val puissance = b.puissanceKw ?: if (teslaOk) puissanceTesla else null
    val cap = position?.cap
    val vent = meteo?.let { m -> cap?.let { ventRelatif(m.ventVientDe, m.vitesseVent, it) } }
    // les minutes restantes arrivent au plus une fois par minute : on décompte le temps écoulé depuis
    val nav = navigation.copy(minutesArrivee = navigation.minutesArrivee?.let { max(0.0, it - (maintenant - navigationRecueLe) / 60000) })
    val regulateurBoitier = b.regulateurKmh
    return Ecran(
      vitesseKmh = vitesse,
      limiteKmh = limiteVoiture ?: limite?.limiteKmh,
      sourceLimite = if (limiteVoiture != null) SourceLimite.VOITURE else sourceLimite,
      nomRoute = listOfNotNull(limite?.ref, limite?.nom).joinToString(" · ").ifEmpty { null },
      regulateurKmh = if (regulateurBoitier != null) regulateurBoitier.valeur else if (teslaOk) regulateurTesla else null,
      autopilotActif = b.autopilotActif ?: (teslaOk && autopilotTesla == true),
      // boîtier muet : pas d'alerte (elle resterait figée)
      angleMortGauche = b.angleMortGauche ?: (demo && angleMortDemoGauche),
      angleMortDroit = b.angleMortDroit ?: (demo && angleMortDemoDroit),
      puissanceKw = puissance,
      // puissance moyennée sur 3 s : chiffre plus stable (la puissance affichée, elle, reste instantanée)
      consoInstantanee = puissance?.let { consoInstantanee(puissanceLissee.moyenne ?: it, vitesse) },
      batteriePct = b.batteriePct ?: if (maintenant - batterieTeslaLe < BATTERIE_VALIDE_MS) batterieTesla else null,
      tempBatterieC = b.tempBatterieC ?: if (demo) tempBatterieTesla else null,
      chauffageBatterie = chauffageBatterie,
      moyenneKwh100 = trajet.moyenneKwh100,
      distanceKm = trajet.distanceKm,
      energieKwh = trajet.energieKwh,
      dureeS = trajet.dureeS(maintenant),
      vent = vent,
      ventKmh = if (vent == null) null else meteo?.vitesseVent,
      temperature = meteo?.temperature,
      navigation = nav,
      heureArriveeMs = heureArrivee(navigationRecueLe, navigation.minutesArrivee),
      teslaRecente = teslaOk,
      boitierRecent = boitierOk,
      zoneDanger = radarZone != null,
    )
  }

  /** Résumé d'un trajet pour l'historique, à partir de son résumé précédent (null si rien à enregistrer). */
  fun resumePourHistorique(precedent: ResumeTrajet?, maintenant: Double, trajet: Trajet = this.trajet): ResumeTrajet? {
    val debut = trajet.debut ?: return null
    val fin = trajet.dernierMouvement ?: return null
    val e = ecran(maintenant)
    return resumeTrajet(precedent, MesuresTrajet(
      debut, fin, trajet.distanceKm, trajet.energieKwh, e.batteriePct, navigation.destinationNom, e.temperature,
      e.ventKmh, e.vent?.face, e.tempBatterieC))
  }

  companion object {
    /** Au-delà de 3 s sans paquet du boîtier (qui émet plusieurs fois par seconde), on revient aux autres sources. */
    const val BOITIER_VALIDE_MS = 3000.0
    const val TESLA_VALIDE_MS = 30000.0
    const val POSITION_RECENTE_MS = 30000.0
    const val PRESENCE_VALIDE_MS = 60000.0 // demandée toutes les 10 s
    const val BATTERIE_VALIDE_MS = 10 * 60000.0
  }
}
