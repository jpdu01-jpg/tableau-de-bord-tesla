// GPS du téléphone (Core Location). Contrairement à Safari, une app native continue de recevoir les positions
// écran verrouillé ou en arrière-plan (mode « location » de l'Info.plist) : plus de trajets perdus.
import CoreLocation
import TableauDeBordCore

@MainActor
final class SourceGPS: NSObject, CLLocationManagerDelegate {
  enum Etat { case attente, ok, refuse }
  private(set) var etat = Etat.attente
  private let gestionnaire = CLLocationManager()
  private var surPosition: ((PositionGPS) -> Void)?
  private var precedente: PositionGPS?
  private var dernierCap: Double?

  override init() {
    super.init()
    gestionnaire.delegate = self
    gestionnaire.desiredAccuracy = kCLLocationAccuracyBestForNavigation
    gestionnaire.activityType = .automotiveNavigation
    gestionnaire.distanceFilter = kCLDistanceFilterNone
    gestionnaire.pausesLocationUpdatesAutomatically = false
  }

  func demarrer(_ surPosition: @escaping (PositionGPS) -> Void) {
    self.surPosition = surPosition
    precedente = nil
    gestionnaire.requestWhenInUseAuthorization()
    gestionnaire.allowsBackgroundLocationUpdates = true
    gestionnaire.showsBackgroundLocationIndicator = true
    gestionnaire.startUpdatingLocation()
  }

  func arreter() {
    gestionnaire.stopUpdatingLocation()
    gestionnaire.allowsBackgroundLocationUpdates = false
    surPosition = nil
  }

  nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    let mesures = locations.map { l in
      (lat: l.coordinate.latitude, lon: l.coordinate.longitude, precision: l.horizontalAccuracy,
       vitesse: l.speed, cap: l.course, t: l.timestamp.timeIntervalSince1970 * 1000)
    }
    MainActor.assumeIsolated {
      for m in mesures where m.precision >= 0 { recevoir(m) }
    }
  }

  private func recevoir(_ m: (lat: Double, lon: Double, precision: Double, vitesse: Double, cap: Double, t: Double)) {
    var p = PositionGPS(lat: m.lat, lon: m.lon, precision: m.precision, t: m.t)
    // Vitesse ou cap parfois absents (valeur négative) : on les calcule depuis la position précédente.
    var vitesse: Double? = m.vitesse >= 0 ? m.vitesse : nil
    var cap: Double? = m.cap >= 0 ? m.cap : nil
    if let prec = precedente {
      let d = distanceM(prec.point, p.point), dt = (p.t - prec.t) / 1000
      if vitesse == nil && dt > 0 { vitesse = d / dt }
      if cap == nil && d > 5 { cap = capDeg(prec.point, p.point) }
    }
    // À l'arrêt, le cap n'a plus de sens : on garde le dernier connu.
    if let cap, (vitesse ?? 0) > 1.5 { dernierCap = cap }
    p.vitesse = max(0, vitesse ?? 0)
    p.cap = dernierCap
    precedente = p
    etat = .ok
    surPosition?(p)
  }

  nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    let refuse = [.denied, .restricted].contains(manager.authorizationStatus)
    MainActor.assumeIsolated { if refuse { etat = .refuse } }
  }
}
