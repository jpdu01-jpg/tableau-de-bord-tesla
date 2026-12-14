import { test, egal } from './harness.js';
import { rayonZoneM, cleRoute, clesRouteVoiture, memeRoute, suivreZoneDanger } from '../src/lib/radars.js';
import { destination } from '../src/lib/geo.js';

// Radar sur la D 607, limitée à 90 ; la voiture arrive du sud (cap nord)
const RADAR = { lat: 47.5, lon: 3.5 };
const radars = [[RADAR.lat, RADAR.lon, 90, 'D607|N7']];
const sud = (m) => destination(RADAR, 180, m); // m mètres au sud du radar
const nord = (m) => destination(RADAR, 0, m);
const D607 = { ref: 'D 607', name: null };
const voiture = (position, extra = {}) => ({ position, cap: 0, route: D607, ...extra });

test('zone de danger : rayon selon la vitesse autorisée au radar', () => {
  egal(rayonZoneM(130), 4000);
  egal(rayonZoneM(110), 4000);
  egal(rayonZoneM(80), 2000);
  egal(rayonZoneM(70), 2000);
  egal(rayonZoneM(50), 300);
  egal(rayonZoneM(null), 2000);
});

test('zone de danger : clés de route (numéros et noms, sans espaces ni accents)', () => {
  egal(cleRoute('D 607'), 'D607');
  egal(cleRoute('Rue de l\'Église'), 'RUEDELEGLISE');
  egal([...clesRouteVoiture({ ref: 'D 607;N 7', name: 'Route de Paris' })].join(' '), 'D607 N7 ROUTEDEPARIS');
  egal([...clesRouteVoiture({ ref: null, name: 'D 607, Rue Grande' })].join(' '), 'D607 RUEGRANDE'); // résumé Mapbox
  egal(memeRoute('D607|N7', new Set(['N7'])), true);
  egal(memeRoute('D607', new Set(['D60'])), false);
  egal(memeRoute(null, new Set(['D607'])), null);
  egal(memeRoute('D607', new Set()), null);
});

test('zone de danger : radar devant sur la même route → zone ouverte, son une seule fois', () => {
  let z = suivreZoneDanger(voiture(sud(2500)), radars);
  egal(z.dedans, false);
  z = suivreZoneDanger(voiture(sud(1900)), radars, z.radar);
  egal(z.dedans, true);
  egal(z.entree, true);
  z = suivreZoneDanger(voiture(sud(500)), radars, z.radar);
  egal(z.dedans, true);
  egal(z.entree, false);
});

test('zone de danger : radar derrière ou sur le côté → pas de zone', () => {
  egal(suivreZoneDanger(voiture(nord(1000)), radars).dedans, false); // déjà passé (cap nord, radar au sud)
  egal(suivreZoneDanger(voiture(sud(1000), { cap: 90 }), radars).dedans, false); // la voiture part vers l'est
});

test('zone de danger : autre route, ou route inconnue sans itinéraire → pas de zone (Fontainebleau)', () => {
  egal(suivreZoneDanger(voiture(sud(1500), { route: { ref: null, name: 'Rue Grande' } }), radars).dedans, false);
  egal(suivreZoneDanger(voiture(sud(1500), { route: null }), radars).dedans, false);
  egal(suivreZoneDanger(voiture(sud(1500)), [[RADAR.lat, RADAR.lon, 90, null]]).dedans, false);
});

test('zone de danger : avec un itinéraire, seulement s\'il passe par le radar', () => {
  const parLeRadar = [sud(3000), nord(3000)];
  const aCote = [sud(3000), destination(sud(3000), 60, 5000)]; // bifurque vers l'est avant le radar
  egal(suivreZoneDanger(voiture(sud(1500), { trace: parLeRadar }), radars).dedans, true);
  egal(suivreZoneDanger(voiture(sud(1500), { trace: aCote }), radars).dedans, false);
  // route de la voiture inconnue ou différente : non, même si l'itinéraire passe par le radar (départ en ville)
  egal(suivreZoneDanger(voiture(sud(1500), { trace: parLeRadar, route: null }), radars).dedans, false);
  egal(suivreZoneDanger(voiture(sud(1500), { trace: parLeRadar, route: { name: 'Rue Grande' } }), radars).dedans, false);
});

test('zone de danger : gardée 500 m après le radar, puis fermée', () => {
  const z = suivreZoneDanger(voiture(sud(1000)), radars);
  egal(suivreZoneDanger(voiture(nord(400)), radars, z.radar).dedans, true);
  egal(suivreZoneDanger(voiture(nord(600)), radars, z.radar).dedans, false);
  // le radar ne rouvre pas de zone une fois passé
  egal(suivreZoneDanger(voiture(nord(700)), radars, null).dedans, false);
});

test('zone de danger : ville 300 m, autoroute 4 km', () => {
  egal(suivreZoneDanger(voiture(sud(350)), [[RADAR.lat, RADAR.lon, 50, 'D607']]).dedans, false);
  egal(suivreZoneDanger(voiture(sud(250)), [[RADAR.lat, RADAR.lon, 50, 'D607']]).dedans, true);
  egal(suivreZoneDanger(voiture(sud(3800)), [[RADAR.lat, RADAR.lon, 130, 'D607']]).dedans, true);
});

test('zone de danger : sans position, sans cap ou sans liste, pas de nouvelle zone', () => {
  egal(suivreZoneDanger(voiture(null), radars).dedans, false);
  egal(suivreZoneDanger(voiture(sud(1000), { cap: null }), radars).dedans, false);
  egal(suivreZoneDanger(voiture(sud(1000)), []).dedans, false);
  egal(suivreZoneDanger(voiture(sud(1000)), null).dedans, false);
});
