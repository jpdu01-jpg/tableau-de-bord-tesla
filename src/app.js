// Point d'entrée : relie les sources de données, les calculs et l'affichage.
import { Trip, PuissanceLissee, instantKwhPer100, nouveauTrajetAuDepart, deplacementAPied, VITESSE_DEPART_KMH } from './lib/trip.js';
import { relativeWind } from './lib/wind.js';
import { startGps } from './sources/gps.js';
import { SpeedLimitService } from './sources/speedLimit.js';
import { MapboxLimitService, lireJeton, enregistrerJeton, lireCompteur } from './sources/mapboxLimit.js';
import { navigationActive, basculeAuto, heureArrivee } from './lib/navigation.js';
import { texteValeur } from './lib/teslaStream.js';
import { WeatherService } from './sources/weather.js';
import { TeslaNonConnectee } from './sources/tesla.js';
import { Teslogic, bluetoothDisponible } from './sources/teslogic.js';
import { lireJetonTeslemetry, enregistrerJetonTeslemetry, lireRelaisTeslemetry, enregistrerRelaisTeslemetry, vehiculesTeslemetry, configTeslemetry, testerFluxTeslemetry, TeslaTeslemetry } from './sources/teslemetry.js';
import { resumerConfigTeslemetry } from './lib/teslemetry.js';
import { TeslaBluetooth, lireVin, enregistrerVin } from './sources/teslaBluetooth.js';
import { Simulation } from './sources/simulation.js';
import { resumeTrajet, majHistorique, historiqueCsv, texteDate, texteHeure } from './lib/historique.js';
import { fusionnerHistoriques, retirerSupprimes } from './lib/sauvegarde.js';
import { sauvegardeConfiguree, derniereSauvegarde, lireAdresseSauvegarde, enregistrerAdresseSauvegarde, enregistrerMotDePasseSauvegarde, envoyerHistorique, recupererHistorique, recupererSupprimes, noterDejaSauvegardes } from './sources/sauvegarde.js';
import { construire, afficher, afficherModeNavigation, afficherHistorique } from './ui.js';
import { suivreZoneDanger } from './lib/radars.js';
import { stationsProches } from './lib/stations.js';
import { deciderPrechauffage, texteRefus } from './lib/prechauffage.js';
import { debloquerSon, sonZoneDanger } from './son.js';

const params = new URLSearchParams(location.search);
const $ = (id) => document.getElementById(id);
localStorage.removeItem('myteslamate-jeton'); // abonnement MyTeslaMate résilié : on efface l'ancienne clé

let mode = null; // 'reel' | 'demo'
let trip = null;
const puissanceLissee = new PuissanceLissee(); // pour la consommation instantanée moyennée sur 3 s
let arreter = () => {};
let verrouEcran = null;
const limites = new SpeedLimitService(); // OpenStreetMap : secours
let mapbox = new MapboxLimitService(); // Mapbox : source principale si une clé est enregistrée
const meteo = new WeatherService();
let tesla = new TeslaNonConnectee();
// Adresse ?bluetooth=1 : la voiture est lue par son propre Bluetooth, sans Teslemetry ni boîtier Teslogic
const bluetooth = params.has('bluetooth') ? new TeslaBluetooth(() => planifierAffichage()) : null;
const teslogic = new Teslogic(); // boîtier branché sur la voiture (Bluetooth) : prioritaire quand il émet
// Radars fixes de vitesse (outils/radars.py) : seulement pour afficher « Zone de danger », jamais leur position
let radars = [];
fetch('data/radars.json').then((r) => r.json()).then((liste) => { radars = liste; }).catch(() => {});
// Stations rapides (outils/bornes.py) : Superchargeurs Tesla et Electra affichés sur la carte
let bornes = [];
fetch('data/bornes.json').then((r) => r.json()).then((liste) => { bornes = liste; }).catch(() => {});

// Dernières valeurs reçues
const etat = {
  fix: null, // dernière position GPS
  limite: null,
  sourceLimite: null, // 'Mapbox' | 'OSM'
  meteo: null,
  powerKw: null,
  cruiseKmh: null,
  batteryPct: null, // niveau de batterie (%), envoyé par la Tesla au plus une fois par minute
  batteryT: 0,
  derniereTesla: 0,
  recuLe: 0, // heure de réception (horloge du téléphone) de la dernière position
  nav: {}, // navigation de la Tesla : destinationNom, destinationPos, trace, minutesArrivee, kmArrivee, retardTraficMin, batterieArriveePct
  navRecueLe: 0, // heure de réception des minutes restantes (pour l'heure d'arrivée)
  batteryTempC: null, // température des cellules les plus froides (mode démo ; en réel : boîtier Teslogic)
  can: {}, // dernières valeurs du boîtier Teslogic : powerKw, speedKmh, batteryPct, cruiseKmh, limitKmh, batteryTempC
  canT: 0,
  // Depuis le dernier mouvement : true = mise en P ou voiture endormie, false = rapport connu et jamais P, null = inconnu.
  // Sert à décider, au redémarrage, si c'est un nouveau trajet (fin automatique des trajets).
  parque: null,
  dernierRapport: null, // dernier rapport de boîte connu (boîtier, Teslemetry ; 'P' aussi voiture endormie)
  radarZone: null, // numéro du radar dont la zone de danger est ouverte (null : aucune)
  // Préchauffage batterie avant une borne non Tesla : destinations déjà traitées, dernier message, prochain essai
  prechauffage: { faites: new Set(), cle: null, message: null, essaiApres: 0, enCours: false },
};

