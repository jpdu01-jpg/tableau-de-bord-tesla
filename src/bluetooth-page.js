// Page d'essai bluetooth/ : destination et données lues par le Bluetooth de la voiture, itinéraire calculé par Mapbox.
// Relie les sources, les calculs et l'affichage ; séparée de l'application principale (app.js).
import { SourceVoiture } from './sources/voiture.js';
import { voitureSimulee } from './sources/voiture-simulee.js';
import { startGps } from './sources/gps.js';
import { Simulation } from './sources/simulation.js';
import { MapboxLimitService, lireJeton, enregistrerJeton } from './sources/mapboxLimit.js';
import { ouvrirCarte, majCarte, redimensionnerCarte } from './carte.js';
import { vinValide } from './lib/voiture.js';
import { heureArrivee } from './lib/navigation.js';
import { SuiviItineraire, choisirItineraire, lireItineraires, urlItineraire } from './lib/itineraire.js';

const $ = (id) => document.getElementById(id);
const VIN_DEMO = '5YJ30123456789ABC'; // exemple de la documentation Tesla
const nombre = (v, decimales = 0) => v.toLocaleString('fr-FR', { minimumFractionDigits: decimales, maximumFractionDigits: decimales });

let source = null;
let arreterGps = null;
let limites = null;
let suivi = null;
let demande = 0; // numéro de la dernière demande d'itinéraire : une réponse dépassée est ignorée
let position = null;
let donnees = {};
let trace = null;
let infoItineraire = null;
let limiteKmh = null;
let verrou = null;

// ---------- Journal (sans VIN, clé, position ni nom de destination : il peut être envoyé) ----------

const journal = [];
function noter(texte) {
  journal.push(`${new Date().toLocaleTimeString('fr-FR')} ${texte}`);
  if (journal.length > 200) journal.shift();
  $('journal').textContent = journal.join('\n');
}
noter(navigator.userAgent);
$('btn-copier').onclick = async () => {
  try {
    await navigator.clipboard.writeText(journal.join('\n'));
    $('btn-copier').textContent = 'Copié ✓';
  } catch {
    $('btn-copier').textContent = 'Copie impossible';
  }
  setTimeout(() => { $('btn-copier').textContent = 'Copier le journal'; }, 2000);
};

// ---------- Réglages ----------

const lireVin = () => localStorage.getItem('voiture-vin') || '';
const dire = (texte) => { $('note').textContent = texte; };
function afficherReglages() {
  const vin = lireVin();
  $('vin').value = $('mapbox').value = '';
  $('vin').placeholder = vin ? `VIN enregistré : …${vin.slice(-4)}` : 'VIN (17 caractères)';
  $('mapbox').placeholder = lireJeton() ? 'Clé Mapbox enregistrée' : 'Clé Mapbox (pk.…)';
}
$('form-vin').onsubmit = (e) => {
  e.preventDefault();
  const vin = $('vin').value.trim().toUpperCase();
  if (!vinValide(vin)) {
    dire('Un VIN a 17 lettres et chiffres, sans I, O ni Q. Sur l\'écran de la voiture : Contrôles → Logiciel.');
    return;
  }
  localStorage.setItem('voiture-vin', vin);
  dire('VIN enregistré.');
  afficherReglages();
};
$('form-mapbox').onsubmit = (e) => {
  e.preventDefault();
  const cle = $('mapbox').value.trim();
  if (!cle.startsWith('pk.')) {
    dire('Il faut la clé publique, qui commence par « pk. ».');
    return;
  }
  enregistrerJeton(cle);
  dire('Clé Mapbox enregistrée.');
  afficherReglages();
};

// ---------- Démarrage et arrêt ----------

const surEtat = () => afficher();
const surDonnees = (d) => {
  donnees = { ...donnees, ...d };
  afficher();
};

