import { test, egal, vrai } from './harness.js';
import { borneNonTesla, minutesAvantArrivee, deciderPrechauffage, cleDestination, texteRefus, RAYON_BORNE_M } from '../src/lib/prechauffage.js';
import { destination } from '../src/lib/geo.js';

const ELECTRA = { reseau: 'electra', nom: 'Aire de X', lat: 47.0, lon: 3.0, kw: 300, pdc: 8 };
const TESLA = { reseau: 'tesla', nom: 'Beaune', lat: 47.5, lon: 4.8, kw: 250, pdc: 12 };
const IONITY_PRES_TESLA = { reseau: 'ionity', nom: 'Beaune', ...destination(TESLA, 0, 600), kw: 350, pdc: 6 };
const bornes = [ELECTRA, TESLA, IONITY_PRES_TESLA];

test('préchauffage : une borne Electra de la liste est reconnue, même à 200 m près', () => {
  egal(borneNonTesla(ELECTRA, 'Électra', bornes)?.nom, 'Electra');
  egal(borneNonTesla(destination(ELECTRA, 90, 200), 'Électra Aire de X', bornes)?.reseau, 'electra');
  egal(borneNonTesla(destination(ELECTRA, 90, RAYON_BORNE_M + 100), 'Station de recharge', bornes), null);
});

test('préchauffage : un magasin près d\'une borne n\'est pas une borne', () => {
  const pres = destination(ELECTRA, 90, 150);
  egal(borneNonTesla(pres, 'Grand Frais', bornes), null);
  egal(borneNonTesla(pres, null, bornes), null); // nom pas encore reçu : on attend
  egal(borneNonTesla(pres, 'Osborne', bornes), null);
  egal(borneNonTesla(pres, 'Station de recharge', bornes)?.nom, 'Electra');
  egal(borneNonTesla(pres, 'Tesla Supercharger', bornes), null);
  egal(borneNonTesla(destination(ELECTRA, 90, 10), '12 rue des Lilas', bornes)?.nom, 'Electra'); // envoyée par la commande Siri
});

test('préchauffage : rien vers un Superchargeur (la voiture préchauffe seule), ni vers une adresse quelconque', () => {
  egal(borneNonTesla(TESLA, 'Supercharger Beaune', bornes), null);
  egal(borneNonTesla(destination(TESLA, 0, 100), 'Ionity Beaune', bornes), null); // la plus proche est Tesla
  egal(borneNonTesla({ lat: 45, lon: 5 }, 'Maison', bornes), null);
  egal(borneNonTesla(null, 'Electra', bornes), null);
});

test('préchauffage : borne absente de la liste, reconnue par son nom', () => {
  egal(borneNonTesla({ lat: 50.8, lon: 4.3 }, 'Fastned Bruxelles', bornes)?.reseau, 'autre');
  egal(borneNonTesla({ lat: 50.8, lon: 4.3 }, 'Arrêt 2 : Aire de Y (Ionity)', [])?.nom, 'Ionity');
  egal(borneNonTesla({ lat: 50.8, lon: 4.3 }, 'Tesla Supercharger', []), null);
});

test('préchauffage : plus tôt quand il fait froid', () => {
  egal(minutesAvantArrivee(-3), 45);
  egal(minutesAvantArrivee(10), 35);
  egal(minutesAvantArrivee(22), 25);
  egal(minutesAvantArrivee(null), 40);
});

test('préchauffage : attendre, puis démarrer une seule fois par borne', () => {
  const nav = { destinationPos: ELECTRA, destinationNom: 'Electra', temperatureC: 2 };
  const loin = deciderPrechauffage({ ...nav, minutesArrivee: 75 }, bornes, new Set());
  egal(loin.action, 'attendre');
  egal(loin.dansMin, 30);
  egal(deciderPrechauffage({ ...nav, minutesArrivee: 44 }, bornes, new Set()).action, 'demarrer');
  const faites = new Set([cleDestination(ELECTRA)]);
  egal(deciderPrechauffage({ ...nav, minutesArrivee: 30 }, bornes, faites).action, null);
  egal(deciderPrechauffage({ ...nav, minutesArrivee: 1 }, bornes, new Set()), null); // déjà arrivé
  egal(deciderPrechauffage({ ...nav, minutesArrivee: null }, bornes, new Set()), null);
  egal(deciderPrechauffage({ ...nav, destinationPos: TESLA, minutesArrivee: 20 }, bornes, new Set()), null);
});

test('préchauffage : raisons de refus de la voiture en français', () => {
  egal(texteRefus('START_MANUAL_PRECON_low_battery'), 'batterie trop basse');
  vrai(texteRefus('START_MANUAL_PRECON_navigating_to_supercharger').includes('Superchargeur'));
  egal(texteRefus(''), 'refus sans raison');
});
