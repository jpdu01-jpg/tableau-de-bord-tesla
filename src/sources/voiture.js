// Données de la voiture par son propre Bluetooth (Chrome sur Android). Lecture seule : la clé de la page n'a pas le
// droit de commander la voiture. Protocole : src/lib/voiture.js ; même déroulement que SourceVoiture.kt (app Android).
import {
  SERVICE_TESLA, VERS_VOITURE, DEPUIS_VOITURE, CONDUITE, CHARGE, CLIMAT, Recollage, SessionVoiture, avecLongueur,
  demandeAjoutCle, demandeDonnees, demanderPresence, lireDonneesVoiture, lirePresence, nomBluetooth,
} from '../lib/voiture.js';

const MORCEAU = 20; // octets : la plus petite taille, acceptée par tous les téléphones
const NOMS = { [CONDUITE]: 'conduite', [CHARGE]: 'charge', [CLIMAT]: 'climatisation' };
const GAREE_LONGTEMPS_MS = 10 * 60000;
const pause = (ms) => new Promise((ok) => setTimeout(ok, ms));
const hasard = (n) => crypto.getRandomValues(new Uint8Array(n));

// ---------- Clé de la page ----------

/** Créée la première fois, puis toujours la même. Gardée par le navigateur, qui refuse de montrer la partie privée. */
export async function cleVoiture() {
  const base = await new Promise((ok, echec) => {
    const r = indexedDB.open('cle-voiture', 1);
    r.onupgradeneeded = () => r.result.createObjectStore('cle');
    r.onsuccess = () => ok(r.result);
    r.onerror = () => echec(r.error);
  });
  const faire = (mode, action) => new Promise((ok, echec) => {
    const t = base.transaction('cle', mode);
    const r = action(t.objectStore('cle'));
    t.oncomplete = () => ok(r.result);
    t.onerror = () => echec(t.error);
  });
  try {
    let paire = await faire('readonly', (m) => m.get('paire'));
    if (!paire) {
      paire = await crypto.subtle.generateKey({ name: 'ECDH', namedCurve: 'P-256' }, false, ['deriveBits']);
      await faire('readwrite', (m) => m.put(paire, 'paire'));
    }
    return { privee: paire.privateKey, publique: new Uint8Array(await crypto.subtle.exportKey('raw', paire.publicKey)) };
  } finally {
    base.close();
  }
}

// ---------- Liaison ----------

