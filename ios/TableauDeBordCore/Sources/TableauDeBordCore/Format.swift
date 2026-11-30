// Mise en forme des valeurs affichées (portage de src/lib/format.js).
import Foundation

func completer(_ s: String, _ n: Int) -> String {
  s.count >= n ? s : String(repeating: " ", count: n - s.count) + s
}

/// Arrondi « au plus proche, .5 vers le haut », comme Math.round en JavaScript.
func arrondiJS(_ v: Double) -> Double { (v + 0.5).rounded(.down) }

/// Consommation instantanée sur 4 caractères : une décimale sous 10, entier au-delà, bornée à -99 / 999.
public func texteConsoInstantanee(_ v: Double?) -> String {
  guard let v, v.isFinite else { return "  --" }
  let borne = min(999, max(-99, v))
  let arrondi1 = arrondiJS(borne * 10) / 10
  var texte = abs(arrondi1) < 10
    ? String(format: "%.1f", arrondi1).replacingOccurrences(of: ".", with: ",")
    : String(Int(arrondiJS(borne)))
  if texte == "-0,0" { texte = "0,0" }
  return completer(texte, 4)
}

/// Puissance en kW, entière, sur 4 caractères, bornée entre -99 (récupération) et 999.
public func textePuissance(_ v: Double?) -> String {
  guard let v, v.isFinite else { return "  --" }
  let n = Int(arrondiJS(min(999, max(-99, v))))
  return completer(String(n == 0 ? 0 : n), 4) // évite « -0 »
}
