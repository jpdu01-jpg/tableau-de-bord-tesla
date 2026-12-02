// Historique des trajets : un résumé par trajet, mis à jour pendant le trajet, et export CSV (portage de src/lib/historique.js).
//
// Un trajet est identifié par son heure de départ (debut, en ms). Les noms des champs JSON sont ceux de l'app web :
// les deux apps partagent la même sauvegarde en ligne.
import Foundation

public let distanceMinKm = 0.5 // en dessous, ce n'est pas un trajet (app ouverte à l'arrêt)
public let tailleMaxHistorique = 1000 // trajets conservés au plus

public struct ResumeTrajet: Equatable, Codable, Sendable {
  // sommes pondérées par les km (pour les moyennes météo)
  public var kmTemp = 0.0, sommeTemp = 0.0
  public var tempMin: Double?, tempMax: Double?
  public var kmVent = 0.0, sommeVent = 0.0, sommeVentFace = 0.0
  public var kmTempBatterie = 0.0, sommeTempBatterie = 0.0 // cellules les plus froides (boîtier)
  public var debut: Double
  public var fin: Double
  public var distanceKm: Double
  public var energieKwh: Double
  public var batterieDebutPct: Double?
  public var batterieFinPct: Double?
  public var destination: String?

  public init(debut: Double, fin: Double, distanceKm: Double, energieKwh: Double = 0) {
    self.debut = debut.rounded(); self.fin = fin.rounded(); self.distanceKm = distanceKm; self.energieKwh = energieKwh
  }

  enum CodingKeys: String, CodingKey {
    case kmTemp, sommeTemp, tempMin, tempMax, kmVent, sommeVent, sommeVentFace, kmTempBatterie, sommeTempBatterie
    case debut, fin, distanceKm, energieKwh, batterieDebutPct, batterieFinPct, destination
  }

  /// Lecture tolérante : les champs absents (anciens trajets) prennent leur valeur par défaut.
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    // arrondies : les premières versions de l'app native gardaient des fractions de milliseconde
    debut = try c.decode(Double.self, forKey: .debut).rounded()
    fin = try c.decode(Double.self, forKey: .fin).rounded()
    distanceKm = try c.decodeIfPresent(Double.self, forKey: .distanceKm) ?? 0
    energieKwh = try c.decodeIfPresent(Double.self, forKey: .energieKwh) ?? 0
    kmTemp = try c.decodeIfPresent(Double.self, forKey: .kmTemp) ?? 0
    sommeTemp = try c.decodeIfPresent(Double.self, forKey: .sommeTemp) ?? 0
    tempMin = try c.decodeIfPresent(Double.self, forKey: .tempMin)
    tempMax = try c.decodeIfPresent(Double.self, forKey: .tempMax)
    kmVent = try c.decodeIfPresent(Double.self, forKey: .kmVent) ?? 0
    sommeVent = try c.decodeIfPresent(Double.self, forKey: .sommeVent) ?? 0
    sommeVentFace = try c.decodeIfPresent(Double.self, forKey: .sommeVentFace) ?? 0
    kmTempBatterie = try c.decodeIfPresent(Double.self, forKey: .kmTempBatterie) ?? 0
    sommeTempBatterie = try c.decodeIfPresent(Double.self, forKey: .sommeTempBatterie) ?? 0
    batterieDebutPct = try c.decodeIfPresent(Double.self, forKey: .batterieDebutPct)
    batterieFinPct = try c.decodeIfPresent(Double.self, forKey: .batterieFinPct)
    destination = try c.decodeIfPresent(String.self, forKey: .destination)
  }
}

/// Mesures du trajet en cours, à l'instant du résumé.
public struct MesuresTrajet: Sendable {
  public var debut, maintenant, distanceKm, energieKwh: Double
  public var batteriePct: Double?
  public var destination: String?
  public var temperature: Double?
  public var ventKmh: Double?
  /// Composante de face (positive = vent de face, négative = arrière).
  public var ventFaceKmh: Double?
  /// Température des cellules les plus froides (boîtier Teslogic).
  public var temperatureBatterie: Double?
  public init(debut: Double, maintenant: Double, distanceKm: Double, energieKwh: Double, batteriePct: Double? = nil,
              destination: String? = nil, temperature: Double? = nil, ventKmh: Double? = nil, ventFaceKmh: Double? = nil,
              temperatureBatterie: Double? = nil) {
    self.debut = debut; self.maintenant = maintenant; self.distanceKm = distanceKm; self.energieKwh = energieKwh
    self.batteriePct = batteriePct; self.destination = destination; self.temperature = temperature
    self.ventKmh = ventKmh; self.ventFaceKmh = ventFaceKmh; self.temperatureBatterie = temperatureBatterie
  }
}