// Le boîtier Teslogic émet plusieurs fois par seconde : au-delà de 3 s sans rien, on revient aux autres sources.
const canRecente = () => mode === 'reel' && Date.now() - etat.canT < 3000;
let modeNavigation = false;

const CHAMPS_NAV = ['destinationNom', 'destinationPos', 'trace', 'minutesArrivee', 'kmArrivee', 'retardTraficMin', 'batterieArriveePct'];

const cleTrajet = () => (mode === 'demo' ? 'trajet-demo' : 'trajet');

// ---------- Réception des données ----------
function surPosition(p) {
  etat.fix = p;
  etat.recuLe = Date.now();
  // Voiture garée et déplacement lent, ou boîtier hors de portée : c'est le conducteur sans sa voiture
  // (à pied, en RER… app restée ouverte), pas un trajet.
  const boitierPerdu = mode === 'reel' && etat.canT > 0 && !canRecente();
  if (deplacementAPied(etat.dernierRapport, p.speed * 3.6, boitierPerdu)) return planifierAffichage();
  const roule = (p.speed ?? 0) * 3.6 >= VITESSE_DEPART_KMH;
  const arretFini = nouveauTrajetAuDepart(trip.dernierMouvement, p.t, etat.parque);
  if (roule) {
    // On roule : après un vrai arrêt (garé, voiture endormie, ou longue immobilité), c'est un nouveau trajet.
    if (arretFini) commencerNouveauTrajet();
    etat.parque = canRecente() && etat.can.rapport ? false : null;
  }
  // Après un vrai arrêt, les déplacements lents (sortie de place au pas) n'appartiennent plus à l'ancien trajet :
  // ils repoussaient sa fin, et le départ suivant n'était plus reconnu comme un nouveau trajet.
  if (roule || !arretFini) trip.addPosition(p);
  choisirLimite(p);
  // radar devant, sur la route où l'on roule, et sur l'itinéraire de la Tesla s'il y en a un
  const zone = suivreZoneDanger({ position: p, cap: p.heading, route: etat.limite, trace: etat.nav.trace }, radars, etat.radarZone);
  etat.radarZone = zone.radar;
  if (zone.entree) sonZoneDanger(); // son distinct des bips de la voiture, une fois à l'entrée
  etat.meteo = meteo.update(p);
  bluetooth?.position(p); // itinéraire à calculer
  if ('vitesseGpsKmh' in tesla) tesla.vitesseGpsKmh = p.speed * 3.6; // sert à deviner l'unité du régulateur
  if (simulation) simulation.ventDeFaceMs = ventRelatif()?.face / 3.6 || 0; // la vraie météo influence la conso simulée
  planifierAffichage();
}

// Mapbox si disponible ; OpenStreetMap si pas de clé, quota atteint, clé refusée ou Mapbox injoignable.
function choisirLimite(p) {
  if (mapbox.disponible) {
    const r = mapbox.update(p);
    if (r || mapbox.etat !== 'erreur') {
      etat.limite = r;
      etat.sourceLimite = 'Mapbox';
      return;
    }
  }
  etat.limite = limites.update(p, p.heading);
  etat.sourceLimite = 'OSM';
}

// Rapport de boîte (boîtier, ou simulation) : la mise en P marque la fin probable du trajet.
function noterRapport(r) {
  etat.dernierRapport = r;
  if (r === 'P') {
    if (etat.parque !== true) sauvegarderEnLigne(); // le trajet est fini : copie en ligne sans attendre
    etat.parque = true;
  } else if (etat.parque !== true) etat.parque = false;
}

function surTeslogic(d) {
  if (d.rapport) noterRapport(d.rapport);
  Object.assign(etat.can, d);
  etat.canT = d.t;
  if (d.powerKw != null) {
    trip.addPower(d.powerKw, d.t);
    puissanceLissee.ajouter(d.powerKw, d.t);
  }
  planifierAffichage();
}