async function connecter(tous) {
  const vin = lireVin();
  if (!vin) {
    dire('Enregistre d\'abord le VIN de la voiture.');
    return;
  }
  source = new SourceVoiture({ vin, surDonnees, surEtat, noter });
  try {
    await source.choisir(tous); // la fenêtre de choix doit s'ouvrir pendant le toucher
  } catch (e) {
    source = null;
    noter(`choix : ${e.name} ${e.message}`);
    dire(e.name === 'NotFoundError' ? 'Aucune voiture choisie. Vérifie le VIN, le Bluetooth et la localisation du téléphone, puis réessaie.' : e.message);
    return;
  }
  ouvrirConduite();
  arreterGps = startGps(surPosition, (e) => {
    noter(e.message);
    $('etat-gps').className = 'pastille erreur';
  });
}

async function demo() {
  let nav = null;
  const etat = { rapport: 'P', puissanceKw: 0, batteriePct: 82, chauffage: false, destination: null };
  const paire = await crypto.subtle.generateKey({ name: 'ECDH', namedCurve: 'P-256' }, false, ['deriveBits']);
  const cle = async () => ({ privee: paire.privateKey, publique: new Uint8Array(await crypto.subtle.exportKey('raw', paire.publicKey)) });
  const bluetooth = await voitureSimulee(VIN_DEMO, () => etat);
  source = new SourceVoiture({ vin: VIN_DEMO, surDonnees, surEtat, noter, bluetooth, cle });
  await source.choisir();
  ouvrirConduite();
  const simulation = new Simulation();
  simulation.start((p) => surPosition(p, nav?.trace), (m) => {
    etat.rapport = m.rapport;
    etat.puissanceKw = m.powerKw;
    etat.batteriePct = m.batteryPct ?? etat.batteriePct;
    etat.chauffage = m.chauffageBatterie ?? etat.chauffage;
    if (m.destinationNom) {
      nav = m;
      etat.destination = { nom: m.destinationNom, ...m.destinationPos, minutes: m.minutesArrivee, km: m.kmArrivee, retard: m.retardTraficMin, batterie: m.batterieArriveePct };
    }
  });
  arreterGps = () => simulation.stop();
}

function ouvrirConduite() {
  position = trace = infoItineraire = limiteKmh = null;
  donnees = {};
  limites = new MapboxLimitService();
  suivi = new SuiviItineraire();
  dire('');
  $('accueil').hidden = true;
  $('conduite').hidden = $('btn-stop').hidden = false;
  $('etat-gps').className = 'pastille';
  ouvrirCarte($('carte'), lireJeton(), $('carte-message'), null).then(redimensionnerCarte);
  garderEcranAllume();
  afficher();
}

function arreter() {
  source?.arreter();
  source = null;
  arreterGps?.();
  arreterGps = null;
  demande++;
  verrou?.release();
  verrou = null;
  $('accueil').hidden = false;
  $('conduite').hidden = $('btn-stop').hidden = true;
  $('etat-gps').className = 'pastille';
  afficher();
}

async function garderEcranAllume() {
  try {
    verrou = await navigator.wakeLock?.request('screen');
  } catch {
    noter('écran : mise en veille non bloquée');
  }
}
document.addEventListener('visibilitychange', () => {
  if (!source) return;
  noter(document.visibilityState === 'visible' ? 'page de nouveau visible' : 'page cachée');
  if (document.visibilityState === 'visible') garderEcranAllume();
});

$('btn-connecter').onclick = () => connecter(false);
$('btn-tous').onclick = () => connecter(true);
$('btn-demo').onclick = demo;
$('btn-stop').onclick = arreter;
// Toucher la carte : plein écran (cache la barre de Chrome), ou retour
document.querySelector('.zone-carte').onclick = () => (document.fullscreenElement ? document.exitFullscreen() : document.documentElement.requestFullscreen?.());
$('btn-cle').onclick = () => source?.demanderAjoutCle();

// ---------- Position et itinéraire ----------