/// Résumé du trajet en cours, complété à partir du résumé précédent du même trajet (appelé toutes les 10 s).
/// Batterie au départ = première valeur connue ; destination = dernière connue ; météo moyennée par les km.
public func resumeTrajet(_ precedent: ResumeTrajet?, _ m: MesuresTrajet) -> ResumeTrajet {
  let km = max(0, m.distanceKm - (precedent?.distanceKm ?? 0)) // km parcourus depuis le résumé précédent
  // heures entières : l'heure de départ est la clé (nombre entier) de la sauvegarde en ligne
  var r = ResumeTrajet(debut: m.debut.rounded(), fin: m.maintenant.rounded(), distanceKm: m.distanceKm, energieKwh: m.energieKwh)
  let p = precedent
  let avecTemp = m.temperature != nil && km > 0
  let avecVent = m.ventKmh != nil && m.ventFaceKmh != nil && km > 0
  let avecTempBatterie = m.temperatureBatterie != nil && km > 0
  r.kmTemp = (p?.kmTemp ?? 0) + (avecTemp ? km : 0)
  r.sommeTemp = (p?.sommeTemp ?? 0) + (avecTemp ? m.temperature! * km : 0)
  r.tempMin = m.temperature.map { min($0, p?.tempMin ?? .infinity) } ?? p?.tempMin
  r.tempMax = m.temperature.map { max($0, p?.tempMax ?? -.infinity) } ?? p?.tempMax
  r.kmVent = (p?.kmVent ?? 0) + (avecVent ? km : 0)
  r.sommeVent = (p?.sommeVent ?? 0) + (avecVent ? m.ventKmh! * km : 0)
  r.sommeVentFace = (p?.sommeVentFace ?? 0) + (avecVent ? m.ventFaceKmh! * km : 0)
  r.kmTempBatterie = (p?.kmTempBatterie ?? 0) + (avecTempBatterie ? km : 0)
  r.sommeTempBatterie = (p?.sommeTempBatterie ?? 0) + (avecTempBatterie ? m.temperatureBatterie! * km : 0)
  r.batterieDebutPct = p?.batterieDebutPct ?? m.batteriePct
  r.batterieFinPct = m.batteriePct ?? p?.batterieFinPct
  r.destination = m.destination ?? p?.destination
  return r
}

/// Ajoute ou remplace le résumé (même départ), le plus récent en tête.
public func majHistorique(_ liste: [ResumeTrajet], _ resume: ResumeTrajet) -> [ResumeTrajet] {
  guard resume.distanceKm >= distanceMinKm else { return liste }
  return Array(([resume] + liste.filter { $0.debut != resume.debut }).sorted { $0.debut > $1.debut }.prefix(tailleMaxHistorique))
}

public struct DetailsTrajet: Equatable, Sendable {
  public var dureeMin: Double
  public var kwh100, vitesseMoyKmh, batterieUtiliseePct, temperatureMoy, ventMoyKmh, ventFaceMoyKmh: Double?
  public var temperatureBatterieMoy: Double?
}

/// Valeurs calculées d'un trajet, pour l'affichage et l'export.
public func detailsTrajet(_ r: ResumeTrajet) -> DetailsTrajet {
  let dureeMin = max(0, (r.fin - r.debut) / 60000)
  return DetailsTrajet(
    dureeMin: dureeMin,
    kwh100: r.distanceKm >= 1 ? r.energieKwh / r.distanceKm * 100 : nil,
    vitesseMoyKmh: dureeMin > 0 ? r.distanceKm / (dureeMin / 60) : nil,
    batterieUtiliseePct: r.batterieDebutPct.flatMap { d in r.batterieFinPct.map { d - $0 } },
    temperatureMoy: r.kmTemp > 0 ? r.sommeTemp / r.kmTemp : nil,
    ventMoyKmh: r.kmVent > 0 ? r.sommeVent / r.kmVent : nil,
    ventFaceMoyKmh: r.kmVent > 0 ? r.sommeVentFace / r.kmVent : nil,
    temperatureBatterieMoy: r.kmTempBatterie > 0 ? r.sommeTempBatterie / r.kmTempBatterie : nil
  )
}