function connecterTeslogic(choisir = false) {
  teslogic.connecter(surTeslogic, choisir).catch((e) => {
    if (e.name !== 'NotFoundError') alert(`Boîtier Teslogic : ${e.message}`); // NotFoundError = fenêtre fermée
  });
}

function surTesla(d) {
  if ('etatVoiture' in d) {
    // Teslemetry : voiture endormie ou hors ligne = garée (le trajet est fini)
    if (['asleep', 'offline'].includes(d.etatVoiture)) {
      noterRapport('P');
      etat.chauffageBatterie = false; // voiture endormie : plus de chauffage
    }
    return;
  }
  if (d.rapport) noterRapport(d.rapport); // mode démo
  if (d.powerKw != null) {
    etat.powerKw = d.powerKw;
    if (!canRecente()) { // le boîtier, bien plus précis, s'en charge
      trip.addPower(d.powerKw, d.t);
      puissanceLissee.ajouter(d.powerKw, d.t);
    }
  }
  if ('cruiseKmh' in d) etat.cruiseKmh = d.cruiseKmh;
  if ('batteryTempC' in d) etat.batteryTempC = d.batteryTempC; // mode démo seulement
  if ('chauffageBatterie' in d) etat.chauffageBatterie = d.chauffageBatterie; // envoyé seulement quand il change
  if ('autopilotActif' in d) etat.autopilotActif = d.autopilotActif; // mode démo seulement (en réel : boîtier Teslogic)
  if ('angleMortGauche' in d) etat.angleMortGauche = d.angleMortGauche; // mode démo seulement (en réel : boîtier)
  if ('angleMortDroit' in d) etat.angleMortDroit = d.angleMortDroit;
  if (d.batteryPct != null) {
    etat.batteryPct = d.batteryPct;
    etat.batteryT = d.t;
  }
  const avaitDestination = navigationActive(etat.nav);
  for (const c of CHAMPS_NAV) if (c in d) etat.nav[c] = d[c];
  if ('minutesArrivee' in d) etat.navRecueLe = d.t;
  if (!bluetooth && ('minutesArrivee' in d || 'destinationPos' in d)) verifierPrechauffage(d.t);
  const bascule = basculeAuto(avaitDestination, navigationActive(etat.nav));
  if (bascule) changerModeNavigation(bascule === 'ouvrir');
  etat.derniereTesla = d.t;
  planifierAffichage();
}

// Préchauffage de la batterie : la voiture le fait seule vers un Superchargeur, pas vers Electra, Ionity…
// Quand le prochain arrêt est une borne non Tesla et que l'arrivée approche, on le demande, une fois par borne.
function verifierPrechauffage(t) {
  const pc = etat.prechauffage;
  const nav = etat.nav;
  const decision = navigationActive(nav) ? deciderPrechauffage({
    destinationPos: nav.destinationPos, destinationNom: nav.destinationNom,
    minutesArrivee: nav.minutesArrivee, temperatureC: etat.meteo?.temperature,
  }, bornes, pc.faites) : null;
  if (!decision) {
    pc.cle = null;
    return;
  }
  if (decision.cle !== pc.cle) [pc.cle, pc.message] = [decision.cle, null];
  if (decision.action === 'attendre') pc.message = `Préchauffage ${decision.borne.nom} dans ${Math.round(decision.dansMin)} min`;
  if (decision.action !== 'demarrer' || pc.enCours || t < pc.essaiApres) return;
  if (!tesla.prechauffer) { // mode démo : pas de commande envoyée
    pc.faites.add(decision.cle);
    pc.message = `Préchauffage ${decision.borne.nom} lancé (démo)`;
    return;
  }
  pc.enCours = true;
  pc.message = `Préchauffage ${decision.borne.nom} : envoi…`;
  tesla.prechauffer().then((r) => {
    pc.enCours = false;
    if (r.ok || !r.reseau) pc.faites.add(decision.cle); // refus de la voiture : on ne réessaie pas
    else pc.essaiApres = Date.now() + 60000; // réseau : nouvel essai dans 1 min
    pc.message = r.ok ? `Préchauffage ${decision.borne.nom} lancé` : `Préchauffage impossible : ${texteRefus(r.raison)}`;
    planifierAffichage();
  });
}

// Écran partagé carte + compteurs. Toucher l'écran bascule ; une destination saisie dans la Tesla l'ouvre.
function changerModeNavigation(ouvert) {
  modeNavigation = ouvert;
  afficherModeNavigation(ouvert, lireJeton(), etat.fix);
  planifierAffichage();
}

// ---------- Affichage (au plus une fois par image) ----------
let affichagePrevu = false;
function planifierAffichage() {
  if (affichagePrevu) return;
  affichagePrevu = true;
  requestAnimationFrame(() => {
    affichagePrevu = false;
    afficher(calculerEcran());
  });
}

