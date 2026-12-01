// Valeurs reçues de la voiture via Teslemetry (portage de src/lib/teslemetry.js et src/lib/teslaStream.js).
//
// Flux : GET https://api.teslemetry.com/sse/{VIN}?topics=data,state (en-tête « Authorization: Bearer <jeton> ») :
//   event: data  → { vin, createdAt, isCache, data: { VehicleSpeed: 34.8, Location: { latitude, longitude }, … } }
//   event: state → { vin, createdAt, state: 'online' | 'asleep' | 'offline' }
// Une valeur null = « invalide » (ex. pas de destination). Unités américaines (mph, miles), comme Tesla.
// Une app native n'est pas soumise au CORS : plus besoin du relais Cloudflare pour lire ce flux.
import Foundation

let mileKm = 1.609344

/// Une valeur de champ Tesla.
public enum ValeurTesla: Equatable, Sendable {
  case nul
  case nombre(Double)
  case texte(String)
  case booleen(Bool)
  case position(Point)
  case autre(String) // objet non reconnu, gardé en texte JSON pour l'affichage

  public var nombre: Double? { if case .nombre(let n) = self { return n }; return nil }
  public var texte: String? { if case .texte(let t) = self { return t }; return nil }
  public var position: Point? { if case .position(let p) = self { return p }; return nil }
}

/// Champs reçus dans un message (seuls les champs présents ; une valeur .nul = champ reçu mais invalide).
public typealias ChampsTesla = [String: ValeurTesla]

/// Champs à cocher dans la console Teslemetry (le streaming est facturé par signal : ne pas en ajouter sans le dire).
public let champsTeslemetry = [
  "DestinationName", "DestinationLocation", "RouteLine", "MinutesToArrival", "MilesToArrival",
  "RouteTrafficMinutesDelay", "ExpectedEnergyPercentAtTripArrival",
  "BatteryLevel", "PackVoltage", "PackCurrent",
  "Gear", // rapport de boîte : la mise en P coupe les trajets même sans boîtier
  "BatteryHeaterOn", // chauffage de la batterie (voyant de préchauffage) : envoyé seulement quand il change
]

/// Au démarrage, Teslemetry renvoie d'abord les dernières valeurs connues (cache) : au-delà de 10 min, on les ignore.
public let ageMaxCacheMs = 10.0 * 60000

let prefixes = ["Gear": "ShiftState"] // « ShiftStateD » → « D »

/// Valeur JSON Teslemetry → valeur de l'app (positions en Point, rapport en lettre).
public func valeurTeslemetry(_ nom: String, _ v: Any?) -> ValeurTesla {
  switch v {
  case nil, is NSNull: return .nul
  case let n as NSNumber where CFGetTypeID(n) == CFBooleanGetTypeID(): return .booleen(n.boolValue)
  case let n as NSNumber: return .nombre(n.doubleValue)
  case let s as String:
    if let prefixe = prefixes[nom], s.hasPrefix(prefixe) {
      let reste = String(s.dropFirst(prefixe.count))
      return reste.isEmpty ? .nul : .texte(reste)
    }
    return .texte(s)
  case let o as [String: Any]:
    if let lat = (o["latitude"] as? NSNumber)?.doubleValue, let lon = (o["longitude"] as? NSNumber)?.doubleValue {
      return .position(Point(lat: lat, lon: lon))
    }
    let json = (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])).flatMap { String(data: $0, encoding: .utf8) }
    return .autre(json ?? "?")
  default: return .autre(String(describing: v!))
  }
}

/// Date ISO 8601 (avec ou sans fractions de seconde) → millisecondes depuis 1970.
func lireDateISO(_ s: String?) -> Double? {
  guard let s else { return nil }
  let f = ISO8601DateFormatter()
  f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
  if let d = f.date(from: s) { return d.timeIntervalSince1970 * 1000 }
  f.formatOptions = [.withInternetDateTime]
  return f.date(from: s).map { $0.timeIntervalSince1970 * 1000 }
}

public enum EvenementTeslemetry: Equatable, Sendable {
  case donnees(champs: ChampsTesla, t: Double, cache: Bool)
  case etat(String)
  case perime
  case autre
}

/// Interprète un événement du flux pour notre voiture.
public func interpreterTeslemetry(_ texte: String, vin: String, maintenantMs: Double) -> EvenementTeslemetry {
  guard let octets = texte.data(using: .utf8),
        let m = (try? JSONSerialization.jsonObject(with: octets)) as? [String: Any] else { return .autre }
  if let v = m["vin"] as? String, v != vin { return .autre }
  let t = lireDateISO(m["createdAt"] as? String) ?? maintenantMs
  if let etat = m["state"] as? String { return .etat(etat) }
  guard let data = m["data"] as? [String: Any] else { return .autre }
  let cache = (m["isCache"] as? Bool) ?? false
  if cache && maintenantMs - t > ageMaxCacheMs { return .perime }
  var champs = ChampsTesla()
  for (nom, v) in data { champs[nom] = valeurTeslemetry(nom, v) }
  return .donnees(champs: champs, t: t, cache: cache)
}

