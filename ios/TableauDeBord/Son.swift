// Sons de l'app, fabriqués à la volée (aucun fichier audio) : les mêmes notes que src/son.js de l'app web.
import AVFoundation

@MainActor
enum Son {
  private static var lecteur: AVAudioPlayer?

  /// Entrée dans une zone de danger : deux doubles notes montantes (la5 → mi6), au timbre doux et net,
  /// pour ne pas les confondre avec les bips de la voiture.
  static func zoneDanger() {
    let notes: [(debut: Double, frequence: Double)] = [(0, 880), (0.18, 1319), (0.48, 880), (0.66, 1319)]
    jouer(notes: notes, duree: 0.85)
  }

  private static func jouer(notes: [(debut: Double, frequence: Double)], duree: Double) {
    let session = AVAudioSession.sharedInstance()
    // par-dessus la musique (baissée le temps du son), même téléphone en mode silencieux
    try? session.setCategory(.playback, options: [.mixWithOthers, .duckOthers])
    try? session.setActive(true)
    guard let lecteur = try? AVAudioPlayer(data: wav(notes: notes, duree: duree)) else { return }
    self.lecteur = lecteur
    lecteur.play()
    // rendre le son aux autres apps (musique remise à son volume) une fois les notes finies
    DispatchQueue.main.asyncAfter(deadline: .now() + duree + 0.1) {
      try? session.setActive(false, options: .notifyOthersOnDeactivation)
    }
  }

  /// Fichier WAV en mémoire (mono, 16 bits, 44,1 kHz) : notes en onde triangle, attaque courte, extinction rapide.
  private static func wav(notes: [(debut: Double, frequence: Double)], duree: Double) -> Data {
    let frequenceEch = 44100.0
    var echantillons = [Double](repeating: 0, count: Int(duree * frequenceEch))
    for note in notes {
      let debut = Int(note.debut * frequenceEch), longueur = Int(0.16 * frequenceEch)
      for i in 0..<longueur where debut + i < echantillons.count {
        let t = Double(i) / frequenceEch
        let phase = (t * note.frequence).truncatingRemainder(dividingBy: 1)
        let triangle = 4 * abs(phase - 0.5) - 1
        let enveloppe = min(1, t / 0.01) * exp(-t * 30) // montée en 10 ms puis extinction
        echantillons[debut + i] += 0.5 * triangle * enveloppe
      }
    }
    var pcm = Data()
    for e in echantillons { withUnsafeBytes(of: Int16(max(-1, min(1, e)) * 32767).littleEndian) { pcm.append(contentsOf: $0) } }
    var d = Data()
    func ajouter(_ texte: String) { d.append(contentsOf: Array(texte.utf8)) }
    func ajouter32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
    func ajouter16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
    ajouter("RIFF"); ajouter32(UInt32(36 + pcm.count)); ajouter("WAVE")
    ajouter("fmt "); ajouter32(16); ajouter16(1); ajouter16(1); ajouter32(44100); ajouter32(44100 * 2); ajouter16(2); ajouter16(16)
    ajouter("data"); ajouter32(UInt32(pcm.count)); d.append(pcm)
    return d
  }
}