function calculerEcran() {
  const p = etat.fix;
  const can = canRecente() ? etat.can : {};
  // vitesse affichée par la voiture si le boîtier émet, sinon celle du GPS
  const speedKmh = can.speedKmh ?? (p ? Math.round(p.speed * 3.6) : 0);
  const m = etat.meteo;
  const vent = ventRelatif();

  const maintenant = p?.t ?? Date.now();
  // Les données Tesla sont datées avec l'horloge du téléphone (sauf en démo, horloge simulée). On ne peut pas
  // utiliser l'heure du dernier point GPS : à l'arrêt, il n'y en a plus, et une donnée ancienne paraissait récente.
  const horlogeTesla = tesla.etat === 'simulation' ? maintenant : Date.now();
  const teslaRecente = horlogeTesla - etat.derniereTesla < 30000;
  const limiteVoiture = can.limitKmh != null;
  const powerKw = can.powerKw ?? (teslaRecente ? etat.powerKw : null);
  return {
    speedKmh,
    limitKmh: limiteVoiture ? can.limitKmh : etat.limite?.limit ?? null,
    // Mapbox (ou OSM) reste interrogé pour le nom de la rue, même quand la limitation vient de la voiture
    roadRef: etat.limite?.ref,
    roadName: etat.limite?.name,
    cruiseKmh: 'cruiseKmh' in can ? can.cruiseKmh : teslaRecente ? etat.cruiseKmh : null,
    autopilotActif: can.autopilotActif ?? (teslaRecente && etat.autopilotActif === true),
    powerKw,
    // puissance moyennée sur 3 s : chiffre plus stable (la puissance affichée, elle, reste instantanée)
    instantKwh100: powerKw == null ? null : instantKwhPer100(puissanceLissee.moyenne ?? powerKw, speedKmh),
    batteryPct: can.batteryPct ?? (horlogeTesla - etat.batteryT < 10 * 60000 ? etat.batteryPct : null), // masqué si plus vieux que 10 min
    batteryTempC: can.batteryTempC ?? (mode === 'reel' ? null : etat.batteryTempC),
    chauffageBatterie: etat.chauffageBatterie === true,
    // Alerte d'angle mort : seulement si le boîtier émet encore (une alerte figée resterait allumée)
    angleMortGauche: mode === 'reel' ? canRecente() && can.angleMortGauche === true : etat.angleMortGauche === true,
    angleMortDroit: mode === 'reel' ? canRecente() && can.angleMortDroit === true : etat.angleMortDroit === true,
    moyenneKwh100: trip.moyenneKwhPer100,
    distanceKm: trip.distanceKm,
    energieKwh: trip.energieKwh,
    dureeS: trip.dureeS(maintenant),
    vent,
    temperature: m?.temperature ?? null,
    zoneDanger: etat.radarZone != null,
    sourceLimite: limiteVoiture ? 'Voiture' : etat.sourceLimite,
    diagTesla: diagnosticVisible ? { etat: tesla.etat, ...tesla.diag } : null,
    diagTeslogic: diagnosticVisible && mode === 'reel' ? { etat: teslogic.etat, ...teslogic.diag } : null,
    navigation: {
      ...etat.nav,
      active: navigationActive(etat.nav),
      // les minutes restantes arrivent au plus une fois par minute : on décompte le temps écoulé depuis
      minutesArrivee: etat.nav.minutesArrivee == null ? null : Math.max(0, etat.nav.minutesArrivee - (maintenant - etat.navRecueLe) / 60000),
      heureArrivee: heureArrivee(etat.navRecueLe, etat.nav.minutesArrivee),
      prechauffage: etat.prechauffage.cle ? etat.prechauffage.message : null,
    },
    carte: { position: p, cap: p?.heading, vitesseKmh: speedKmh, trace: etat.nav.trace, destinationPos: etat.nav.destinationPos,
      stations: stationsProches(bornes, p) },
    // liaison Bluetooth directe : message et bouton tant que la voiture n'est pas connectée
    bluetooth: bluetooth && bluetooth.etat !== 'connectee' ? { message: bluetooth.message, bouton: { cle: 'Ajouter la clé', eteinte: 'Connecter' }[bluetooth.etat] ?? null } : null,
    statuts: {
      'st-gps': Date.now() - etat.recuLe < 10000 ? 'ok' : 'attente',
      'st-osm': etat.sourceLimite === 'Mapbox' ? (mapbox.etat === 'refuse' ? 'erreur' : mapbox.etat) : limites.etat,
      'st-meteo': meteo.etat,
      'st-tesla': tesla.etat === 'simulation' ? 'simulation' : teslaRecente ? 'ok' : bluetooth && bluetooth.etat !== 'erreur' ? 'attente' : 'erreur',
      'st-can': mode === 'demo' ? 'simulation' : canRecente() ? 'ok' : teslogic.etat === 'connexion' ? 'attente' : teslogic.etat === 'deconnecte' ? '' : 'erreur',
    },
  };
}

