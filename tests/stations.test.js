import { test, egal } from './harness.js';
import { stationsProches, RAYON_STATIONS_KM } from '../src/lib/stations.js';
import { destination } from '../src/lib/geo.js';

const ICI = { lat: 48.4, lon: 2.7 };
const a = (km, reseau) => ({ reseau, nom: `${reseau} ${km}`, ...destination(ICI, 90, km * 1000), kw: 150, pdc: 4 });
const bornes = [a(30, 'electra'), a(5, 'tesla'), a(10, 'ionity'), a(12, 'atlante'), a(55, 'tesla'), a(20, 'tesla')];

test('stations sur la carte : seulement Tesla et Electra, dans le rayon, la plus proche d\'abord', () => {
  egal(RAYON_STATIONS_KM, 40);
  egal(stationsProches(bornes, ICI).map((s) => s.nom).join(' / '), 'tesla 5 / tesla 20 / electra 30');
  egal(Math.round(stationsProches(bornes, ICI)[0].distanceM / 100), 50);
  egal(stationsProches(bornes, ICI, 10).length, 1);
});

test('stations sur la carte : sans position ou sans liste, aucune', () => {
  egal(stationsProches(bornes, null).length, 0);
  egal(stationsProches([], ICI).length, 0);
  egal(stationsProches(undefined, ICI).length, 0);
});
