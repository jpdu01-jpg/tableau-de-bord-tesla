// Clés et messages d'exemple publiés par Tesla (protocol.md) : ils ne servent qu'aux tests.
import { test, testAttendu, egal, proche, vrai } from './harness.js';
import {
  CONDUITE, Recollage, SessionVoiture, aes, avecLongueur, coller, demandeAjoutCle, demandeDonnees, demanderPresence, entier,
  fixe32, hex, lireDonneesVoiture, lirePresence, lireProto, message, nomBluetooth, octets, proto, secretCommun, vinValide, versTableau,
} from '../src/lib/voiture.js';
import { SourceVoiture } from '../src/sources/voiture.js';
import { voitureSimulee } from '../src/sources/voiture-simulee.js';

const o = (h) => Uint8Array.from(h.match(/../g), (x) => parseInt(x, 16));
const vin = '5YJ30123456789ABC';
const publiqueApp = o('04b2b6bc68c2da0665ce656815594996c62394edd8bea905fe781a754fe6a845a714330902f225e9269d466e05b349981fda9d85cc23c6fb444aa73b629105dc6e');
const publiqueVoiture = o('04c7a1f47138486aa4729971494878d33b1a24e39571f748a6e16c5955b3d877d3a6aaa0e955166474af5d32c410f439a2234137ad1bb085fd4e8813c958f11d97');
const b64 = (u) => btoa(String.fromCharCode(...u)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=/g, '');
const cleApp = await crypto.subtle.importKey('jwk', {
  kty: 'EC', crv: 'P-256', d: b64(o('2538CDC29A97C19C1E99A637D6CF4F8C970C118B56EDE1E6323E6D162C4B30DB')), x: b64(publiqueApp.slice(1, 33)), y: b64(publiqueApp.slice(33)),
}, { name: 'ECDH', namedCurve: 'P-256' }, false, ['deriveBits']);
const secret = o('1b2fce19967b79db696f909cff89ea9a');
const adresse = o('2c907bd76c640d360b3027dc7404efde');
const uuid = o('1588d5a30eabc6f8fc9a951b11f6fd11');
const nonce = o('dbf79447fa156674dae1caed');
const infoSession = o('0806124104c7a1f47138486aa4729971494878d33b1a24e39571f748a6e16c5955b3d877d3a6aaa0e955166474af5d32c410f439a2234137ad1bb085fd4e8813c958f11d971a104c463f9cc0d3d26906e982ed224adde6255a0a0000');
const signature = o('996c1fe38331be138f8039c194b14db2198846ed7d8251e6749284d7b32ea002');

const session = (...hasard) => new SessionVoiture(vin, cleApp, publiqueApp, () => hasard.shift());
const entete = coller(message(6, octets(2, adresse)), message(7, entier(1, 3)));
const reponseSession = ({ sig = signature, info = infoSession, pour = uuid } = {}) =>
  proto(entete, message(13, message(6, octets(1, sig))), octets(15, info), octets(50, pour));
/** Session ouverte (heure de la voiture : 2650 s), puis commande d'exemple chiffrée. */
async function ouverte(compression = false) {
  const s = session(adresse, uuid, nonce, adresse, uuid);
  egal((await s.lire(reponseSession(), s.demanderSession(), 0)).type, 'session');
  return [s, await s.chiffrer(o('120452020801'), 0, compression)];
}

await testAttendu('voiture : nom Bluetooth et VIN', async () => {
  vrai(/^S[0-9a-f]{16}C$/.test(await nomBluetooth(vin)));
  vrai(vinValide(vin) && !vinValide('5YJ3O123456789ABC') && !vinValide('5YJ3'));
});
await testAttendu('voiture : secret commun de l\'exemple Tesla', async () => egal(hex(await secretCommun(cleApp, publiqueVoiture)), hex(secret)));
await testAttendu('voiture : session authentique acceptée, falsifiée refusée', async () => {
  const s = session(adresse, uuid);
  const d = s.demanderSession();
  egal((await s.lire(reponseSession({ sig: signature.with(0, 0) }), d, 0)).type, 'ignoree');
  egal((await s.lire(reponseSession({ pour: adresse }), d, 0)).type, 'ignoree'); // réponse à une autre demande
  vrai(!s.prete);
  egal((await s.lire(reponseSession(), d, 0)).type, 'session');
  vrai(s.prete);
});
await testAttendu('voiture : clé pas encore acceptée', async () => {
  const s = session(adresse, uuid);
  egal((await s.lire(reponseSession({ info: entier(5, 1) }), s.demanderSession(), 0)).type, 'cle-inconnue');
});
await testAttendu('voiture : commande chiffrée identique à l\'exemple Tesla', async () => {
  const m = lireProto((await ouverte())[1].octets);
  egal(hex(m.octets(10)), '38038e8c0f2e');
  const g = m.message(13).message(5);
  egal(hex(g.octets(5)), 'c228e0ff64991481db3a7bbc133696c5');
  egal(g.entier(3), 7);
  egal(g.fixe32(4), 2655);
  egal(m.entier(52), 2);
  egal(hex(m.message(13).message(1).octets(1)), hex(publiqueApp));
});

