// Petits outils communs aux tests.
import Testing

func proche(_ obtenu: Double?, _ attendu: Double, _ tolerance: Double, sourceLocation: SourceLocation = #_sourceLocation) {
  guard let obtenu else { Issue.record("attendu \(attendu), obtenu nil", sourceLocation: sourceLocation); return }
  #expect(abs(obtenu - attendu) <= tolerance, "attendu \(attendu) ± \(tolerance), obtenu \(obtenu)", sourceLocation: sourceLocation)
}
