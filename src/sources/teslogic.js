// Boîtier Teslogic V2 branché sur la voiture : trames CAN reçues en Bluetooth (gratuit, plusieurs fois par seconde).
// Fournit puissance, vitesse, batterie, régulateur et limitation de vitesse (décodage : src/lib/can.js).
//
// ⚠️ Safari sur iPhone n'a pas le Bluetooth web d'origine : installer l'extension Safari « beacio » (App Store) et
// ouvrir l'app dans un onglet Safari. Les extensions ne fonctionnent pas depuis l'icône de l'écran d'accueil.
// La connexion doit être lancée par un toucher de l'utilisateur (règle des navigateurs) : bouton « Démarrer le
// trajet » ou pastille « Voiture ». Le boîtier déjà choisi est repris sans fenêtre de choix si le navigateur le
// permet ; toucher la pastille quand la connexion échoue redemande le choix. Le boîtier émet tout seul.
import { decoderPaquet, donneesTeslogic } from '../lib/can.js';

const SERVICE = '0000ff01-0000-1000-8000-00805f9b34fb';
const CARACTERISTIQUE = '0000ff02-0000-1000-8000-00805f9b34fb';

const CLE_BOITIER = 'teslogic-boitier'; // identifiant du boîtier choisi (donné par le navigateur, pas un secret)

export const bluetoothDisponible = () => Boolean(navigator.bluetooth);

// Boîtiers déjà autorisés pour cette page (fonction standard getDevices, pas toujours disponible) : on reprend celui
// choisi la dernière fois, sans redemander.
async function boitierMemorise() {
  const id = localStorage.getItem(CLE_BOITIER);
  if (!id || typeof navigator.bluetooth.getDevices !== 'function') return null;
  try {
    return (await navigator.bluetooth.getDevices()).find((a) => a.id === id) ?? null;
  } catch {
    return null;
  }
}

export class Teslogic {
  etat = 'deconnecte'; // 'deconnecte' | 'connexion' | 'ok' | 'erreur'
  diag = { paquets: 0, dernier: 0, journal: [], brut: {} };
  #appareil = null;
  #onData = null;
  #arret = false;
  #relance = null;
  #memoire = {}; // énergies de la batterie gardées d'un paquet à l'autre
  #surValeur = (ev) => this.#recevoir(ev.target.value);

  #noter(texte) {
    const heure = new Date().toLocaleTimeString('fr-FR');
    this.diag.journal = [...this.diag.journal, `${heure} ${texte}`].slice(-6);
  }

  /**
   * Connexion au boîtier puis écoute. À appeler directement depuis un toucher.
   * Si le navigateur se souvient du boîtier déjà choisi (getDevices), pas de fenêtre de choix ; sinon, ou avec
   * choisir = true, fenêtre du navigateur pour le choisir.
   */
  async connecter(onData, choisir = false) {
    this.#onData = onData;
    this.#arret = false;
    if (!bluetoothDisponible()) throw new Error('Bluetooth indisponible : sur iPhone, ouvre l\'app dans un onglet Safari avec l\'extension beacio activée (pas depuis l\'écran d\'accueil).');
    this.etat = 'connexion';
    const connu = choisir ? null : await boitierMemorise();
    if (connu) {
      this.#noter('boîtier déjà autorisé : connexion sans choix');
      this.#appareil = connu;
    } else {
      try {
        this.#appareil = await navigator.bluetooth.requestDevice({ acceptAllDevices: true, optionalServices: [SERVICE] });
      } catch (e) {
        this.etat = 'deconnecte'; // fenêtre fermée sans choisir
        throw e;
      }
    }
    this.#appareil.removeEventListener('gattserverdisconnected', this.#surPerte);
    this.#appareil.addEventListener('gattserverdisconnected', this.#surPerte);
    await this.#ecouter();
  }

  #surPerte = () => this.#perdu();

  async #ecouter() {
    try {
      this.etat = 'connexion';
      const serveur = await this.#appareil.gatt.connect();
      const service = await serveur.getPrimaryService(SERVICE);
      const carac = await service.getCharacteristic(CARACTERISTIQUE);
      carac.removeEventListener('characteristicvaluechanged', this.#surValeur); // pas de doublon après reconnexion
      carac.addEventListener('characteristicvaluechanged', this.#surValeur);
      await carac.startNotifications();
      this.#noter(`connecté à ${this.#appareil.name || 'Teslogic'}`);
      localStorage.setItem(CLE_BOITIER, this.#appareil.id); // pour se reconnecter sans fenêtre de choix
    } catch (e) {
      this.etat = 'erreur';
      this.#noter(`connexion impossible : ${e.message}`);
      this.#relancer();
    }
  }

  #recevoir(vue) {
    const paquet = new Uint8Array(vue.buffer, vue.byteOffset, vue.byteLength);
    const brut = decoderPaquet(paquet);
    Object.assign(this.diag.brut, brut);
    this.diag.paquets++;
    this.diag.dernier = Date.now();
    this.etat = 'ok';
    const d = donneesTeslogic(brut, this.#memoire);
    if (Object.keys(d).length) this.#onData?.({ ...d, t: Date.now() });
  }

  #perdu() {
    if (this.#arret) return;
    this.etat = 'erreur';
    this.#noter('connexion perdue');
    this.#relancer();
  }

  // Le boîtier déjà choisi peut être reconnecté sans nouveau toucher.
  #relancer() {
    if (this.#arret || !this.#appareil) return;
    clearTimeout(this.#relance);
    this.#relance = setTimeout(() => this.#ecouter(), 3000);
  }

  stop() {
    this.#arret = true;
    clearTimeout(this.#relance);
    this.#appareil?.gatt?.disconnect();
    this.etat = 'deconnecte';
  }
}