function ventRelatif() {
  const m = etat.meteo, p = etat.fix;
  if (!m || p?.heading == null) return null;
  return { ...relativeWind(m.ventVientDe, m.vitesseVent, p.heading), vitesse: m.vitesseVent };
}

// ---------- Démarrage / arrêt ----------
let simulation = null;

async function demarrer(nouveauMode, reprendre) {
  debloquerSon(); // au toucher de « Démarrer » : le navigateur n'autorise le son qu'après un geste
  mode = nouveauMode;
  etat.radarZone = null;
  etat.nav = {};
  changerModeNavigation(false);
  const sauvegarde = reprendre ? JSON.parse(localStorage.getItem(cleTrajet()) || 'null') : null;
  trip = new Trip(sauvegarde);
  $('accueil').hidden = true;
  await garderEcranAllume();

  if (mode === 'demo') {
    const sim = new Simulation(Number(params.get('vitesse')) || 1);
    simulation = sim;
    tesla = bluetooth ?? sim;
    if (bluetooth) {
      bluetooth.start(surTesla);
      bluetooth.demarrerDemo();
      sim.start(surPosition, (m) => bluetooth.simuler(m));
    } else sim.start(surPosition, surTesla);
    arreter = () => {
      sim.stop();
      bluetooth?.stop();
    };
  } else {
    simulation = null;
    tesla = bluetooth ?? (lireJetonTeslemetry() ? new TeslaTeslemetry() : new TeslaNonConnectee()); // données de la voiture : Teslemetry
    tesla.start(surTesla);
    lancerGps();
    arreter = () => {
      stopGps();
      stopGps = () => {};
      tesla.stop();
      teslogic.stop();
    };
  }
  planifierAffichage();
}

function quitter() {
  arreter();
  sauvegarder();
  verrouEcran?.release();
  $('accueil').hidden = false;
  preparerAccueil();
  sauvegarderEnLigne(); // fin du trajet : copie dans la sauvegarde Cloudflare
}

function sauvegarder() {
  if (!trip) return;
  localStorage.setItem(cleTrajet(), JSON.stringify(trip));
  if ($('accueil').hidden) enregistrerHistorique(); // seulement pendant un trajet
}

// ---------- Historique des trajets (un résumé par trajet, mis à jour toutes les 10 s) ----------
// Les trajets de démonstration ont leur propre historique, pour ne pas fausser le vrai.
const cleHistorique = () => (mode === 'demo' ? 'historique-demo' : 'historique');
const lireHistorique = () => JSON.parse(localStorage.getItem(cleHistorique()) || '[]');

let dernierMouvementEnregistre = null;
function enregistrerHistorique() {
  // Résumé mis à jour seulement quand on a roulé depuis la dernière fois : à l'arrêt (garé, en recharge), l'heure
  // d'arrivée et la batterie du trajet ne bougent plus.
  if (trip.debut == null || trip.dernierMouvement == null || trip.dernierMouvement === dernierMouvementEnregistre) return;
  dernierMouvementEnregistre = trip.dernierMouvement;
  const e = calculerEcran();
  const liste = lireHistorique();
  const resume = resumeTrajet(liste.find((r) => r.debut === trip.debut), {
    debut: trip.debut,
    maintenant: trip.dernierMouvement, // fin du trajet = dernier mouvement
    distanceKm: trip.distanceKm,
    energieKwh: trip.energieKwh,
    batteriePct: e.batteryPct,
    destination: etat.nav.destinationNom ?? null,
    temperature: e.temperature,
    ventKmh: e.vent?.vitesse ?? null,
    ventFaceKmh: e.vent?.face ?? null,
    temperatureBatterie: e.batteryTempC,
  });
  const nouvelle = majHistorique(liste, resume);
  if (nouvelle !== liste) localStorage.setItem(cleHistorique(), JSON.stringify(nouvelle));
}

// ---------- Sauvegarde en ligne (Worker Cloudflare) : seulement l'historique réel, jamais celui de la démo ----------
let erreurSauvegarde = null;
const lireHistoriqueReel = () => JSON.parse(localStorage.getItem('historique') || '[]');

function afficherInfoSauvegarde(texte) {
  const derniere = derniereSauvegarde();
  $('info-sauvegarde').textContent = texte
    ?? (!sauvegardeConfiguree() ? 'Sauvegarde en ligne non configurée (Réglages) : l\'historique est seulement sur ce téléphone.'
      : erreurSauvegarde ? `Sauvegarde en échec : ${erreurSauvegarde}`
      : derniere ? `Dernière sauvegarde en ligne : ${texteDate(derniere)} à ${texteHeure(derniere)}` : 'Sauvegarde en ligne configurée.');
  $('btn-sauvegarder').disabled = $('btn-recuperer').disabled = !sauvegardeConfiguree();
}