/** Envoie et reçoit des messages entiers. */
class Lien {
  #file = [];
  #attente = null;
  #ferme = false;
  #recollage = new Recollage();
  #surPerte = () => this.#couper();
  #surValeur = (ev) => {
    const v = ev.target.value;
    this.#file.push(...this.#recollage.ajouter(new Uint8Array(v.buffer.slice(v.byteOffset, v.byteOffset + v.byteLength)), Date.now()));
    this.#attente?.();
  };

  constructor(appareil) { this.appareil = appareil; }

  async ouvrir() {
    this.appareil.addEventListener('gattserverdisconnected', this.#surPerte);
    const delai = pause(20000).then(() => { throw new Error('Connexion trop longue'); });
    await Promise.race([this.#connecter(), delai]);
  }

  async #connecter() {
    const serveur = await this.appareil.gatt.connect();
    const service = await serveur.getPrimaryService(SERVICE_TESLA);
    this.vers = await service.getCharacteristic(VERS_VOITURE);
    this.depuis = await service.getCharacteristic(DEPUIS_VOITURE);
    this.depuis.addEventListener('characteristicvaluechanged', this.#surValeur);
    await this.depuis.startNotifications();
  }

  async envoyer(message) {
    const o = avecLongueur(message);
    for (let i = 0; i < o.length; i += MORCEAU) await this.vers.writeValueWithResponse(o.slice(i, i + MORCEAU));
  }

  /** Prochain message, ou null si rien n'arrive avant `limite` (heure en ms). */
  async recevoir(limite) {
    while (!this.#file.length) {
      if (this.#ferme) throw new Error('Liaison coupée');
      const reste = limite - Date.now();
      if (reste <= 0) return null;
      await Promise.race([pause(reste), new Promise((ok) => { this.#attente = ok; })]);
    }
    return this.#file.shift();
  }

  #couper() {
    this.#ferme = true;
    this.#attente?.();
  }

  fermer() {
    this.#couper();
    this.appareil.removeEventListener('gattserverdisconnected', this.#surPerte);
    this.depuis?.removeEventListener('characteristicvaluechanged', this.#surValeur);
    this.appareil.gatt.disconnect();
  }
}

// ---------- Lecture en boucle ----------

export class SourceVoiture {
  etat = 'eteinte'; // 'eteinte' | 'recherche' | 'cle' (à ajouter) | 'connectee' | 'erreur'
  message = 'Non connectée';
  #appareil = null;
  #tour = 0; // change à chaque démarrage ou arrêt : termine la boucle précédente
  #ajouterCle = false;

  /**
   * `surDonnees(d)` : à chaque lecture ; `surEtat()` : état changé ; `noter(texte)` : journal, sans donnée personnelle.
   * `bluetooth` et `cle` : remplacés par une voiture simulée dans les tests et la démo.
   */
  constructor({ vin, surDonnees, surEtat = () => {}, noter = () => {}, bluetooth = navigator.bluetooth, cle = cleVoiture }) {
    Object.assign(this, { vin, surDonnees, surEtat, noter, bluetooth, cle });
  }

  /** À appeler directement depuis un toucher : Chrome montre sa fenêtre de choix. `tous` : sans filtrer sur le nom. */
  async choisir(tous = false) {
    if (!this.bluetooth) throw new Error('Ce navigateur n\'a pas le Bluetooth : ouvre cette page dans Chrome sur Android.');
    const nom = await nomBluetooth(this.vin);
    this.#appareil = await this.bluetooth.requestDevice(tous
      ? { acceptAllDevices: true, optionalServices: [SERVICE_TESLA] }
      : { filters: [{ name: nom }], optionalServices: [SERVICE_TESLA] });
    this.noter(this.#appareil.name === nom ? 'voiture choisie' : 'appareil choisi : le nom ne correspond pas au VIN');
    this.#boucle(++this.#tour);
  }

  arreter() {
    this.#tour++;
    this.#ajouterCle = false;
    this.#dire('eteinte', 'Non connectée');
  }

  /** À lancer à bord, carte Tesla en main. */
  demanderAjoutCle() { this.#ajouterCle = true; }

  #dire(etat, message) {
    if (etat === this.etat && message === this.message) return;
    this.etat = etat;
    this.message = message;
    this.noter(message);
    this.surEtat();
  }

  async #boucle(tour) {
    while (tour === this.#tour) {
      const lien = new Lien(this.#appareil);
      try {
        this.#dire('recherche', 'Connexion à la voiture…');
        await lien.ouvrir();
        this.noter('liaison ouverte');
        await this.#lire(lien, tour);
      } catch (e) {
        if (tour === this.#tour) this.#dire('erreur', `${e.message || e.name}. Nouvel essai…`);
      } finally {
        lien.fermer();
      }
      await pause(3000);
    }
  }

  async #lire(lien, tour) {
    const { privee, publique } = await this.cle();
    const session = new SessionVoiture(this.vin, privee, publique, hasard);
    const vus = new Set(); // premières réponses notées dans le journal
    let echecs = 0;
    let prochaineLente = 0; // charge et climatisation : toutes les 30 s
    let lente = CHARGE;
    let gareeDepuis = null;
    while (tour === this.#tour) {
      if (!session.prete) {
        await this.#ouvrirSession(lien, session, publique, tour);
        continue;
      }
      // Garée depuis longtemps : on n'interroge plus l'écran, pour laisser la voiture s'endormir.
      if (gareeDepuis && Date.now() - gareeDepuis > GAREE_LONGTEMPS_MS) {
        this.#dire('connectee', 'Voiture garée : lecture en pause');
        if (await this.#presence(lien)) gareeDepuis = null;
        else await pause(10000);
        continue;
      }

      const quoi = Date.now() >= prochaineLente ? lente : CONDUITE;
      const debut = Date.now();
      const r = await this.#demander(lien, session, await session.chiffrer(demandeDonnees(quoi), debut, true));
      if (r?.type === 'contenu') {
        echecs = 0;
        this.#dire('connectee', 'Connectée');
        const d = lireDonneesVoiture(r.octets);
        if (!vus.has(quoi)) {
          vus.add(quoi);
          const detail = !d ? 'réponse illisible' : quoi !== CONDUITE ? 'lue' : `lue, rapport ${d.rapport ?? '?'}, destination ${d.navigation ? (d.navigation.destinationPos ? 'avec position' : 'sans position') : 'absente'}`;
          this.noter(`${NOMS[quoi]} : ${detail} (${r.octets.length} octets, ${Date.now() - debut} ms)`);
        }
        if (d) {
          if (quoi === CONDUITE) gareeDepuis = d.rapport === 'P' ? gareeDepuis ?? Date.now() : null;
          this.surDonnees(d);
        }
        if (quoi === CHARGE) lente = CLIMAT;
        if (quoi === CLIMAT) {
          lente = CHARGE;
          prochaineLente = Date.now() + 30000;
        }
        if (quoi === CONDUITE) await pause(gareeDepuis ? 3000 : 500);
      } else if (r?.type === 'cle-inconnue') {
        session.fermer();
      } else {
        this.noter(`${NOMS[quoi]} : ${r ? `refus ${r.erreur}` : 'pas de réponse'}`);
        if (++echecs >= 5) throw new Error(r ? texteErreur(r.erreur) : 'La voiture ne répond plus');
        if (!r || r.rouvrir) session.fermer();
        await pause(1000);
      }
    }
  }

  /** Échange de clés ; si la voiture ne connaît pas encore la page, attend que la clé soit ajoutée. */
  async #ouvrirSession(lien, session, publique, tour) {
    let echecs = 0;
    while (tour === this.#tour) {
      if (this.#ajouterCle) {
        this.#ajouterCle = false;
        await lien.envoyer(demandeAjoutCle(publique));
        this.#dire('cle', 'Pose ta carte Tesla sur la console centrale, puis accepte sur l\'écran de la voiture.');
        await pause(2000);
      }
      const r = await this.#demander(lien, session, session.demanderSession());
      if (r?.type === 'session') {
        this.noter('session chiffrée ouverte');
        return;
      }
      if (r?.type === 'cle-inconnue') {
        if (this.etat !== 'cle') this.#dire('cle', 'Voiture trouvée. Il reste à ajouter la clé de cette page.');
        echecs = 0;
        await pause(1500);
      } else {
        if (++echecs >= 5) throw new Error(r ? texteErreur(r.erreur) : 'La voiture ne répond pas (endormie ? ouvre une porte)');
        await pause(1000);
      }
    }
  }

  /** Envoie une demande et attend sa réponse ; null au bout de 3 s. */
  async #demander(lien, session, demande) {
    await lien.envoyer(demande.octets);
    const limite = Date.now() + 3000;
    for (;;) {
      const recu = await lien.recevoir(limite);
      if (!recu) return null;
      const r = await session.lire(recu, demande, Date.now());
      if (r.type !== 'ignoree') return r;
    }
  }

  async #presence(lien) {
    const demande = demanderPresence(hasard);
    await lien.envoyer(demande.octets);
    const limite = Date.now() + 3000;
    for (;;) {
      const recu = await lien.recevoir(limite);
      if (!recu) return null;
      const p = lirePresence(recu, demande);
      if (p != null) return p;
    }
  }
}

function texteErreur(n) {
  if ([1, 2, 11].includes(n)) return 'La voiture est occupée';
  return { 7: 'La voiture refuse la lecture avec cette clé', 12: 'Ce VIN n\'est pas celui de la voiture', 21: 'L\'accès mobile est désactivé dans la voiture', 25: 'Réponse de la voiture trop longue pour le Bluetooth' }[n]
    ?? `La voiture refuse la demande (erreur ${n})`;
}
