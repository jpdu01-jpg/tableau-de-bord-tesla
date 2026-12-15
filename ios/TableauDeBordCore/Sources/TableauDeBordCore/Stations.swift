// Stations de recharge affichées sur la carte : Superchargeurs Tesla et stations Electra (portage de
// src/lib/stations.js ; liste fabriquée par outils/bornes.py à partir de la base nationale des bornes).
import Foundation

/// Une station rapide de la liste (réseau, nom, position, puissance maximale, nombre de points de charge).
public struct Borne: Decodable, Sendable, Identifiable {
  public var reseau: String
  public var nom: String
  public var lat: Double
  public var lon: Double
  public var kw: Int?
  public var pdc: Int?
  public var id: String { "\(reseau)|\(lat)|\(lon)" }
  public var point: Point { Point(lat: lat, lon: lon) }
  public init(reseau: String, nom: String, lat: Double, lon: Double, kw: Int? = nil, pdc: Int? = nil) {
    self.reseau = reseau; self.nom = nom; self.lat = lat; self.lon = lon; self.kw = kw; self.pdc = pdc
  }
}

/// Toutes les stations de la liste, lues une seule fois.
public let bornesRecharge: [Borne] = {
  guard let url = Bundle.module.url(forResource: "bornes", withExtension: "json"),
        let donnees = try? Data(contentsOf: url),
        let liste = try? JSONDecoder().decode([Borne].self, from: donnees) else { return [] }
  return liste
}()

/// Réseaux montrés sur la carte (la liste contient aussi Ionity et Atlante, pour la commande Siri).
public let reseauxCarte = ["tesla", "electra"]

/// Rayon autour de la voiture : au-delà, la station est hors de la carte même au zoom le plus large.
public let rayonStationsKm = 40.0

/// Stations Tesla et Electra à moins de `rayonKm` de la position, de la plus proche à la plus lointaine.
public func stationsProches(_ bornes: [Borne], position: Point?, rayonKm: Double = rayonStationsKm) -> [Borne] {
  guard let position else { return [] }
  return bornes
    .filter { reseauxCarte.contains($0.reseau) }
    .map { ($0, distanceM(position, $0.point)) }
    .filter { $0.1 <= rayonKm * 1000 }
    .sorted { $0.1 < $1.1 }
    .map(\.0)
}
