// Petits outils communs aux tests.
import Testing

func proche(_ obtenu: Double?, _ attendu: Double, _ tolerance: Double, sourceLocation: SourceLocation = #_sourceLocation) {
  guard let obtenu else { Issue.record("attendu \(attendu), obtenu nil", sourceLocation: sourceLocation); return }
  #expect(abs(obtenu - attendu) <= tolerance, "attendu \(attendu) ± \(tolerance), obtenu \(obtenu)", sourceLocation: sourceLocation)
}

/// Comme #expect(a == b), pour un appel qui modifie sa variable (interdit dans #expect).
func egal<T: Equatable>(_ obtenu: T, _ attendu: T, sourceLocation: SourceLocation = #_sourceLocation) {
  #expect(obtenu == attendu, sourceLocation: sourceLocation)
}