/** Réponse chiffrée comme le fait la voiture (informations signées écrites à la main, sans réutiliser le code testé). */
async function chiffree(clair, d, numero = 1, drapeaux = 0) {
  const iv = new Uint8Array(12).fill(numero);
  const meta = o(`0001090101030211${hex(new TextEncoder().encode(vin))}0504${numero.toString(16).padStart(8, '0')}0704${drapeaux.toString(16).padStart(8, '0')}0811${hex(d.empreinte)}090400000000ff`);
  const s = await aes('encrypt', secret, iv, meta, clair);
  return proto(entete, octets(10, s.slice(0, clair.length)), message(13, message(9, octets(1, iv), entier(2, numero), octets(3, s.slice(clair.length)))), octets(50, uuid), entier(52, drapeaux));
}
await testAttendu('voiture : réponse déchiffrée une seule fois', async () => {
  const [s, d] = await ouverte();
  const r = await chiffree(Uint8Array.of(1, 2, 3), d);
  egal(hex((await s.lire(r, d, 0)).octets), '010203');
  egal((await s.lire(r, d, 0)).type, 'ignoree'); // rejouée
  const abimee = await chiffree(Uint8Array.of(1), d, 2);
  abimee[abimee.length - 20] ^= 1;
  egal((await s.lire(abimee, d, 0)).type, 'ignoree');
});
// « 0102 » répété 40 fois, compressé par zlib (Python)
const COMPRESSE = o('789c636462a42a040013380079');
await testAttendu('voiture : réponse compressée, seulement si elle est authentique', async () => {
  const [s, d] = await ouverte(true);
  egal(lireProto(d.octets).entier(52), 18); // chiffrée + compression acceptée
  egal(hex((await s.lire(await chiffree(COMPRESSE, d, 1, 8), d, 0)).octets), '0102'.repeat(40));
  egal(hex((await s.lire(await chiffree(COMPRESSE, d, 2, 0), d, 0)).octets), hex(COMPRESSE)); // non annoncée : rendue telle quelle
  egal((await s.lire(await chiffree(COMPRESSE.slice(0, 8), d, 3, 8), d, 0)).type, 'ignoree'); // tronquée
  const trafiquee = await chiffree(COMPRESSE, d, 4, 0);
  egal((await s.lire(coller(trafiquee, entier(52, 8)), d, 0)).type, 'ignoree'); // drapeau ajouté après coup
});
await testAttendu('voiture : réponse trop longue signalée, malgré sa signature invérifiable', async () => {
  const [s, d] = await ouverte();
  const refus = (n, ...plus) => s.lire(proto(entete, message(12, entier(1, 2), entier(2, n)), message(13, message(9, octets(1, new Uint8Array(12)), entier(2, 1), octets(3, new Uint8Array(16)))), octets(50, uuid), ...plus), d, 0);
  const r = await refus(25);
  egal(r.type, 'refus');
  egal(r.erreur, 25);
  egal(r.rouvrir, false);
  egal((await refus(9)).type, 'ignoree'); // les autres refus signés doivent être authentiques
});
await testAttendu('voiture : refus, et réponse non chiffrée', async () => {
  const [s, d] = await ouverte();
  const refus = (n) => s.lire(proto(entete, message(12, entier(1, 2), entier(2, n)), octets(50, uuid)), d, 0);
  egal((await refus(3)).type, 'cle-inconnue');
  egal((await refus(15)).rouvrir, true);
  egal((await refus(1)).rouvrir, false);
  egal((await s.lire(proto(entete, octets(10, Uint8Array.of(1)), octets(50, uuid)), d, 0)).type, 'ignoree');
});
test('voiture : la clé demandée est en lecture seule', () => {
  const op = lireProto(demandeAjoutCle(publiqueApp)).message(1);
  egal(op.entier(3), 2);
  const ajout = op.message(2).message(16).message(5);
  egal(ajout.entier(4), 5); // ROLE_VEHICLE_MONITOR
  egal(hex(ajout.message(1).octets(1)), hex(publiqueApp));
});
test('voiture : morceaux recollés', () => {
  const r = new Recollage();
  const m = avecLongueur(new Uint8Array(300).map((_, i) => i));
  egal(r.ajouter(m.slice(0, 100), 0).length, 0);
  egal(r.ajouter(coller(m.slice(100), avecLongueur(Uint8Array.of(9))), 50).map((x) => x.length).join(), '300,1');
  r.ajouter(m.slice(0, 100), 100);
  egal(r.ajouter(avecLongueur(Uint8Array.of(7)), 5000).length, 1); // le début perdu est oublié
});
test('voiture : présence à bord', () => {
  const un = new Uint8Array(16).fill(1);
  const d = demanderPresence((n) => new Uint8Array(n).fill(1));
  const r = (p) => proto(message(6, octets(2, un)), message(10, message(1, entier(4, p))));
  egal(lirePresence(r(2), d), true);
  egal(lirePresence(r(1), d), false);
  egal(lirePresence(Uint8Array.of(8, 1), d), null);
});

