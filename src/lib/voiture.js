// Dialogue avec la voiture par son propre Bluetooth, sans boîtier ni abonnement (page bluetooth/).
// Même protocole que Voiture.kt et Protobuf.kt (app Android), d'après la documentation publiée par Tesla :
// https://github.com/teslamotors/vehicle-command (pkg/protocol/protocol.md). Testé dans tests/voiture.test.js.
//
// 1. La page possède une clé, que la voiture accepte une fois pour toutes (carte posée sur la console, accord à l'écran).
//    Cette clé a le rôle « Vehicle Monitor » : elle peut lire les données, jamais ouvrir ni commander la voiture.
// 2. À chaque connexion, la page et la voiture s'accordent sur un secret commun, qui chiffre la suite.
// 3. La page demande l'état de conduite, la charge et la climatisation ; la voiture répond, chiffré.
//
// Aucun Bluetooth ici. Le chiffrement est celui du navigateur (crypto.subtle), d'où les fonctions « async ».

export const SERVICE_TESLA = '00000211-b2d1-43f0-9b88-960cebf8b91e';
export const VERS_VOITURE = '00000212-b2d1-43f0-9b88-960cebf8b91e';
export const DEPUIS_VOITURE = '00000213-b2d1-43f0-9b88-960cebf8b91e';

/** Partie de la voiture à qui l'on parle : sécurité (portes, clés) ou écran central (conduite, navigation). */
export const SECURITE = 2;
export const ECRAN = 3;

const MILE_KM = 1.609344;
const texteEnOctets = (t) => new TextEncoder().encode(t);
export const hex = (o) => [...o].map((b) => b.toString(16).padStart(2, '0')).join('');
export const coller = (...morceaux) => {
  const r = new Uint8Array(morceaux.reduce((n, m) => n + m.length, 0));
  let i = 0;
  for (const m of morceaux) {
    r.set(m, i);
    i += m.length;
  }
  return r;
};
export const pareils = (a, b) => Boolean(a && b) && a.length === b.length && a.every((v, i) => v === b[i]);
const empreinte = async (nom, o) => new Uint8Array(await crypto.subtle.digest(nom, o));

/** VIN valide : 17 lettres et chiffres, sans I, O ni Q. */
export const vinValide = (vin) => /^[A-HJ-NPR-Z0-9]{17}$/.test(vin);

/** Nom Bluetooth de la voiture : S + début de l'empreinte SHA-1 du VIN + C. */
export const nomBluetooth = async (vin) => `S${hex((await empreinte('SHA-1', texteEnOctets(vin))).slice(0, 8))}C`;

// ---------- Format « protobuf » (messages binaires de Tesla), réduit au nécessaire ----------

function varint(valeur) {
  let v = BigInt.asUintN(64, BigInt(valeur));
  const r = [];
  while (v > 127n) {
    r.push(Number(v & 127n) | 128);
    v >>= 7n;
  }
  r.push(Number(v));
  return Uint8Array.from(r);
}

/** Champs d'un message à écrire : proto(entier(1, 5), octets(2, …), message(3, entier(…))). */
export const proto = (...champs) => coller(...champs);
export const entier = (champ, v) => coller(varint(champ * 8), varint(v));
export const octets = (champ, o) => coller(varint(champ * 8 + 2), varint(o.length), o);
export const message = (champ, ...contenu) => octets(champ, proto(...contenu));
export const fixe32 = (champ, v) => coller(varint(champ * 8 + 5), Uint8Array.of(v, v >>> 8, v >>> 16, v >>> 24));

