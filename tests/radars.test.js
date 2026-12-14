import { test, egal } from './harness.js';
import { rayonZoneM, suivreZoneDanger } from '../src/lib/radars.js';
import { destination } from '../src/lib/geo.js';

const RADAR = { lat: 47.5, lon: 3.5 };
const route = [[RADAR.lat, RADAR.lon, 90]];
const a = (m) => destination(RADAR, 0, m); // point à m mètres au nord du radar

test('zone de danger : rayon selon la vitesse autorisée au radar', () => {
  egal(rayonZoneM(130), 4000);
  egal(rayonZoneM(110), 4000);
  egal(rayonZoneM(80), 2000);
  egal(rayonZoneM(70), 2000);
  egal(rayonZoneM(50), 300);
  egal(rayonZoneM(null), 2000);
});

test('zone de danger : entrée signalée une seule fois', () => {
  let z = suivreZoneDanger(a(2500), route);
  egal(z.dedans, false);
  z = suivreZoneDanger(a(1900), route, z.dedans);
  egal(z.dedans, true);
  egal(z.entree, true);
  z = suivreZoneDanger(a(500), route, z.dedans);
  egal(z.dedans, true);
  egal(z.entree, false);
});

test('zone de danger : sortie 10 % plus loin que l\'entrée (pas de clignotement en bordure)', () => {
  egal(suivreZoneDanger(a(2100), route, true).dedans, true); // déjà dedans : encore dans la marge
  egal(suivreZoneDanger(a(2100), route, false).dedans, false); // pas encore entré : hors zone
  egal(suivreZoneDanger(a(2300), route, true).dedans, false);
});

test('zone de danger : ville 300 m, autoroute 4 km', () => {
  egal(suivreZoneDanger(a(350), [[RADAR.lat, RADAR.lon, 50]]).dedans, false);
  egal(suivreZoneDanger(a(250), [[RADAR.lat, RADAR.lon, 50]]).dedans, true);
  egal(suivreZoneDanger(a(3800), [[RADAR.lat, RADAR.lon, 130]]).dedans, true);
});

test('zone de danger : sans position ni liste, jamais dedans', () => {
  egal(suivreZoneDanger(null, route).dedans, false);
  egal(suivreZoneDanger(a(0), []).dedans, false);
  egal(suivreZoneDanger(a(0), null).dedans, false);
});