async function sauvegarderEnLigne(manuel = false) {
  if (!sauvegardeConfiguree()) return afficherInfoSauvegarde();
  try {
    const n = await envoyerHistorique(lireHistoriqueReel());
    erreurSauvegarde = null;
    afficherInfoSauvegarde(manuel ? `Sauvegarde réussie : ${n} trajet${n > 1 ? 's' : ''} envoyé${n > 1 ? 's' : ''}.` : undefined);
  } catch (e) {
    erreurSauvegarde = e.message; // nouvel essai au prochain trajet ou à la prochaine ouverture
    afficherInfoSauvegarde();
  }
}

async function recupererSauvegarde() {
  try {
    const [distant, supprimes] = await Promise.all([recupererHistorique(), recupererSupprimes()]);
    noterDejaSauvegardes(distant); // inutile de les renvoyer
    const avant = retirerSupprimes(lireHistoriqueReel(), supprimes); // trajets supprimés depuis la page historique
    const fusion = fusionnerHistoriques(avant, distant);
    localStorage.setItem('historique', JSON.stringify(fusion));
    preparerAccueil();
    await sauvegarderEnLigne(); // envoie les trajets du téléphone absents de la sauvegarde
    afficherInfoSauvegarde(`Récupéré : ${distant.length} trajet${distant.length > 1 ? 's' : ''} dans la sauvegarde, ${fusion.length - avant.length} ajouté${fusion.length - avant.length > 1 ? 's' : ''} ici.`);
  } catch (e) {
    afficherInfoSauvegarde(`Récupération impossible : ${e.message}`);
  }
}

// Fichier CSV (lisible par Excel / Numbers). Sur iPhone : feuille de partage (Fichiers, Mail…), sinon téléchargement.
async function exporterHistorique() {
  const nom = `trajets-${new Date().toISOString().slice(0, 10)}.csv`;
  const fichier = new File(['\ufeff' + historiqueCsv(lireHistorique())], nom, { type: 'text/csv' }); // \ufeff : accents lus par Excel
  if (navigator.canShare?.({ files: [fichier] })) {
    try {
      await navigator.share({ files: [fichier], title: 'Historique des trajets' });
    } catch { /* partage annulé */ }
    return;
  }
  const lien = Object.assign(document.createElement('a'), { href: URL.createObjectURL(fichier), download: nom });
  lien.click();
  setTimeout(() => URL.revokeObjectURL(lien.href), 10000);
}

// ---------- GPS du téléphone ----------
// Sur iPhone, le suivi GPS d'une page web s'arrête parfois après un passage en arrière-plan (téléphone verrouillé,
// autre app) et ne reprend pas : la vitesse et la puissance du boîtier continuent de s'afficher, mais la distance
// n'avance plus et le trajet n'est pas enregistré. On relance donc le suivi au retour au premier plan, et quand
// aucune position n'arrive pendant 20 s.
const GPS_SILENCE_MS = 20000;
let stopGps = () => {};
let gpsLanceLe = 0;
function lancerGps() {
  stopGps();
  gpsLanceLe = Date.now();
  stopGps = startGps(surPosition, (err) => {
    $('message').textContent = err.message;
  });
}
const gpsActif = () => mode === 'reel' && $('accueil').hidden && document.visibilityState === 'visible';
setInterval(() => {
  if (gpsActif() && Date.now() - Math.max(etat.recuLe, gpsLanceLe) > GPS_SILENCE_MS) lancerGps();
}, 5000);
document.addEventListener('visibilitychange', () => {
  if (gpsActif()) lancerGps();
});

// Empêche l'écran du téléphone de se mettre en veille pendant le trajet.
async function garderEcranAllume() {
  try {
    verrouEcran = await navigator.wakeLock?.request('screen');
  } catch {
    /* non supporté : l'utilisateur devra régler la mise en veille automatique */
  }
}
document.addEventListener('visibilitychange', () => {
  if (document.visibilityState === 'visible' && mode && $('accueil').hidden) garderEcranAllume();
});

