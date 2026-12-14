// Sons de l'app, fabriqués par le navigateur (Web Audio) : aucun fichier à télécharger.
// Safari n'autorise le son qu'après un toucher : debloquerSon() est appelé au toucher de « Démarrer ».

let contexte = null;

/** À appeler pendant un toucher de l'utilisateur (sinon le navigateur garde le son coupé). */
export function debloquerSon() {
  const Contexte = window.AudioContext || window.webkitAudioContext;
  if (!Contexte) return;
  contexte ??= new Contexte();
  contexte.resume?.();
}

/**
 * Entrée dans une zone de danger : deux doubles notes montantes (la5 → mi6), au timbre doux et net,
 * pour ne pas les confondre avec les bips de la voiture.
 */
export function sonZoneDanger() {
  if (!contexte || contexte.state !== 'running') return;
  const t0 = contexte.currentTime + 0.02;
  const notes = [880, 1319, 880, 1319];
  notes.forEach((frequence, i) => {
    const debut = t0 + i * 0.18 + (i >= 2 ? 0.12 : 0); // petite pause entre les deux paires
    const osc = contexte.createOscillator();
    const volume = contexte.createGain();
    osc.type = 'triangle';
    osc.frequency.value = frequence;
    volume.gain.setValueAtTime(0, debut);
    volume.gain.linearRampToValueAtTime(0.4, debut + 0.01);
    volume.gain.exponentialRampToValueAtTime(0.001, debut + 0.16);
    osc.connect(volume).connect(contexte.destination);
    osc.start(debut);
    osc.stop(debut + 0.17);
  });
}