func composantesLocales(_ ms: Double) -> DateComponents {
  Calendar.current.dateComponents([.day, .month, .year, .hour, .minute], from: Date(timeIntervalSince1970: ms / 1000))
}
/// Date locale « 24/11/2026 ».
public func texteDate(_ ms: Double) -> String {
  let c = composantesLocales(ms)
  return String(format: "%02d/%02d/%d", c.day!, c.month!, c.year!)
}
/// Heure locale « 08:05 ».
public func texteHeure(_ ms: Double) -> String {
  let c = composantesLocales(ms)
  return String(format: "%02d:%02d", c.hour!, c.minute!)
}

/// Comme Number.prototype.toFixed en JavaScript (valeur binaire exacte, égalité arrondie vers le haut).
func toFixedJS(_ v: Double, _ decimales: Int) -> String {
  let exact = Decimal(string: String(format: "%.40f", v)) ?? 0
  var entree = exact, resultat = Decimal()
  NSDecimalRound(&resultat, &entree, decimales, .plain)
  let f = NumberFormatter()
  f.locale = Locale(identifier: "en_US_POSIX")
  f.minimumFractionDigits = decimales
  f.maximumFractionDigits = decimales
  f.minimumIntegerDigits = 1
  f.usesGroupingSeparator = false
  return f.string(from: resultat as NSDecimalNumber) ?? ""
}

// Nombres à la française (virgule) : Excel et Numbers en France les lisent directement.
func nombreCsv(_ v: Double?, _ decimales: Int) -> String {
  guard let v, v.isFinite else { return "" }
  let w = abs(v) < 0.5 * pow(10, -Double(decimales)) ? 0 : v // pas de « -0 »
  return toFixedJS(w, decimales).replacingOccurrences(of: ".", with: ",")
}
// Texte entre guillemets s'il contient « ; », des guillemets ou un retour à la ligne.
func texteCsv(_ v: String?) -> String {
  guard let v else { return "" }
  return v.contains(where: { ";\"\r\n".contains($0) }) ? "\"\(v.replacingOccurrences(of: "\"", with: "\"\""))\"" : v
}

public let entetesCsv = [
  "Date", "Départ", "Arrivée", "Durée (min)", "Distance (km)", "Énergie (kWh)", "Consommation (kWh/100 km)",
  "Vitesse moyenne (km/h)", "Batterie départ (%)", "Batterie arrivée (%)", "Batterie utilisée (%)",
  "Température moyenne (°C)", "Température min (°C)", "Température max (°C)", "Température batterie moyenne (°C)", "Vent moyen (km/h)",
  "Vent de face moyen (km/h, négatif = arrière)", "Destination",
]

/// Texte CSV de l'historique (du plus ancien au plus récent), séparateur « ; », fins de ligne Windows.
public func historiqueCsv(_ liste: [ResumeTrajet]) -> String {
  let lignes = liste.sorted { $0.debut < $1.debut }.map { r -> String in
    let d = detailsTrajet(r)
    return [
      texteDate(r.debut), texteHeure(r.debut), texteHeure(r.fin), nombreCsv(d.dureeMin, 0), nombreCsv(r.distanceKm, 1),
      nombreCsv(r.energieKwh, 2), nombreCsv(d.kwh100, 1), nombreCsv(d.vitesseMoyKmh, 0), nombreCsv(r.batterieDebutPct, 0),
      nombreCsv(r.batterieFinPct, 0), nombreCsv(d.batterieUtiliseePct, 0), nombreCsv(d.temperatureMoy, 1), nombreCsv(r.tempMin, 1),
      nombreCsv(r.tempMax, 1), nombreCsv(d.temperatureBatterieMoy, 1), nombreCsv(d.ventMoyKmh, 0), nombreCsv(d.ventFaceMoyKmh, 0), texteCsv(r.destination),
    ].joined(separator: ";")
  }
  return ([entetesCsv.joined(separator: ";")] + lignes).joined(separator: "\r\n") + "\r\n"
}

public struct TotauxHistorique: Equatable, Sendable {
  public var trajets: Int
  public var distanceKm, energieKwh, dureeMin: Double
  public var kwh100: Double?
}

/// Totaux d'une liste de trajets (consommation moyenne pondérée par les km).
public func totauxHistorique(_ liste: [ResumeTrajet]) -> TotauxHistorique {
  var t = TotauxHistorique(trajets: liste.count, distanceKm: 0, energieKwh: 0, dureeMin: 0)
  for r in liste {
    t.distanceKm += r.distanceKm
    t.energieKwh += r.energieKwh
    t.dureeMin += detailsTrajet(r).dureeMin
  }
  t.kwh100 = t.distanceKm >= 1 ? t.energieKwh / t.distanceKm * 100 : nil
  return t
}