/** `traceDemo` : la démo a déjà son tracé et n'interroge pas Mapbox. */
function surPosition(p, traceDemo) {
  position = p;
  $('etat-gps').className = 'pastille ok';
  const nav = donnees.navigation;
  if (source?.bluetooth !== navigator.bluetooth) {
    trace = nav && traceDemo ? traceDemo : null;
  } else {
    limiteKmh = limites.disponible ? limites.update(p)?.limit ?? null : null;
    if (suivi.faut(p, nav?.destinationPos ?? null, Date.now())) demanderItineraire(p, nav);
    if (!nav) trace = infoItineraire = null;
  }
  afficher();
}

async function demanderItineraire(p, nav) {
  const numero = ++demande;
  if (suivi.sansTrace) trace = null;
  if (!lireJeton()) {
    infoItineraire = 'clé Mapbox nécessaire pour l\'itinéraire';
    return;
  }
  let code = 0;
  let choisi = null;
  try {
    const rep = await fetch(urlItineraire(p, p.speed > 1.5 ? p.heading : null, nav.destinationPos, lireJeton()), { signal: AbortSignal.timeout(15000) });
    code = rep.status;
    choisi = choisirItineraire(lireItineraires(await rep.json()), nav.kmArrivee);
  } catch { /* pas de réseau : nouvel essai dans 15 s */ }
  if (numero !== demande) return;
  if (choisi) {
    suivi.recu(choisi);
    trace = choisi.trace;
    infoItineraire = `itinéraire calculé : ${nombre(choisi.km)} km${nav.kmArrivee == null ? '' : ` · voiture : ${nombre(nav.kmArrivee)} km`}`;
    noter(infoItineraire);
  } else {
    infoItineraire = code === 401 || code === 403 ? 'clé Mapbox refusée' : 'itinéraire indisponible, nouvel essai…';
    noter(`${infoItineraire} (${code})`);
  }
  afficher();
}

// ---------- Affichage ----------

const CLASSES = { connectee: 'ok', recherche: 'attente', cle: 'attente', erreur: 'erreur' };
const texte = (id, v, unite = '', decimales = 0) => { $(id).textContent = v == null ? '--' : `${nombre(v, decimales)}${unite}`; };

function afficher() {
  $('etat-voiture').className = `pastille ${CLASSES[source?.etat] ?? ''}`;
  $('message').textContent = source?.message ?? 'Non connectée';
  $('btn-cle').hidden = source?.etat !== 'cle';
  if (!source) return;
  const nav = donnees.navigation;
  const vitesseKmh = position ? position.speed * 3.6 : null;
  texte('vitesse', vitesseKmh);
  $('limite').hidden = limiteKmh == null;
  $('limite').textContent = limiteKmh ?? '';
  $('destination').textContent = nav ? `⚑ ${nav.destinationNom}` : 'Aucune destination';
  $('info-itineraire').hidden = !infoItineraire;
  $('info-itineraire').textContent = infoItineraire ?? '';
  $('arrivee').textContent = heureArrivee(Date.now(), nav?.minutesArrivee)?.toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' }) ?? '--:--';
  texte('restant', nav?.kmArrivee, ' km', nav?.kmArrivee < 10 ? 1 : 0);
  texte('trafic', nav?.retardTraficMin, ' min');
  texte('batterie-arrivee', nav?.batterieArriveePct, ' %');
  texte('puissance', donnees.puissanceKw, ' kW');
  texte('batterie', donnees.batteriePct, ' %');
  $('rapport').textContent = donnees.rapport ?? '--';
  $('chauffage').textContent = donnees.chauffageBatterie == null ? '--' : donnees.chauffageBatterie ? 'oui' : 'non';
  majCarte({ position, cap: position?.heading, vitesseKmh, trace, destinationPos: nav?.destinationPos ?? null });
}

window.addEventListener('resize', redimensionnerCarte);
$('incompatible').hidden = Boolean(navigator.bluetooth);
afficherReglages();
if (new URLSearchParams(location.search).get('demo') === '1') demo();
