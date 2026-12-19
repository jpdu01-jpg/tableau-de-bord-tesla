// Relais Teslemetry pour Cloudflare Workers (à copier-coller dans l'éditeur du Worker, voir relais/LISEZMOI.md).
//
// Pourquoi : api.teslemetry.com n'autorise pas les pages web (pas d'en-tête CORS) ; le navigateur bloque donc ses
// réponses. Ce relais transmet les requêtes de l'app à Teslemetry et ajoute l'autorisation manquante.
//
// Sécurité :
//   - le relais ne contient AUCUN secret : le jeton Teslemetry reste dans l'app (stockage local du téléphone) et
//     voyage dans la requête, comme si l'app appelait Teslemetry directement ;
//   - seules les pages de l'app sont acceptées (ORIGINES) et seules quelques adresses sont relayées :
//     la lecture (CHEMINS) et, pour le planificateur de trajet, deux commandes de navigation : envoyer une
//     destination ou une liste d'étapes au GPS de la voiture ; pour le tableau de bord, démarrer ou arrêter le
//     préchauffage de la batterie avant une borne rapide non Tesla (COMMANDES). Impossible d'ouvrir, de déverrouiller
//     ou de piloter la voiture par ce relais.

const ORIGINES = ['https://jpdu01-jpg.github.io', 'http://localhost:8173'];
const CHEMINS = [
  /^\/api\/metadata$/, // liste des véhicules
  /^\/api\/config\/[A-HJ-NPR-Z0-9]{17}$/, // configuration de streaming (VIN : 17 caractères)
  /^\/sse\/[A-HJ-NPR-Z0-9]{17}$/, // flux temps réel
  /^\/api\/1\/products$/, // planificateur : liste des véhicules
  /^\/api\/1\/vehicles\/[A-HJ-NPR-Z0-9]{17}\/telemetry$/, // planificateur : télémétrie en cache (gratuit)
];
const COMMANDES = [
  /^\/api\/1\/vehicles\/[A-HJ-NPR-Z0-9]{17}\/command\/navigation_gps_request$/, // planificateur : destination GPS
  /^\/api\/1\/vehicles\/[A-HJ-NPR-Z0-9]{17}\/command\/navigation_waypoints_request$/, // planificateur : liste d'étapes
  /^\/api\/1\/vehicles\/[A-HJ-NPR-Z0-9]{17}\/custom_command\/(start|stop)_manual_preconditioning$/, // tableau de bord : préchauffage batterie
];

export default {
  async fetch(requete) {
    const origine = requete.headers.get('Origin');
    if (!ORIGINES.includes(origine)) return new Response('Origine refusée', { status: 403 });
    const cors = { 'Access-Control-Allow-Origin': origine, Vary: 'Origin' };

    if (requete.method === 'OPTIONS') {
      return new Response(null, {
        status: 204,
        headers: { ...cors, 'Access-Control-Allow-Methods': 'GET, POST', 'Access-Control-Allow-Headers': 'Content-Type', 'Access-Control-Max-Age': '86400' },
      });
    }
    const url = new URL(requete.url);
    const autorises = requete.method === 'GET' ? CHEMINS : requete.method === 'POST' ? COMMANDES : null;
    if (!autorises) return new Response('Méthode refusée', { status: 405, headers: cors });
    if (!autorises.some((c) => c.test(url.pathname))) return new Response('Adresse refusée', { status: 404, headers: cors });

    const options = { method: requete.method, headers: { Accept: requete.headers.get('Accept') || '*/*' } };
    if (requete.method === 'POST') {
      options.headers['Content-Type'] = 'application/json';
      options.body = await requete.text();
    }
    const reponse = await fetch(`https://api.teslemetry.com${url.pathname}${url.search}`, options);
    // Le corps est transmis au fil de l'eau : le flux temps réel (SSE) reste ouvert pendant tout le trajet.
    const entetes = new Headers(reponse.headers);
    for (const [nom, valeur] of Object.entries(cors)) entetes.set(nom, valeur);
    entetes.set('Cache-Control', 'no-store');
    return new Response(reponse.body, { status: reponse.status, headers: entetes });
  },
};
