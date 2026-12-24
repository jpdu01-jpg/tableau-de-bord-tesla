// Carte de navigation (Apple Plans / MapKit, gratuit, sans clé) : suit la voiture, sens de la marche vers le haut,
// tracé de l'itinéraire Tesla et destination. La carte ne réagit pas aux doigts : toucher l'écran change d'affichage.
import MapKit
import SwiftUI
import TableauDeBordCore

struct Carte: View {
  @Environment(Tableau.self) private var t
  let e: Ecran
  @State private var camera: MapCameraPosition = .automatic

  var body: some View {
    let position = t.conduite.position
    ZStack(alignment: .top) {
      Map(position: $camera, interactionModes: []) {
        if let trace = e.navigation.trace, trace.count >= 2 {
          let points = trace.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
          MapPolyline(coordinates: points).stroke(Color(hex: 0x0b2a66), style: StrokeStyle(lineWidth: 11, lineCap: .round, lineJoin: .round))
          MapPolyline(coordinates: points).stroke(Color.bleuTesla, style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
        }
        if let d = e.navigation.destinationPos {
          Marker(e.navigation.destinationNom ?? "Destination", systemImage: "flag.fill",
                 coordinate: CLLocationCoordinate2D(latitude: d.lat, longitude: d.lon)).tint(Color.bleuTesla)
        }
        // Stations Tesla (rouge, « T ») et Electra (vert, éclair), plus petites quand la carte est dézoomée
        ForEach(stationsProches(bornesRecharge, position: position?.point)) { s in
          Annotation("", coordinate: CLLocationCoordinate2D(latitude: s.lat, longitude: s.lon), anchor: .center) {
            PastilleStation(reseau: s.reseau).scaleEffect((camera.camera?.distance ?? 0) > 6000 ? 0.7 : 1)
          }
        }
        if let p = position {
          Annotation("", coordinate: CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon), anchor: .center) {
            MarqueurVoiture().rotationEffect(.degrees((p.cap ?? 0) - camera.heading))
          }
        }
      }
      // Le relief « réaliste » masque les couleurs du trafic (vérifié à Paris) : carte à plat, bâtiments toujours visibles
      .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll, showsTraffic: true))
      .mapControls {} // pas de boussole ni de boutons : la carte suit la voiture
      .environment(\.colorScheme, .dark)
      .allowsHitTesting(false)
      .onChange(of: position) { _, p in suivre(p, vitesse: e.vitesseKmh) }
      .onAppear { suivre(position, vitesse: e.vitesseKmh, anime: false) }

      // Destination en haut (et préchauffage batterie avant une borne non Tesla), informations de l'itinéraire en bas
      VStack(spacing: 4) {
        Text(e.navigation.destinationNom.map { "⚑ \($0)" } ?? (e.navigation.active ? "Itinéraire en cours" : "Aucune destination"))
          .font(.subheadline).foregroundStyle(Color.texte).lineLimit(1)
          .padding(.horizontal, 12).padding(.vertical, 5)
          .background(.black.opacity(0.75), in: .rect(cornerRadius: 12))
        if e.navigation.active, let info = t.infoItineraire { // Bluetooth Tesla : tracé calculé par l'app
          Text(info).font(.caption2).foregroundStyle(Color.doux).lineLimit(1)
            .padding(.horizontal, 10).padding(.vertical, 3)
            .background(.black.opacity(0.75), in: .rect(cornerRadius: 10))
        }
        if let texte = t.prechauffage {
          Text("🔋 \(texte)")
            .font(.subheadline).foregroundStyle(Color.texte).lineLimit(1)
            .padding(.horizontal, 12).padding(.vertical, 5)
            .background(.black.opacity(0.75), in: .rect(cornerRadius: 12))
        }
      }
      .padding(.top, 8)
      if e.navigation.active {
        VStack { Spacer(); InfosItineraire(e: e).padding(.horizontal, 8).padding(.bottom, 26) }
      }
      if position == nil {
        VStack { Spacer(); Text("En attente de la position GPS…").font(.footnote).foregroundStyle(Color.doux); Spacer() }
      }
    }
    .clipShape(.rect(cornerRadius: 14))
  }

  private func suivre(_ p: PositionGPS?, vitesse: Double, anime: Bool = true) {
    guard let p else { return }
    let c = cameraCarte(position: p.point, cap: p.cap, vitesseKmh: vitesse)
    let nouvelle = MapCamera(centerCoordinate: CLLocationCoordinate2D(latitude: c.centre.lat, longitude: c.centre.lon),
                             distance: c.distanceM, heading: c.cap, pitch: c.inclinaison)
    if anime { withAnimation(.linear(duration: 0.9)) { camera = .camera(nouvelle) } } else { camera = .camera(nouvelle) }
  }
}

/// Pastille d'une station : « T » blanc sur rouge pour Tesla, éclair blanc sur vert pour Electra.
struct PastilleStation: View {
  let reseau: String
  var body: some View {
    let tesla = reseau == "tesla"
    ZStack {
      Circle().fill(tesla ? Color(hex: 0xe82127) : Color(hex: 0x12b886))
      Circle().stroke(.white, lineWidth: 1.5)
      if tesla {
        Text("T").font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
      } else {
        Image(systemName: "bolt.fill").font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
      }
    }
    .frame(width: 26, height: 26)
    .shadow(color: .black.opacity(0.5), radius: 2)
  }
}

private extension MapCameraPosition {
  var heading: Double { camera?.heading ?? 0 }
}

struct MarqueurVoiture: View {
  var body: some View {
    ZStack {
      Circle().fill(Color.bleuTesla.opacity(0.25)).frame(width: 40, height: 40)
      Image(systemName: "location.north.fill").font(.system(size: 20)).foregroundStyle(.white)
        .shadow(color: Color.bleuTesla, radius: 6)
    }
  }
}

struct InfosItineraire: View {
  let e: Ecran
  var duree: String {
    guard let m = e.navigation.minutesArrivee else { return "--" }
    return m < 60 ? "\(Int(m.rounded())) min" : "\(Int(m) / 60) h \(String(format: "%02d", Int(m.rounded()) % 60))"
  }
  var body: some View {
    HStack {
      Info("Arrivée", e.heureArrivee?.formatted(date: .omitted, time: .shortened) ?? "--:--", nil)
      Spacer(minLength: 4)
      Info("Restant", nombre(e.navigation.kmArrivee, decimales: (e.navigation.kmArrivee ?? 99) < 10 ? 1 : 0), "km")
      Spacer(minLength: 4)
      Info("Durée", duree, nil)
      Spacer(minLength: 4)
      Info("Trafic", e.navigation.retardTraficMin.map { "+\(nombre($0))" } ?? "--", "min")
      Spacer(minLength: 4)
      Info("Batt. arrivée", nombre(e.navigation.batterieArriveePct), "%")
    }
    .padding(.horizontal, 10).padding(.vertical, 5)
    .background(.black.opacity(0.82), in: .rect(cornerRadius: 12))
    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.bord))
  }
}