const f = (champ, v) => fixe32(champ, new DataView(new Float32Array([v]).buffer).getUint32(0, true));
test('voiture : état de conduite avec destination', () => {
  egal(hex(demandeDonnees(CONDUITE)), '12040a022200');
  const d = lireDonneesVoiture(message(2, message(5, message(1, message(5)), entier(103, -12), octets(7, new TextEncoder().encode('Électra Auxerre')),
    f(8, 42), f(9, 50), f(10, 3), f(11, 28), message(12, f(1, 47.7986), f(2, 3.5672)))));
  egal(d.rapport, 'D');
  egal(d.puissanceKw, -12);
  const n = d.navigation;
  egal(n.destinationNom, 'Électra Auxerre');
  proche(n.kmArrivee, 80.47, 0.01);
  egal(n.minutesArrivee, 42);
  proche(n.destinationPos.lat, 47.7986, 1e-5);
  proche(n.destinationPos.lon, 3.5672, 1e-5);
  egal(n.batterieArriveePct, 28);
  egal(n.retardTraficMin, 3);
});
test('voiture : destination supprimée, batterie, chauffage, refus', () => {
  egal(lireDonneesVoiture(message(2, message(5, message(1, message(2)), message(12, f(1, 45), f(2, 4))))).navigation, null); // la position reste
  const c = lireDonneesVoiture(message(2, message(3, entier(114, 71))));
  egal(c.batteriePct, 71);
  vrai(!('navigation' in c)); // la charge ne touche pas à la navigation
  egal(lireDonneesVoiture(message(2, message(4, entier(122, 1)))).chauffageBatterie, true);
  egal(lireDonneesVoiture(message(1, entier(1, 2))), null);
});

await testAttendu('voiture simulée : ajout de la clé, puis lecture complète', async () => {
  const etat = { rapport: 'D', puissanceKw: -8, batteriePct: 64, chauffage: true, destination: { nom: 'Lyon', lat: 45.76, lon: 4.83, minutes: 60, km: 100, retard: 2, batterie: 20 } };
  const paire = await crypto.subtle.generateKey({ name: 'ECDH', namedCurve: 'P-256' }, false, ['deriveBits']);
  const cle = async () => ({ privee: paire.privateKey, publique: new Uint8Array(await crypto.subtle.exportKey('raw', paire.publicKey)) });
  const recu = {};
  const etats = [];
  let s;
  await new Promise((ok, echec) => {
    setTimeout(() => echec(new Error(`trop long, états : ${etats.join()}`)), 15000);
    const surEtat = () => {
      if (etats.at(-1) !== s.etat) etats.push(s.etat);
      if (s.etat === 'cle' && !etats.demande) { etats.demande = true; s.demanderAjoutCle(); }
    };
    const surDonnees = (d) => { Object.assign(recu, d); if (recu.navigation && 'batteriePct' in recu && 'chauffageBatterie' in recu) ok(); };
    voitureSimulee(vin, () => etat, { delaiCarteMs: 100 }).then((bluetooth) => {
      s = new SourceVoiture({ vin, bluetooth, cle, surEtat, surDonnees });
      return s.choisir();
    }).catch(echec);
  }).finally(() => s?.arreter());
  egal(etats.join(), 'recherche,cle,connectee,eteinte');
  egal(recu.batteriePct, 64);
  egal(recu.puissanceKw, -8);
  egal(recu.navigation.destinationNom, 'Lyon');
  proche(recu.navigation.kmArrivee, 100, 0.01);
});

test('voiture : données pour le tableau de bord', () => {
  const pos = { lat: 48, lon: 2 };
  const trace = [pos, pos];
  egal(JSON.stringify(versTableau({ batteriePct: 80 }, trace, 5)), JSON.stringify({ t: 5, batteryPct: 80 })); // ne touche pas à la navigation
  const r = versTableau({ puissanceKw: -12, rapport: 'D', navigation: { destinationNom: 'Auxerre', destinationPos: pos, kmArrivee: 10 } }, trace, 5);
  egal(r.powerKw, -12);
  egal(r.rapport, 'D');
  egal(r.kmArrivee, 10);
  egal(r.minutesArrivee, null);
  egal(r.trace, trace);
  const fin = versTableau({ navigation: null }, trace, 5); // destination supprimée
  egal(fin.destinationPos, null);
  egal(fin.trace, null);
});
