// Tableau de bord en Bluetooth seul (adresse ?bluetooth=1) : la voiture lue par son propre Bluetooth prend la place de
// Teslemetry et du boîtier Teslogic. Même interface que les autres sources Tesla (voir tesla.js).
// La voiture ne donne que sa destination : l'itinéraire est calculé par Mapbox (src/lib/itineraire.js).
import { SourceVoiture } from './voiture.js';
import { voitureSimulee } from './voiture-simulee.js';
import { lireJeton } from './mapboxLimit.js';
import { vinValide, versTableau } from '../lib/voiture.js';
import { SuiviItineraire, choisirItineraire, lireItineraires, urlItineraire } from '../lib/itineraire.js';

const CLE_VIN = 'voiture-vin'; // même réglage que la page d'essai bluetooth/
const VIN_DEMO = '5YJ30123456789ABC'; // exemple de la documentation Tesla

export const lireVin = () => localStorage.getItem(CLE_VIN) || '';
/** Renvoie false si le VIN n'est pas valable ; vide = effacer. */
export function enregistrerVin(texte) {
  const vin = texte.trim().toUpperCase();
  if (!vin) localStorage.removeItem(CLE_VIN);
  else if (vinValide(vin)) localStorage.setItem(CLE_VIN, vin);
  else return false;
  return true;
}

export class TeslaBluetooth {
  #source = null;
  #onData = null;
  #journal = []; // sans donnée personnelle
  #erreur = null; // choix de la voiture annulé ou impossible
  #suivi = new SuiviItineraire();
  #nav = null;
  #trace = null;
  #demande = 0; // une réponse dépassée est ignorée
  #demo = null; // { etat, trace } de la voiture simulée

  constructor(surEtat) { this.surEtat = surEtat; }

  /** 'eteinte' | 'recherche' | 'cle' | 'connectee' | 'erreur' */
  get etat() { return this.#source?.etat ?? 'eteinte'; }
  get message() { return this.#erreur ?? this.#source?.message ?? 'Voiture non connectée'; }
  get diag() { return { source: 'Bluetooth', message: this.message, journal: this.#journal.slice(-20) }; }

  start(onData) { this.#onData = onData; }

  /** À appeler directement depuis un toucher : le navigateur montre sa fenêtre de choix. */
  connecter() { return this.#choisir({ vin: lireVin() }); }

  async #choisir(options) {
    this.#source?.arreter();
    this.#erreur = this.#nav = this.#trace = null;
    this.#suivi = new SuiviItineraire();
    const source = new SourceVoiture({
      ...options,
      surDonnees: (d) => this.#recevoir(d),
      surEtat: () => { if (this.#onData) this.surEtat(); },
      noter: (texte) => this.#noter(texte),
    });
    this.#source = source;
    try {
      await source.choisir();
    } catch (e) {
      if (this.#source !== source) return;
      this.#source = null;
      this.#noter(`choix : ${e.name} ${e.message}`);
      this.#erreur = e.name === 'NotFoundError' ? 'Aucune voiture choisie' : e.message;
      if (this.#onData) this.surEtat();
    }
  }

  ajouterCle() { this.#source?.demanderAjoutCle(); }

  stop() {
    this.#source?.arreter();
    this.#source = this.#onData = this.#demo = this.#erreur = null;
    this.#demande++;
  }

  #noter(texte) {
    this.#journal.push(`${new Date().toLocaleTimeString('fr-FR')} ${texte}`);
    if (this.#journal.length > 200) this.#journal.shift();
  }

  #recevoir(d) {
    if ('navigation' in d) {
      this.#nav = d.navigation;
      if (!d.navigation) this.#trace = null;
    }
    this.#onData?.(versTableau(d, this.#demo ? this.#demo.trace : this.#trace, Date.now()));
  }

  /** À chaque position GPS : demande un itinéraire s'il en faut un nouveau. */
  position(p) {
    if (!this.#demo && this.#suivi.faut(p, this.#nav?.destinationPos ?? null, Date.now())) this.#calculerItineraire(p, this.#nav);
  }

  async #calculerItineraire(p, nav) {
    const numero = ++this.#demande;
    if (this.#suivi.sansTrace) this.#trace = null;
    if (!lireJeton()) return this.#noter('itinéraire : clé Mapbox nécessaire');
    let code = 0;
    let choisi = null;
    try {
      const rep = await fetch(urlItineraire(p, p.speed > 1.5 ? p.heading : null, nav.destinationPos, lireJeton()), { signal: AbortSignal.timeout(15000) });
      code = rep.status;
      choisi = choisirItineraire(lireItineraires(await rep.json()), nav.kmArrivee);
    } catch { /* pas de réseau : nouvel essai dans 15 s */ }
    if (numero !== this.#demande) return;
    if (choisi) {
      this.#suivi.recu(choisi);
      this.#trace = choisi.trace;
      this.#noter(`itinéraire calculé : ${Math.round(choisi.km)} km${nav.kmArrivee == null ? '' : ` ; voiture : ${Math.round(nav.kmArrivee)} km`}`);
    } else this.#noter(`itinéraire indisponible (${code})`);
  }

  // ---------- Démo : une voiture simulée, lue à travers le vrai protocole ----------

  async demarrerDemo() {
    const etat = { rapport: 'P', puissanceKw: 0, batteriePct: 82, chauffage: false, destination: null };
    const demo = this.#demo = { etat, trace: null };
    const paire = await crypto.subtle.generateKey({ name: 'ECDH', namedCurve: 'P-256' }, false, ['deriveBits']);
    const cle = async () => ({ privee: paire.privateKey, publique: new Uint8Array(await crypto.subtle.exportKey('raw', paire.publicKey)) });
    const bluetooth = await voitureSimulee(VIN_DEMO, () => etat, { cleConnue: true });
    if (this.#demo === demo) await this.#choisir({ vin: VIN_DEMO, bluetooth, cle }); // sauf si on a déjà quitté
  }

  /** Message de la simulation (simulation.js) → état de la voiture simulée. */
  simuler(m) {
    if (!this.#demo) return;
    const { etat } = this.#demo;
    etat.rapport = m.rapport;
    etat.puissanceKw = m.powerKw;
    etat.batteriePct = m.batteryPct ?? etat.batteriePct;
    etat.chauffage = m.chauffageBatterie ?? etat.chauffage;
    if (m.destinationNom) {
      this.#demo.trace = m.trace;
      etat.destination = { nom: m.destinationNom, ...m.destinationPos, minutes: m.minutesArrivee, km: m.kmArrivee, retard: m.retardTraficMin, batterie: m.batterieArriveePct };
    }
  }
}