/// Résumé de la configuration Teslemetry de la voiture (GET /api/config/{vin}).
public func resumerConfigTeslemetry(_ config: [String: Any]) -> (nbChamps: Int, manquants: [String], allocationPct: Double?)? {
  guard let champs = config["fields"] as? [String: Any] else { return nil }
  return (champs.count, champsTeslemetry.filter { champs[$0] == nil },
          (config["streaming_allowance_percent"] as? NSNumber)?.doubleValue)
}

/// Texte court pour le diagnostic (les longues chaînes, comme RouteLine, sont coupées).
public func texteValeur(_ v: ValeurTesla?, max: Int = 40) -> String {
  let s: String
  switch v {
  case nil, .nul?: return "—"
  case .position(let p)?: return "\(nombreJS(p.lat)), \(nombreJS(p.lon))"
  case .nombre(let n)?: s = nombreJS(n)
  case .texte(let t)?: s = t
  case .booleen(let b)?: s = b ? "true" : "false"
  case .autre(let a)?: s = a
  }
  return s.count > max ? "\(s.prefix(max))… (\(s.count) caractères)" : s
}

/// Nombre écrit comme en JavaScript (« 64 » et non « 64.0 »).
func nombreJS(_ n: Double) -> String {
  n == n.rounded() && abs(n) < 1e15 ? String(Int(n)) : String(n)
}

// ---------- Conversion des champs Tesla en données du tableau de bord ----------

public enum UniteRegulateur: Sendable { case kmh, mph }

/// Unité de CruiseSetSpeed, devinée en roulant (régulateur engagé : vitesse GPS proche de la consigne).
public func devinerUniteRegulateur(consigne: Double?, vitesseGpsKmh: Double?) -> UniteRegulateur? {
  guard let consigne, consigne > 0, let v = vitesseGpsKmh, v >= 50 else { return nil }
  let ecartKmh = abs(consigne - v), ecartMph = abs(consigne * mileKm - v)
  if min(ecartKmh, ecartMph) > 8 { return nil } // régulateur probablement pas engagé
  return ecartMph < ecartKmh ? .mph : .kmh
}

/// Ce que l'app garde d'un message à l'autre (tension et courant arrivent séparément).
public struct MemoireTesla: Sendable {
  public var tension: Double?, courant: Double?
  public var puissanceDirecte = false
  public var niveauRecu = false
  public init() {}
}

/// Données du tableau de bord tirées d'un message (nil = rien de nouveau ; regulateurKmh == .some(nil) = régulateur coupé).
public struct DonneesTesla: Equatable, Sendable {
  public var puissanceKw: Double?
  public var regulateurKmh: Double??
  public var rapport: String?
  public var batteriePct: Double?
  public var chauffageBatterie: Bool? // nil = pas reçu dans ce message
  public init() {}
}

public func donneesTesla(_ champs: ChampsTesla, _ memoire: inout MemoireTesla, unite: UniteRegulateur = .kmh) -> DonneesTesla {
  var d = DonneesTesla()
  if let v = champs["PackVoltage"] { memoire.tension = v.nombre }
  if let c = champs["PackCurrent"] { memoire.courant = c.nombre }
  if let p = champs["Power"] {
    // Champ « Power » (kW, négatif en récupération) : prioritaire sur tension × courant.
    memoire.puissanceDirecte = true
    if let kw = p.nombre { d.puissanceKw = kw }
  } else if !memoire.puissanceDirecte, champs["PackVoltage"] != nil || champs["PackCurrent"] != nil,
            let u = memoire.tension, let i = memoire.courant {
    d.puissanceKw = u * i / 1000 // courant positif = la batterie se décharge
  }
  if let c = champs["CruiseSetSpeed"] {
    if let n = c.nombre, n > 0 { d.regulateurKmh = .some(unite == .mph ? n * mileKm : n) } else { d.regulateurKmh = .some(nil) }
  }
  // Rapport de boîte : la mise en P marque la fin du trajet.
  if let r = champs["Gear"]?.texte, ["P", "R", "N", "D"].contains(r) { d.rapport = r }
  // Chauffage de la batterie en marche (préchauffage avant un Superchargeur, ou batterie froide)
  if let c = champs["BatteryHeaterOn"] { d.chauffageBatterie = c == .booleen(true) }
  // BatteryLevel n'est envoyé que quand il varie d'au moins 1 % : en attendant, on affiche Soc.
  if let b = champs["BatteryLevel"]?.nombre {
    memoire.niveauRecu = true
    d.batteriePct = b
  } else if let soc = champs["Soc"]?.nombre, !memoire.niveauRecu {
    d.batteriePct = arrondiJS(soc)
  }
  return d
}
