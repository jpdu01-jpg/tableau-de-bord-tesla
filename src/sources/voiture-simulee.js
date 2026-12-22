// Fausse voiture Bluetooth, pour la démo (bluetooth/?demo=1) et les tests : elle répond comme la vraie, avec le même
// chiffrement. Elle prend la place de navigator.bluetooth. Ne sert jamais avec une vraie voiture.
import {
  COMPRESSION_ACCEPTEE, DEPUIS_VOITURE, ERREUR_TROP_LONGUE, REPONSE_COMPRESSEE, CONDUITE, CHARGE, CLIMAT, Recollage, aes, avecLongueur, coller, entier, fixe32, lireProto, message,
  metaDemande, metaReponse, nomBluetooth, octets, proto, secretCommun, signatureSession,
} from '../lib/voiture.js';

const hasard = (n) => crypto.getRandomValues(new Uint8Array(n));
const flottant = (champ, v) => fixe32(champ, new DataView(new Float32Array([v]).buffer).getUint32(0, true));
const TAILLE_MAX = 350; // comme la vraie : au-delà, elle refuse de répondre
const compresser = async (o) => new Uint8Array(await new Response(new Blob([o]).stream().pipeThrough(new CompressionStream('deflate'))).arrayBuffer());
const RAPPORT = { P: 2, R: 3, N: 4, D: 5 };

/** `lireEtat()` : { rapport, puissanceKw, batteriePct, chauffage, destination: { nom, lat, lon, minutes, km, retard, batterie } }. */
export async function voitureSimulee(vin, lireEtat, { cleConnue = false, delaiCarteMs = 2500 } = {}) {
  const cles = await crypto.subtle.generateKey({ name: 'ECDH', namedCurve: 'P-256' }, false, ['deriveBits']);
  const publique = new Uint8Array(await crypto.subtle.exportKey('raw', cles.publicKey));
  const epoque = hasard(16);
  const debut = Date.now() - 1000000;
  const appareil = new EventTarget();
  const depuis = new EventTarget();
  const recollage = new Recollage();
  let connue = cleConnue;
  let compteur = 0;
  let connecte = false;

  const repondre = (m) => {
    const o = avecLongueur(m);
    for (let i = 0; i < o.length; i += 20) {
      depuis.value = new DataView(o.slice(i, i + 20).buffer);
      depuis.dispatchEvent(new Event('characteristicvaluechanged'));
    }
  };

  async function traiter(recu) {
    const m = lireProto(recu);
    if (m.message(1)) { // demande d'ajout de clé : la « carte » est posée un peu plus tard
      setTimeout(() => { connue = true; }, delaiCarteMs);
      return;
    }
    const uuid = m.octets(51);
    const entete = coller(message(6, octets(2, m.message(7).octets(2))), message(7, entier(1, 3)));
    const demandeSession = m.message(14);
    if (demandeSession) {
      const horloge = Math.floor((Date.now() - debut) / 1000);
      const info = connue ? proto(entier(1, compteur), octets(2, publique), octets(3, epoque), fixe32(4, horloge)) : entier(5, 1);
      const secret = await secretCommun(cles.privateKey, demandeSession.octets(1));
      repondre(proto(entete, message(13, message(6, octets(1, await signatureSession(secret, vin, uuid, info)))), octets(15, info), octets(50, uuid)));
      return;
    }
    const signature = m.message(13);
    const g = signature.message(5);
    const numero = g.entier(3);
    if (numero <= compteur) return; // rejouée
    const secret = await secretCommun(cles.privateKey, signature.message(1).octets(1));
    const clair = await aes('decrypt', secret, g.octets(2), metaDemande(3, vin, epoque, g.fixe32(4), numero, m.entier(52)), coller(m.octets(10), g.octets(5)));
    compteur = numero;
    const demande = lireProto(clair).message(2).message(1);
    let reponse = donnees([CONDUITE, CHARGE, CLIMAT].find((c) => demande.present(c)), lireEtat());
    const comprimee = Boolean(m.entier(52) & COMPRESSION_ACCEPTEE) && reponse.length > 100;
    if (comprimee) reponse = await compresser(reponse);
    if (reponse.length > TAILLE_MAX) {
      repondre(proto(entete, message(12, entier(1, 2), entier(2, ERREUR_TROP_LONGUE)), message(13, message(9, octets(1, hasard(12)), entier(2, 1), octets(3, hasard(16)))), octets(50, uuid)));
      return;
    }
    const drapeaux = comprimee ? REPONSE_COMPRESSEE : 0;
    const nonce = hasard(12);
    const s = await aes('encrypt', secret, nonce, metaReponse(3, vin, 1, drapeaux, coller(Uint8Array.of(5), g.octets(5)), 0), reponse);
    repondre(proto(entete, octets(10, s.slice(0, reponse.length)),
      message(13, message(9, octets(1, nonce), entier(2, 1), octets(3, s.slice(reponse.length)))), octets(50, uuid), entier(52, drapeaux)));
  }

  const vers = {
    async writeValueWithResponse(morceau) {
      if (!connecte) throw new Error('déconnectée');
      for (const m of recollage.ajouter(morceau, Date.now())) traiter(m);
    },
  };
  depuis.startNotifications = async () => depuis;
  const service = { getCharacteristic: async (uuid) => (uuid === DEPUIS_VOITURE ? depuis : vers) };
  appareil.name = await nomBluetooth(vin);
  appareil.gatt = {
    connect: async () => { connecte = true; return { getPrimaryService: async () => service }; },
    disconnect: () => { connecte = false; },
  };
  return { requestDevice: async () => appareil };
}

function donnees(quoi, e) {
  if (quoi === CHARGE) return message(2, message(3, entier(114, Math.round(e.batteriePct))));
  if (quoi === CLIMAT) return message(2, message(4, entier(122, e.chauffage ? 1 : 0)));
  const d = e.destination;
  return message(2, message(5,
    message(1, message(RAPPORT[e.rapport])), entier(103, Math.round(e.puissanceKw)),
    // champ 21 : kilomètres par mois, ce qui rend la vraie réponse trop longue
    ...Array.from({ length: 24 }, (_, i) => message(21, octets(1, new TextEncoder().encode(`2025-${String(1 + (i % 12)).padStart(2, '0')}`)), flottant(3, 500 + i))),
    ...(d ? [octets(7, new TextEncoder().encode(d.nom)), flottant(8, d.minutes), flottant(9, d.km / 1.609344), flottant(10, d.retard),
      flottant(11, d.batterie), message(12, flottant(1, d.lat), flottant(2, d.lon))] : [])));
}
