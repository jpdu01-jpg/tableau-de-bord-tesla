// Sauvegarde de l'historique des trajets pour Cloudflare Workers + D1 (à copier-coller dans l'éditeur du Worker,
// voir relais/LISEZMOI.md, partie « Sauvegarde des trajets »).
//
// Pourquoi : l'historique est rangé dans Safari, sur le téléphone seulement. Ce Worker en garde une copie dans une
// petite base de données Cloudflare (D1, gratuite) : rien n'est perdu si Safari est vidé, et l'historique peut être
// récupéré sur un autre appareil (Mac, iPad).
//
// Sécurité : contrairement au relais Teslemetry, ce Worker GARDE des données personnelles (heures, destinations).
//   - Chaque requête doit porter le mot de passe (en-tête « Authorization: Bearer … »). Il n'est PAS dans ce code :
//     il est enregistré dans Cloudflare comme secret du Worker (MOT_DE_PASSE) et saisi dans les Réglages de l'app.
//   - Seules les pages de l'app sont acceptées (ORIGINES). Adresses : /trajets (lire, enregistrer, supprimer) et
//     /supprimes (liste des trajets supprimés, pour que les autres appareils les retirent aussi).
//   - /transfert : passage des réglages du planificateur d'un appareil à un autre (QR code). L'appareil qui reçoit
//     n'a pas encore le mot de passe : il dépose seulement sa clé publique et reçoit un code valable 10 minutes.
//     L'appareil déjà réglé (avec le mot de passe) dépose les réglages CHIFFRÉS pour cette clé : ce Worker ne peut
//     pas les lire. Le paquet est effacé dès qu'il est récupéré (une seule fois).
//
// Liaisons à configurer dans Cloudflare (Settings → Bindings / Variables and Secrets) :
//   DB           → la base D1 « trajets »
//   MOT_DE_PASSE → secret (type « Secret »)

const ORIGINES = ['https://jpdu01-jpg.github.io', 'http://localhost:8173'];
const TAILLE_MAX_OCTETS = 1_000_000; // un envoi raisonnable fait quelques dizaines de Ko

// La table est créée au premier appel : rien à saisir dans la console D1. Un trajet = une ligne, identifiée par son
// heure de départ ; le résumé complet est gardé tel quel (texte JSON), pour suivre les évolutions de l'app.
const CREER_TABLE = 'CREATE TABLE IF NOT EXISTS trajets (debut INTEGER PRIMARY KEY, fin INTEGER NOT NULL, donnees TEXT NOT NULL)';
// Trajets supprimés : on garde leur heure de départ, pour qu'un appareil qui en a encore une copie ne les renvoie pas.
const CREER_SUPPRIMES = 'CREATE TABLE IF NOT EXISTS supprimes (debut INTEGER PRIMARY KEY)';
// Ajoute ou met à jour tous les trajets reçus en UNE requête (l'offre gratuite limite le nombre de requêtes par appel).
// Une version plus ancienne d'un trajet (fin plus tôt) ne remplace jamais une plus récente.
const ENREGISTRER = `INSERT INTO trajets (debut, fin, donnees)
  SELECT json_extract(value, '$.debut'), json_extract(value, '$.fin'), value FROM json_each(?1) WHERE true
  ON CONFLICT (debut) DO UPDATE SET fin = excluded.fin, donnees = excluded.donnees WHERE excluded.fin >= trajets.fin`;
// Supprime les trajets reçus (liste d'heures de départ) et les note comme supprimés, en deux requêtes.
const NOTER_SUPPRIMES = 'INSERT OR IGNORE INTO supprimes (debut) SELECT value FROM json_each(?1)';
const SUPPRIMER = 'DELETE FROM trajets WHERE debut IN (SELECT value FROM json_each(?1))';
// Transferts de réglages en attente (code à 8 caractères, clé publique de l'appareil qui reçoit, paquet chiffré).
const CREER_TRANSFERTS = 'CREATE TABLE IF NOT EXISTS transferts (code TEXT PRIMARY KEY, cle TEXT NOT NULL, paquet TEXT, expire INTEGER NOT NULL)';
const DUREE_TRANSFERT_MS = 10 * 60 * 1000;
const TRANSFERTS_MAX = 10; // transferts en attente en même temps (limite les abus, puisque la création est sans mot de passe)
const ALPHABET = '23456789ABCDEFGHJKMNPQRSTUVWXYZ'; // ni 0/O ni 1/I/L : se lit et se tape sans erreur