function preparerAccueil() {
  if (bluetooth) $('info-vin').textContent = lireVin() ? `VIN enregistré : …${lireVin().slice(-4)}` : 'Aucun VIN. Sur l\'écran de la voiture : Contrôles → Logiciel.';
  $('btn-reprendre').hidden = !localStorage.getItem('trajet');
  afficherHistorique(lireHistorique(), mode === 'demo');
  afficherInfoSauvegarde();
  $('adresse-sauvegarde').value = lireAdresseSauvegarde();
  const compteur = lireCompteur();
  const ceMois = compteur?.mois === new Date().toISOString().slice(0, 7) ? compteur.n : 0;
  $('info-mapbox').textContent = lireJeton()
    ? `Clé enregistrée · ${ceMois.toLocaleString('fr-FR')} requêtes ce mois-ci (gratuit jusqu'à 100 000)`
    : 'Aucune clé : les limitations viennent d\'OpenStreetMap (moins fiable).';
  $('info-teslemetry').textContent = lireJetonTeslemetry()
    ? `Jeton enregistré : données de la voiture via Teslemetry. ${lireRelaisTeslemetry() ? 'Relais enregistré.' : 'Relais à enregistrer (voir relais/LISEZMOI.md).'}`
    : 'Aucun jeton. À créer dans la console Teslemetry (Applications and API → Access Tokens).';
  $('relais-teslemetry').value = lireRelaisTeslemetry(); // pas un secret : affiché pour vérification
  $('btn-test-teslemetry').disabled = !lireJetonTeslemetry();
}

