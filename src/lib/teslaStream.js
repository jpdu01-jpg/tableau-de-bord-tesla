// Conversion des champs Tesla (télémétrie reçue via Teslemetry) en données du tableau de bord.
// Fonctions pures, testées dans tests/teslaStream.test.js.
// Unités Tesla héritées des États-Unis : vitesse en mph, distances en miles ; puissance en kW ; batterie en %.

const MILE_KM = 1.609344;

/** Texte court pour afficher une valeur dans le résultat du test (les longues chaînes, comme RouteLine, sont coupées). */
export function texteValeur(v, max = 40) {
  if (v == null) return '—';
  if (typeof v === 'object' && 'lat' in v) return `${v.lat}, ${v.lon}`;
  const s = typeof v === 'object' ? JSON.stringify(v) : String(v);
  return s.length > max ? `${s.slice(0, max)}… (${s.length} caractères)` : s;
}

// ---------- Conversion des champs Tesla en données du tableau de bord ----------

/**
 * Unité de CruiseSetSpeed : la documentation ne la précise pas (mph comme VehicleSpeed, ou unité de l'écran ?).
 * On la devine une fois en roulant : régulateur engagé, la vitesse GPS est proche de la consigne.
 * Renvoie 'kmh', 'mph' ou null (pas encore possible de décider).
 */
export function devinerUniteRegulateur(consigne, vitesseGpsKmh) {
  if (consigne == null || consigne <= 0 || vitesseGpsKmh == null || vitesseGpsKmh < 50) return null;
  const ecartKmh = Math.abs(consigne - vitesseGpsKmh);
  const ecartMph = Math.abs(consigne * MILE_KM - vitesseGpsKmh);
  if (Math.min(ecartKmh, ecartMph) > 8) return null; // régulateur probablement pas engagé : on ne décide pas
  return ecartMph < ecartKmh ? 'mph' : 'kmh';
}

/**
 * Transforme les champs reçus ({ PackVoltage: 398, CruiseSetSpeed: 130, … }) en données pour l'application :
 * { powerKw?, cruiseKmh?, batteryPct? }. Puissance : champ Power s'il est envoyé, sinon tension × courant. La tension et le courant arrivent séparément : `memoire` garde
 * la dernière valeur de chacun pour calculer la puissance. `uniteRegulateur` : 'kmh' (par défaut) ou 'mph'.
 */
export function donneesTesla(champs, memoire, uniteRegulateur = 'kmh') {
  const d = {};
  if ('PackVoltage' in champs) memoire.tension = champs.PackVoltage;
  if ('PackCurrent' in champs) memoire.courant = champs.PackCurrent;
  if ('Power' in champs) {
    // Champ « Power » (kW, négatif en récupération) : fait partie de la configuration standard TeslaMate,
    // donc déjà envoyé par la voiture. Prioritaire sur le calcul tension × courant.
    memoire.powerDirect = true;
    if (champs.Power != null) d.powerKw = champs.Power;
  } else if (!memoire.powerDirect && ('PackVoltage' in champs || 'PackCurrent' in champs) && memoire.tension != null && memoire.courant != null) {
    d.powerKw = (memoire.tension * memoire.courant) / 1000; // courant positif = la batterie se décharge
  }
  if ('CruiseSetSpeed' in champs) {
    const c = champs.CruiseSetSpeed;
    d.cruiseKmh = c == null || c <= 0 ? null : uniteRegulateur === 'mph' ? c * MILE_KM : c;
  }
  // Rapport de boîte (Teslemetry : « ShiftStateP » déjà ramené à « P ») : la mise en P marque la fin du trajet.
  if (['P', 'R', 'N', 'D'].includes(champs.Gear)) d.rapport = champs.Gear;
  // Chauffage de la batterie en marche (préchauffage avant un Superchargeur, ou batterie froide)
  if ('BatteryHeaterOn' in champs) d.chauffageBatterie = champs.BatteryHeaterOn === true;
  // BatteryLevel n'est envoyé que quand il varie d'au moins 1 % : à l'arrêt, il peut ne jamais arriver.
  // En attendant, on affiche Soc (état de charge, déjà envoyé pour TeslaMate : aucun coût en plus).
  if (champs.BatteryLevel != null) {
    memoire.niveauRecu = true;
    d.batteryPct = champs.BatteryLevel;
  } else if (champs.Soc != null && !memoire.niveauRecu) {
    d.batteryPct = Math.round(champs.Soc);
  }
  return d;
}