function nouveauCode() {
  let code = '';
  while (code.length < 8) {
    for (const o of crypto.getRandomValues(new Uint8Array(16))) {
      if (o < 248 && code.length < 8) code += ALPHABET[o % 31]; // 248 = 8 × 31 : chaque caractère a la même chance
    }
  }
  return code;
}

// Réponses des adresses /transfert, /transfert/CODE et /transfert/CODE/cle.
async function transfert(requete, env, chemin, json) {
  await env.DB.prepare(CREER_TRANSFERTS).run();
  const maintenant = Date.now();
  await env.DB.prepare('DELETE FROM transferts WHERE expire < ?1').bind(maintenant).run();
  const [, , code, cle] = chemin.split('/');

  // 1. L'appareil qui reçoit dépose sa clé publique (sans mot de passe) et obtient un code.
  if (!code) {
    if (requete.method !== 'POST') return json({ erreur: 'Méthode refusée' }, 405);
    let corps;
    try { corps = JSON.parse(await requete.text()); } catch { return json({ erreur: 'Données illisibles' }, 400); }
    if (!corps || typeof corps.cle !== 'string' || !/^[A-Za-z0-9_-]{80,100}$/.test(corps.cle)) return json({ erreur: 'Clé publique attendue' }, 400);
    const { n } = await env.DB.prepare('SELECT COUNT(*) AS n FROM transferts').first();
    if (n >= TRANSFERTS_MAX) return json({ erreur: 'Trop de transferts en attente : réessayer dans 10 minutes' }, 429);
    const nouveau = nouveauCode(), expire = maintenant + DUREE_TRANSFERT_MS;
    await env.DB.prepare('INSERT INTO transferts (code, cle, expire) VALUES (?1, ?2, ?3)').bind(nouveau, corps.cle, expire).run();
    return json({ code: nouveau, expire });
  }
  if (!/^[2-9A-HJKMNP-Z]{8}$/.test(code) || (cle && cle !== 'cle')) return json({ erreur: 'Adresse inconnue' }, 404);
  const ligne = await env.DB.prepare('SELECT cle, paquet FROM transferts WHERE code = ?1').bind(code).first();
  if (!ligne) return json({ erreur: 'Code inconnu ou expiré' }, 404);

  // 2. L'appareil qui reçoit demande s'il y a un paquet (sans mot de passe) : il est rendu une seule fois.
  if (!cle && requete.method === 'GET') {
    if (!ligne.paquet) return json({ attente: true });
    await env.DB.prepare('DELETE FROM transferts WHERE code = ?1').bind(code).run();
    return json({ paquet: JSON.parse(ligne.paquet) });
  }

  // 3. L'appareil déjà réglé (avec le mot de passe) lit la clé publique puis dépose le paquet chiffré.
  if (!(await motDePasseValide(requete, env.MOT_DE_PASSE))) return json({ erreur: 'Mot de passe refusé' }, 401);
  if (ligne.paquet) return json({ erreur: 'Ce code a déjà servi' }, 409);
  if (cle) return requete.method === 'GET' ? json({ cle: ligne.cle }) : json({ erreur: 'Méthode refusée' }, 405);
  if (requete.method !== 'PUT') return json({ erreur: 'Méthode refusée' }, 405);
  const texte = await requete.text();
  if (texte.length > 20000) return json({ erreur: 'Envoi trop gros' }, 413);
  try { JSON.parse(texte); } catch { return json({ erreur: 'Données illisibles' }, 400); }
  await env.DB.prepare('UPDATE transferts SET paquet = ?1 WHERE code = ?2 AND paquet IS NULL').bind(texte, code).run();
  return json({ envoye: true });
}