// Test Teslemetry : véhicules, configuration de streaming, puis 15 s d'écoute du flux (tout est gratuit).
async function testerTeslemetry() {
  const sortie = $('resultat-test');
  const ecrire = (ligne) => { sortie.hidden = false; sortie.textContent += ligne + '\n'; };
  sortie.textContent = '';
  $('btn-test-teslemetry').disabled = true;
  try {
    ecrire('Liste des véhicules…');
    const vehicules = await vehiculesTeslemetry();
    if (!vehicules.length) return ecrire('Aucun véhicule sur ce compte Teslemetry.');
    vehicules.forEach((v) => ecrire(`• ${v.nom} — VIN …${v.vin.slice(-4)} — abonnement ${v.plan ?? 'aucun'}`));
    const v = vehicules[0];
    try {
      const c = resumerConfigTeslemetry(await configTeslemetry(v.vin));
      if (!c) ecrire('\nStreaming : aucun champ configuré dans la console Teslemetry.');
      else {
        ecrire(`\nStreaming : ${c.nbChamps} champs configurés${c.allocationPct != null ? ` (${Math.round(c.allocationPct)} % de l'allocation)` : ''}`);
        ecrire(c.manquants.length ? `Champs à ajouter dans la console : ${c.manquants.join(', ')}` : 'Tous les champs du tableau de bord sont configurés ✓');
      }
    } catch (e) {
      ecrire(`\nConfiguration de streaming illisible : ${e.message}`);
    }
    ecrire('\nÉcoute du flux pendant 15 secondes…');
    const r = await testerFluxTeslemetry(v.vin);
    if (!r.ouvert) {
      ecrire('Flux impossible à ouvrir depuis ce navigateur.');
      return ecrire(lireRelaisTeslemetry() ? 'Vérifie l\'adresse du relais et que le Worker est bien déployé.' : 'Enregistre l\'adresse du relais Cloudflare (Teslemetry bloque les pages web).');
    }
    ecrire(`Flux ouvert ✓ · ${r.mises} mise(s) à jour${r.etat ? ` · voiture ${r.etat}` : ''}`);
    const noms = Object.keys(r.champs).sort();
    noms.forEach((n) => ecrire(`  ${n} = ${texteValeur(r.champs[n])}`));
    if (!noms.length) ecrire('Aucune valeur reçue : normal si la voiture dort ou ne roule pas.');
  } catch (e) {
    ecrire(`Échec : ${e.message}`);
  } finally {
    $('btn-test-teslemetry').disabled = !lireJetonTeslemetry();
  }
}

// ---------- Boutons ----------
// En réel, le toucher sur « Démarrer » sert aussi à choisir le boîtier Teslogic (le navigateur l'exige).
const demarrerReel = (reprendre) => {
  if (bluetooth) {
    $('message').textContent = !bluetoothDisponible() ? 'Bluetooth indisponible : sur iPhone, ouvre cette page dans un onglet Safari avec l\'extension beacio activée.'
      : !lireVin() ? 'Enregistre d\'abord le VIN de la voiture (Réglages).' : '';
    if ($('message').textContent) return;
    bluetooth.connecter(); // tout de suite : la fenêtre de choix doit s'ouvrir pendant le toucher
    demarrer('reel', reprendre);
    return;
  }
  if (bluetoothDisponible() && teslogic.etat !== 'ok') connecterTeslogic();
  demarrer('reel', reprendre);
};
$('btn-demarrer').onclick = () => demarrerReel(false);
$('btn-reprendre').onclick = () => demarrerReel(true);
$('btn-demo').onclick = () => demarrer('demo', false);
$('btn-quitter').onclick = quitter;
// Toucher la pastille « Tesla » affiche ce qui se passe sur le flux (pour comprendre une absence de données).
let diagnosticVisible = false;
$('st-tesla').addEventListener('click', (ev) => {
  ev.stopPropagation(); // ne pas basculer la carte
  diagnosticVisible = !diagnosticVisible;
  planifierAffichage();
});
// Pastille « Voiture » (boîtier Teslogic) : connecte le boîtier s'il ne l'est pas, sinon affiche le diagnostic.
$('st-can').addEventListener('click', (ev) => {
  ev.stopPropagation();
  if (mode !== 'reel') return;
  if (!bluetoothDisponible()) return alert('Bluetooth indisponible : sur iPhone, ouvre l\'app dans un onglet Safari avec l\'extension beacio activée (pas depuis l\'écran d\'accueil).');
  if (teslogic.etat === 'ok') diagnosticVisible = !diagnosticVisible;
  else connecterTeslogic(teslogic.etat === 'erreur'); // échec avec le boîtier mémorisé : on le fait choisir
  planifierAffichage();
});
if (bluetooth) {
  $('st-can').hidden = true; // pas de boîtier Teslogic ici
  $('reglage-vin').hidden = false;
  $('sous-titre').textContent = 'Tesla Model Y · Bluetooth seul';
  $('btn-bluetooth').onclick = () => (bluetooth.etat === 'cle' ? bluetooth.ajouterCle() : bluetooth.connecter());
  $('btn-vin').onclick = () => {
    const ok = enregistrerVin($('vin').value);
    preparerAccueil();
    if (ok) $('vin').value = '';
    else $('info-vin').textContent = 'Un VIN a 17 lettres et chiffres, sans I, O ni Q.';
  };
}
$('cockpit').addEventListener('click', (ev) => {
  if (!ev.target.closest('button, a')) changerModeNavigation(!modeNavigation);
});
$('btn-test-teslemetry').onclick = testerTeslemetry;
$('btn-relais-teslemetry').onclick = () => {
  enregistrerRelaisTeslemetry($('relais-teslemetry').value);
  preparerAccueil();
};
$('btn-jeton-teslemetry').onclick = () => {
  enregistrerJetonTeslemetry($('jeton-teslemetry').value);
  $('jeton-teslemetry').value = '';
  preparerAccueil();
};
$('btn-jeton').onclick = () => {
  enregistrerJeton($('jeton-mapbox').value);
  $('jeton-mapbox').value = '';
  mapbox = new MapboxLimitService(); // repart de zéro avec la nouvelle clé
  preparerAccueil();
};
$('btn-export-historique').onclick = exporterHistorique;
$('btn-sauvegarder').onclick = () => sauvegarderEnLigne(true);
$('btn-recuperer').onclick = recupererSauvegarde;
$('btn-reglages-sauvegarde').onclick = () => {
  enregistrerAdresseSauvegarde($('adresse-sauvegarde').value);
  if ($('mdp-sauvegarde').value) enregistrerMotDePasseSauvegarde($('mdp-sauvegarde').value);
  else if (!$('adresse-sauvegarde').value) enregistrerMotDePasseSauvegarde(''); // tout vide : sauvegarde désactivée
  $('mdp-sauvegarde').value = '';
  erreurSauvegarde = null;
  preparerAccueil();
  sauvegarderEnLigne(true);
};
$('btn-effacer-historique').onclick = () => {
  if (!confirm('Effacer l\'historique des trajets de ce téléphone ? (pense à l\'exporter avant ; la sauvegarde en ligne est conservée)')) return;
  localStorage.removeItem(cleHistorique());
  preparerAccueil();
};
$('btn-nouveau').onclick = () => {
  if (!confirm('Remettre le trajet à zéro ?')) return;
  commencerNouveauTrajet();
};

// Le trajet en cours est déjà dans l'historique (résumé à jour au dernier mouvement) : on en ouvre un nouveau.
function commencerNouveauTrajet() {
  sauvegarder();
  trip = new Trip();
  etat.parque = null;
  sauvegarder();
  sauvegarderEnLigne();
  planifierAffichage();
}

setInterval(sauvegarder, 10000); // le trajet survit à un rechargement ou une fermeture de l'app
setInterval(() => { if (mode === 'reel' && $('accueil').hidden) sauvegarderEnLigne(); }, 5 * 60000); // en route
setInterval(planifierAffichage, 1000); // horloge et durée, même sans nouvelle position

construire();
preparerAccueil();
sauvegarderEnLigne(); // envoie ce qui n'a pas pu l'être (réseau absent en fin de trajet)
if (params.has('demo')) demarrer('demo', false);

if ('serviceWorker' in navigator) navigator.serviceWorker.register('sw.js');