/** Message lu : dernière valeur de chaque champ. */
class MessageProto {
  constructor(champs) { this.champs = champs; }
  present(n) { return this.champs.has(n); }
  #valeur(n, type) { const c = this.champs.get(n); return c?.type === type ? c.v : null; }
  entier(n) { return this.#valeur(n, 0); }
  octets(n) { return this.#valeur(n, 2); }
  fixe32(n) { const o = this.#valeur(n, 5); return o && new DataView(o.buffer).getUint32(0, true); }
  flottant(n) { const o = this.#valeur(n, 5); const v = o && new DataView(o.buffer).getFloat32(0, true); return Number.isFinite(v) ? v : null; }
  texte(n) { const o = this.octets(n); return o && new TextDecoder().decode(o); }
  message(n) { const o = this.octets(n); return o && lireProto(o); }
}

/** Lit un message, ou null s'il est tronqué ou illisible. */
export function lireProto(o) {
  const champs = new Map();
  let i = 0;
  const lireVarint = () => {
    let v = 0n;
    for (let d = 0n; i < o.length && d < 64n; d += 7n) {
      const b = o[i++];
      v |= BigInt(b & 127) << d;
      if (!(b & 128)) return Number(BigInt.asIntN(64, v)); // les nombres négatifs sont écrits sur 64 bits
    }
    return null;
  };
  while (i < o.length) {
    const cle = lireVarint();
    if (cle == null || cle < 0) return null;
    const type = cle % 8;
    let v;
    if (type === 0) {
      v = lireVarint();
      if (v == null) return null;
    } else {
      const longueur = type === 2 ? lireVarint() : { 1: 8, 5: 4 }[type];
      if (longueur == null || longueur < 0 || longueur > o.length - i) return null;
      v = o.slice(i, i + longueur);
      i += longueur;
    }
    champs.set(Math.floor(cle / 8), { type, v });
  }
  return new MessageProto(champs);
}

// ---------- Morceaux Bluetooth ----------

/** Un message voyage précédé de sa longueur (2 octets) et découpé en morceaux. */
export const avecLongueur = (m) => coller(Uint8Array.of(m.length >> 8, m.length), m);

/** Recolle les morceaux reçus. Un silence de plus d'une seconde jette le début d'un message incomplet. */
export class Recollage {
  #tampon = new Uint8Array(0);
  #dernier = -Infinity;

  ajouter(morceau, maintenantMs) {
    if (maintenantMs - this.#dernier > 1000) this.#tampon = new Uint8Array(0);
    this.#dernier = maintenantMs;
    this.#tampon = coller(this.#tampon, morceau);
    const messages = [];
    while (this.#tampon.length >= 2) {
      const longueur = this.#tampon[0] * 256 + this.#tampon[1];
      if (longueur > 1024) this.#tampon = new Uint8Array(0); // plus grand que tout message de la voiture : décalé
      if (this.#tampon.length < 2 + longueur) break;
      messages.push(this.#tampon.slice(2, 2 + longueur));
      this.#tampon = this.#tampon.slice(2 + longueur);
    }
    return messages;
  }
}

// ---------- Clés ----------

/** Secret commun : ECDH, puis 16 premiers octets de SHA-1 (imposé par Tesla). `publique` : 04, x, y. */
export async function secretCommun(privee, publique) {
  const cle = await crypto.subtle.importKey('raw', publique, { name: 'ECDH', namedCurve: 'P-256' }, false, []);
  const x = await crypto.subtle.deriveBits({ name: 'ECDH', public: cle }, privee, 256);
  return (await empreinte('SHA-1', x)).slice(0, 16);
}

const ROLE_LECTURE_SEULE = 5; // ROLE_VEHICLE_MONITOR

/**
 * Demande d'ajout de la clé de la page, en lecture seule. La voiture attend ensuite une carte posée sur le lecteur de
 * la console et un accord sur son écran.
 */
export function demandeAjoutCle(clePublique) {
  const operation = message(16, // WhitelistOperation
    message(5, message(1, octets(1, clePublique)), entier(4, ROLE_LECTURE_SEULE)), // addKeyToWhitelistAndAddPermissions
    message(6, entier(1, 7))); // type de clé : téléphone Android
  return message(1, octets(2, operation), entier(3, 2)); // 2 = autorisé par la carte présentée
}

// ---------- Session chiffrée ----------

const T = { TYPE: 0, DOMAINE: 1, VIN: 2, EPOQUE: 3, EXPIRE: 4, COMPTEUR: 5, DEFI: 6, DRAPEAUX: 7, EMPREINTE: 8, ERREUR: 9 };
const AES_GCM_PERSONNALISE = 5;
const HMAC = 6;
const AES_GCM_REPONSE = 9;
const REPONSE_CHIFFREE = 2;
// L'état de conduite dépasse souvent la taille permise en Bluetooth (historique mensuel des kilomètres depuis 2026.44,
// navigation) : la voiture refuse alors (erreur 25). On accepte donc une réponse compressée (zlib). Ces deux drapeaux ne
// sont pas dans la documentation de Tesla, mais relevés par d'autres projets :
// https://github.com/teslamotors/vehicle-command/issues/547 et https://github.com/yoziru/tesla-ble/pull/142
export const REPONSE_COMPRESSEE = 8;
export const COMPRESSION_ACCEPTEE = 16;
const TAILLE_DECOMPRESSEE_MAX = 4096;
export const ERREUR_TROP_LONGUE = 25;
const DUREE_DEMANDE_S = 5;
const ERREURS_CLE = [3, 4]; // clé inconnue ou inactive
const ERREURS_SESSION = [5, 6, 15, 17, 26]; // signature, compteur, époque, délai dépassé, compteur répété

const etiquette = (tag, v) => coller(Uint8Array.of(tag, v.length), v);
const petit = (tag, v) => etiquette(tag, Uint8Array.of(v));
const grand = (tag, v) => etiquette(tag, Uint8Array.of(v >>> 24, v >>> 16, v >>> 8, v));
const FIN = Uint8Array.of(0xff);

/** Informations signées avec chaque message : suite de (étiquette, longueur, valeur). */
export const metaDemande = (domaine, vin, epoque, expire, compteur, drapeaux) => coller(petit(T.TYPE, AES_GCM_PERSONNALISE), petit(T.DOMAINE, domaine),
  etiquette(T.VIN, texteEnOctets(vin)), etiquette(T.EPOQUE, epoque), grand(T.EXPIRE, expire), grand(T.COMPTEUR, compteur), grand(T.DRAPEAUX, drapeaux), FIN);
export const metaReponse = (domaine, vin, compteur, drapeaux, empreinteDemande, erreur) => coller(petit(T.TYPE, AES_GCM_REPONSE), petit(T.DOMAINE, domaine),
  etiquette(T.VIN, texteEnOctets(vin)), grand(T.COMPTEUR, compteur), grand(T.DRAPEAUX, drapeaux), etiquette(T.EMPREINTE, empreinteDemande), grand(T.ERREUR, erreur), FIN);

async function hmac(cle, o) {
  const k = await crypto.subtle.importKey('raw', cle, { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  return new Uint8Array(await crypto.subtle.sign('HMAC', k, o));
}
export const signatureSession = async (secret, vin, uuid, info) => hmac(await hmac(secret, texteEnOctets('session info')),
  coller(petit(T.TYPE, HMAC), etiquette(T.VIN, texteEnOctets(vin)), etiquette(T.DEFI, uuid), FIN, info));

/** AES-GCM ; `sens` : 'encrypt' ou 'decrypt'. La signature (16 octets) est à la fin du texte chiffré. */
export async function aes(sens, secret, nonce, meta, donnees) {
  const cle = await crypto.subtle.importKey('raw', secret, 'AES-GCM', false, [sens]);
  return new Uint8Array(await crypto.subtle[sens]({ name: 'AES-GCM', iv: nonce, additionalData: await empreinte('SHA-256', meta) }, cle, donnees));
}

/** Contenu d'une réponse compressée ; erreur si elle est abîmée ou trop grande. */
async function decompresser(o) {
  const morceaux = [];
  let total = 0;
  for (let l = new Blob([o]).stream().pipeThrough(new DecompressionStream('deflate')).getReader(), r; !(r = await l.read()).done;) {
    total += r.value.length;
    if (total > TAILLE_DECOMPRESSEE_MAX) throw new Error('réponse trop grande');
    morceaux.push(r.value);
  }
  return coller(...morceaux);
}

const IGNOREE = { type: 'ignoree' };
const INCONNUE = { type: 'cle-inconnue' };

/**
 * Session chiffrée avec l'écran de la voiture. `privee` : CryptoKey ECDH ; `publique` : 65 octets.
 * Une demande = { octets, adresse, uuid, empreinte }. Une réponse a un `type` :
 *   'session' (ouverte) | 'cle-inconnue' (à ajouter) | 'contenu' (+ octets) | 'refus' (+ erreur, rouvrir) | 'ignoree'
 */
export class SessionVoiture {
  #secret = null;
  #epoque = new Uint8Array(0);
  #compteur = 0;
  #zeroMs = 0; // heure du téléphone quand l'horloge de la voiture valait 0
  #recus = new Set(); // une réponse déjà vue est refusée
  #demandeDesRecus = null;

  constructor(vin, privee, publique, hasard) {
    Object.assign(this, { vin, privee, publique, hasard });
  }

  get prete() { return this.#secret != null; }
  fermer() { this.#secret = null; }

  #entete(adresse) { return coller(message(6, entier(1, ECRAN)), message(7, octets(2, adresse))); }

  /** Première demande de chaque connexion : la clé publique et l'horloge de la voiture. */
  demanderSession() {
    const adresse = this.hasard(16);
    const uuid = this.hasard(16);
    return { octets: proto(this.#entete(adresse), message(14, octets(1, this.publique)), octets(51, uuid)), adresse, uuid, empreinte: null };
  }

  /** `compression` : accepter une réponse compressée (demandes de données). */
  async chiffrer(contenu, maintenantMs, compression = false) {
    if (!this.prete) throw new Error('session fermée');
    const compteur = ++this.#compteur;
    const expire = Math.floor((maintenantMs - this.#zeroMs) / 1000) + DUREE_DEMANDE_S;
    const drapeaux = REPONSE_CHIFFREE | (compression ? COMPRESSION_ACCEPTEE : 0);
    const nonce = this.hasard(12);
    const sortie = await aes('encrypt', this.#secret, nonce, metaDemande(ECRAN, this.vin, this.#epoque, expire, compteur, drapeaux), contenu);
    const signature = sortie.slice(contenu.length);
    const adresse = this.hasard(16);
    const uuid = this.hasard(16);
    return {
      octets: proto(
        this.#entete(adresse),
        octets(10, sortie.slice(0, contenu.length)),
        message(13, message(1, octets(1, this.publique)),
          message(5, octets(1, this.#epoque), octets(2, nonce), entier(3, compteur), fixe32(4, expire), octets(5, signature))),
        octets(51, uuid),
        entier(52, drapeaux),
      ),
      adresse, uuid, empreinte: coller(Uint8Array.of(AES_GCM_PERSONNALISE), signature), // authentifie aussi la réponse
    };
  }

  /** Lit un message reçu, en réponse à `demande`. */
  async lire(recu, demande, maintenantMs) {
    const m = lireProto(recu);
    if (m?.message(7)?.entier(1) !== ECRAN || !pareils(m.message(6)?.octets(2), demande.adresse)) return IGNOREE;
    const pour = m.octets(50);
    if (pour?.length && !pareils(pour, demande.uuid)) return IGNOREE;
    const erreur = m.message(12)?.entier(2) ?? 0;

    const info = m.octets(15);
    if (info) {
      const s = lireProto(info);
      if (!s) return IGNOREE;
      if (s.entier(5) === 1) return INCONNUE;
      if (!(await this.#ouvrir(info, s, demande.uuid, m.message(13)?.message(6)?.octets(1), maintenantMs))) return IGNOREE;
      // une session jointe à un refus : à jour, il suffit de recommencer la demande
      return erreur === 0 ? { type: 'session' } : { type: 'refus', erreur, rouvrir: false };
    }
    if (ERREURS_CLE.includes(erreur)) return INCONNUE;
    const refus = { type: 'refus', erreur, rouvrir: ERREURS_SESSION.includes(erreur) };
    // « Trop longue » arrive sans contenu, avec une signature invérifiable : sans danger, elle fait seulement échouer la demande.
    if (erreur !== 0 && (!m.message(13) || (erreur === ERREUR_TROP_LONGUE && !m.octets(10)?.length))) return refus;

    // Une réponse non chiffrée n'est pas authentifiée : on ne l'accepte pas.
    const contenu = m.octets(10);
    const gcm = m.message(13)?.message(9);
    const nonce = gcm?.octets(1);
    const signature = gcm?.octets(3);
    if (!contenu || nonce?.length !== 12 || !signature || !this.prete || !demande.empreinte) return IGNOREE;
    const numero = gcm.entier(2) ?? 0;
    const drapeaux = m.entier(52) ?? 0;
    let clair;
    try {
      clair = await aes('decrypt', this.#secret, nonce, metaReponse(ECRAN, this.vin, numero, drapeaux, demande.empreinte, erreur), coller(contenu, signature));
    } catch {
      return IGNOREE;
    }
    if (this.#demandeDesRecus !== demande) {
      this.#recus.clear();
      this.#demandeDesRecus = demande;
    }
    if (this.#recus.has(numero)) return IGNOREE;
    this.#recus.add(numero);
    if (erreur !== 0) return refus;
    if (!(drapeaux & REPONSE_COMPRESSEE)) return { type: 'contenu', octets: clair };
    try {
      return { type: 'contenu', octets: await decompresser(clair) }; // seulement une fois l'authenticité vérifiée
    } catch {
      return IGNOREE;
    }
  }

  /** Vérifie l'authenticité de la session envoyée par la voiture, puis l'adopte. */
  async #ouvrir(info, s, uuid, signature, maintenantMs) {
    const epoque = s.octets(3);
    let secret;
    try {
      secret = await secretCommun(this.privee, s.octets(2));
    } catch {
      return false;
    }
    if (!epoque || !pareils(signature, await signatureSession(secret, this.vin, uuid, info))) return false;
    const compteur = s.entier(1) ?? 0;
    // Même époque : le compteur ne recule jamais (la voiture refuse un numéro déjà utilisé).
    this.#compteur = pareils(this.#secret, secret) && pareils(this.#epoque, epoque) ? Math.max(this.#compteur, compteur) : compteur;
    this.#secret = secret;
    this.#epoque = epoque;
    this.#zeroMs = maintenantMs - (s.fixe32(4) ?? 0) * 1000;
    return true;
  }
}

// ---------- Présence (sans clé, sans garder la voiture éveillée) ----------

/** Demande à la partie sécurité si quelqu'un est à bord. Lisible sans clé ; ne réveille pas l'écran. */
export function demanderPresence(hasard) {
  const adresse = hasard(16);
  return { octets: proto(message(6, entier(1, SECURITE)), message(7, octets(2, adresse)), message(10, message(1, entier(1, 0))), octets(51, hasard(16))), adresse };
}

/** true : quelqu'un à bord ; false : personne ; null : autre message. */
export function lirePresence(recu, demande) {
  const m = lireProto(recu);
  if (!m || !pareils(m.message(6)?.octets(2), demande.adresse)) return null;
  const etat = m.message(10)?.message(1);
  return etat ? etat.entier(4) === 2 : null;
}

// ---------- Données de la voiture ----------

export const CONDUITE = 4;
export const CHARGE = 2;
export const CLIMAT = 3;

/** Action → vehicleAction → getVehicleData → (conduite, charge ou climatisation). */
export const demandeDonnees = (quoi) => message(2, message(1, message(quoi)));

const RAPPORTS = [[2, 'P'], [3, 'R'], [4, 'N'], [5, 'D']];

/** Réponse de la voiture → valeurs présentes seulement ; null si elle est illisible ou refusée. `navigation` : null sans destination. */
export function lireDonneesVoiture(recu) {
  const r = lireProto(recu);
  if (!r || r.message(1)?.entier(1) === 2) return null; // 2 = OPERATIONSTATUS_ERROR
  const v = r.message(2);
  if (!v) return null;
  const d = {};
  const mettre = (nom, valeur) => { if (valeur != null) d[nom] = valeur; };
  mettre('batteriePct', v.message(3)?.entier(114));
  const chauffage = v.message(4)?.entier(122);
  if (chauffage != null) d.chauffageBatterie = chauffage !== 0;
  const c = v.message(5);
  if (c) {
    mettre('puissanceKw', c.entier(103));
    const rapport = c.message(1);
    mettre('rapport', rapport && RAPPORTS.find(([n]) => rapport.present(n))?.[1]);
    d.navigation = navigationVoiture(c);
  }
  return d;
}

/**
 * L'état de conduite décrit toute la navigation : ce qui manque n'existe plus. Une position seule ne suffit pas à
 * conclure qu'un trajet est en cours : il faut aussi un nom ou une distance restante.
 * Le tracé n'est pas fourni par la voiture : la page le calcule (itineraire.js).
 */
function navigationVoiture(c) {
  const miles = c.flottant(9);
  const nom = c.texte(7) || (miles > 0 ? 'Destination' : null);
  if (!nom) return null;
  const p = c.message(12);
  const lat = p?.flottant(1);
  const lon = p?.flottant(2);
  return {
    destinationNom: nom,
    destinationPos: lat != null && lon != null && (lat !== 0 || lon !== 0) ? { lat, lon } : null,
    minutesArrivee: c.flottant(8),
    kmArrivee: miles == null ? null : miles * MILE_KM,
    retardTraficMin: c.flottant(10),
    batterieArriveePct: c.flottant(11),
  };
}

/**
 * Données lues → champs attendus par le tableau de bord (voir src/sources/tesla.js). `trace` : itinéraire calculé.
 * Sans destination, les champs de navigation sont remis à null, pour fermer la carte.
 */
export function versTableau(d, trace, t) {
  const r = { t };
  if ('puissanceKw' in d) r.powerKw = d.puissanceKw;
  if ('batteriePct' in d) r.batteryPct = d.batteriePct;
  for (const c of ['chauffageBatterie', 'rapport']) if (c in d) r[c] = d[c];
  if ('navigation' in d) {
    for (const c of ['destinationNom', 'destinationPos', 'minutesArrivee', 'kmArrivee', 'retardTraficMin', 'batterieArriveePct']) r[c] = d.navigation?.[c] ?? null;
    r.trace = d.navigation ? trace : null;
  }
  return r;
}