async function motDePasseValide(requete, attendu) {
  const recu = (requete.headers.get('Authorization') || '').replace(/^Bearer /, '');
  // Comparaison à durée constante (des empreintes de même longueur) : ne laisse pas deviner le mot de passe.
  const empreinte = async (t) => new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(t)));
  const [a, b] = await Promise.all([empreinte(recu), empreinte(attendu)]);
  return recu.length > 0 && crypto.subtle.timingSafeEqual(a, b);
}

export default {
  async fetch(requete, env) {
    const origine = requete.headers.get('Origin');
    if (!ORIGINES.includes(origine)) return new Response('Origine refusée', { status: 403 });
    const cors = { 'Access-Control-Allow-Origin': origine, Vary: 'Origin' };
    const json = (donnees, status = 200) =>
      new Response(JSON.stringify(donnees), { status, headers: { ...cors, 'Content-Type': 'application/json', 'Cache-Control': 'no-store' } });

    if (requete.method === 'OPTIONS') {
      return new Response(null, { status: 204, headers: {
        ...cors, 'Access-Control-Allow-Methods': 'GET, PUT, DELETE, POST', 'Access-Control-Allow-Headers': 'Authorization, Content-Type', 'Access-Control-Max-Age': '86400',
      } });
    }
    if (!env.DB || !env.MOT_DE_PASSE) return json({ erreur: 'Worker incomplet : relier la base D1 (DB) et le secret MOT_DE_PASSE' }, 500);
    const chemin = new URL(requete.url).pathname;
    if (chemin === '/transfert' || chemin.startsWith('/transfert/')) return transfert(requete, env, chemin, json);
    if (chemin !== '/trajets' && chemin !== '/supprimes') return json({ erreur: 'Adresse inconnue' }, 404);
    if (!(await motDePasseValide(requete, env.MOT_DE_PASSE))) return json({ erreur: 'Mot de passe refusé' }, 401);

    await env.DB.batch([env.DB.prepare(CREER_TABLE), env.DB.prepare(CREER_SUPPRIMES)]);

    if (chemin === '/supprimes') {
      if (requete.method !== 'GET') return json({ erreur: 'Méthode refusée' }, 405);
      const { results } = await env.DB.prepare('SELECT debut FROM supprimes').all();
      return json(results.map((r) => r.debut));
    }

    if (requete.method === 'GET') {
      const { results } = await env.DB.prepare('SELECT donnees FROM trajets ORDER BY debut DESC').all();
      return json(results.map((r) => JSON.parse(r.donnees)));
    }
    if (requete.method === 'PUT') {
      const texte = await requete.text();
      if (texte.length > TAILLE_MAX_OCTETS) return json({ erreur: 'Envoi trop gros' }, 413);
      let trajets;
      try {
        trajets = JSON.parse(texte);
      } catch {
        return json({ erreur: 'Données illisibles' }, 400);
      }
      if (!Array.isArray(trajets)) return json({ erreur: 'Une liste de trajets est attendue' }, 400);
      const { results } = await env.DB.prepare('SELECT debut FROM supprimes').all();
      const supprimes = new Set(results.map((r) => r.debut));
      // trajets supprimés ignorés : un autre appareil peut encore en avoir une copie
      const valides = trajets.filter((t) => t && Number.isInteger(t.debut) && Number.isFinite(t.fin) && !supprimes.has(t.debut));
      if (valides.length) await env.DB.prepare(ENREGISTRER).bind(JSON.stringify(valides)).run();
      return json({ enregistres: valides.length });
    }
    if (requete.method === 'DELETE') {
      let debuts;
      try {
        debuts = JSON.parse(await requete.text());
      } catch {
        return json({ erreur: 'Données illisibles' }, 400);
      }
      if (!Array.isArray(debuts) || !debuts.every(Number.isInteger)) return json({ erreur: 'Une liste d\'heures de départ est attendue' }, 400);
      const liste = JSON.stringify(debuts);
      await env.DB.batch([env.DB.prepare(NOTER_SUPPRIMES).bind(liste), env.DB.prepare(SUPPRIMER).bind(liste)]);
      return json({ supprimes: debuts.length });
    }
    return json({ erreur: 'Méthode refusée' }, 405);
  },
};
