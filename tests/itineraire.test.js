import { test, egal, vrai } from './harness.js';
import { urlItineraire, lireItineraires, choisirItineraire, SuiviItineraire } from '../src/lib/itineraire.js';
import { destination } from '../src/lib/geo.js';
import { encoderPolyline } from '../src/lib/navigation.js';

const depart = { lat: 48.4, lon: 2.7, accuracy: 5 };
const lyon = { lat: 45.76, lon: 4.83 };
const trace = [depart, destination(depart, 0, 5000)];
const reponse = (...km) => ({ code: 'Ok', routes: km.map((k) => ({ geometry: encoderPolyline(trace), distance: k * 1000, duration: 3600 })) });

test('itinéraire : adresse de la requête', () => {
  const u = urlItineraire(depart, 359.8, lyon, 'pk.a/b');
  for (const m of ['driving-traffic/2.700000,48.400000;4.830000,45.760000?', 'alternatives=true', 'geometries=polyline6', '&bearings=0,45;&', 'access_token=pk.a%2Fb']) vrai(u.includes(m), `${m} absent de ${u}`);
  vrai(!urlItineraire(depart, null, lyon, 'k').includes('bearings'));
});
test('itinéraire : le plus proche de la distance de la voiture', () => {
  const r = lireItineraires(reponse(420, 465));
  egal(r.map((i) => i.km).join(), '420,465');
  egal(r[0].minutes, 60);
  egal(choisirItineraire(r, 470).km, 465);
  egal(choisirItineraire(r, null).km, 420);
  egal(choisirItineraire([], 10), null);
  egal(lireItineraires({ code: 'NoRoute' }).length, 0);
  egal(lireItineraires({ routes: [{ geometry: '~' }] }).length, 0);
});
test('itinéraire : nouvelle destination, puis sortie du tracé', () => {
  const s = new SuiviItineraire();
  egal(s.faut(depart, null, 0), false);
  egal(s.faut(depart, lyon, 0), true);
  egal(s.faut(depart, lyon, 1000), false); // réponse attendue
  s.recu({ trace });
  egal(s.faut(destination(depart, 0, 2000), lyon, 60000), false); // sur le tracé
  const dehors = destination(destination(depart, 0, 2000), 90, 200);
  egal([1, 2, 3].map((i) => s.faut(dehors, lyon, 60000 + i * 1000)).join(), 'false,false,true');
  for (let i = 4; i < 16; i++) egal(s.faut(dehors, lyon, 60000 + i * 1000), false); // une demande par 15 s au plus
  egal(s.faut(depart, depart, 80000), true); // destination changée
});
test('itinéraire : nouvel essai 15 s après un échec', () => {
  const s = new SuiviItineraire();
  s.faut(depart, lyon, 0);
  egal(s.faut(depart, lyon, 14000), false);
  egal(s.faut(depart, lyon, 15000), true);
});
test('itinéraire : position vague ignorée', () => {
  const s = new SuiviItineraire();
  s.faut(depart, lyon, 0);
  s.recu({ trace });
  const loin = { ...destination(depart, 90, 500), accuracy: 200 };
  for (let i = 1; i < 6; i++) egal(s.faut(loin, lyon, 60000 + i * 1000), false);
});
