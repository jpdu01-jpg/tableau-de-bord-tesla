// Boîtier Teslogic V2 en Bluetooth (Core Bluetooth) : trames CAN, plusieurs fois par seconde, gratuit.
// Plus besoin de Safari ni de l'extension beacio. Le boîtier choisi une première fois est mémorisé :
// ensuite, connexion automatique au démarrage du trajet, et reconnexion seule si la liaison se coupe
// (y compris écran verrouillé, grâce au mode « bluetooth-central » de l'Info.plist).
import CoreBluetooth
import TableauDeBordCore

@MainActor
@Observable
final class SourceTeslogic: NSObject {
  static let service = CBUUID(string: "FF01")
  static let caracteristique = CBUUID(string: "FF02")

  enum Etat: Equatable { case deconnecte, recherche, connexion, ok, erreur(String) }
  struct Appareil: Identifiable, Equatable {
    let id: UUID
    var nom: String
    var signal: Int
    /// Annonce le service du boîtier Teslogic, ou déjà connecté à l'iPhone avec ce service : très probablement le boîtier.
    var probable: Bool
  }

  private(set) var etat = Etat.deconnecte
  /// Appareils trouvés pendant la recherche (pour choisir le boîtier la première fois).
  private(set) var trouves: [Appareil] = []
  private(set) var paquets = 0

  @ObservationIgnored private var central: CBCentralManager!
  @ObservationIgnored private var peripherique: CBPeripheral?
  @ObservationIgnored private var peripheriques: [UUID: CBPeripheral] = [:]
  @ObservationIgnored private var memoire = MemoireTeslogic()
  @ObservationIgnored private var surDonnees: ((DonneesTeslogic) -> Void)?
  @ObservationIgnored private var actif = false
  @ObservationIgnored private var rechercheDemandee = false

  override init() {
    super.init()
    central = CBCentralManager(delegate: self, queue: nil) // file principale
  }

  /// Démarre : reconnexion au boîtier mémorisé, sinon recherche des appareils autour (à choisir dans la liste).
  func demarrer(_ surDonnees: @escaping (DonneesTeslogic) -> Void) {
    self.surDonnees = surDonnees
    actif = true
    seConnecterOuChercher()
  }

  func arreter() {
    actif = false
    central.stopScan()
    if let p = peripherique { central.cancelPeripheralConnection(p) }
    peripherique = nil
    etat = .deconnecte
  }

  /// Oublie le boîtier mémorisé et relance la recherche (pastille « Voiture » touchée après un échec).
  func rechoisir() {
    Reglages.boitier = nil
    if let p = peripherique { central.cancelPeripheralConnection(p) }
    peripherique = nil
    seConnecterOuChercher()
  }

  func choisir(_ a: Appareil) {
    central.stopScan()
    guard let p = peripheriques[a.id] else { return }
    Reglages.boitier = a.id
    connecter(p)
  }

  private func seConnecterOuChercher() {
    guard actif else { return }
    guard central.state == .poweredOn else {
      rechercheDemandee = true // on attend que le Bluetooth soit prêt (centralManagerDidUpdateState)
      if central.state == .poweredOff { etat = .erreur("Bluetooth éteint") }
      if central.state == .unauthorized { etat = .erreur("Bluetooth non autorisé (Réglages iOS)") }
      return
    }
    if let id = Reglages.boitier, let p = central.retrievePeripherals(withIdentifiers: [id]).first {
      connecter(p)
    } else {
      trouves = []
      etat = .recherche
      // Un boîtier déjà connecté à l'iPhone (par exemple par Safari + beacio) ne s'annonce plus : on le cherche
      // parmi les connexions en cours.
      for p in central.retrieveConnectedPeripherals(withServices: [Self.service]) {
        peripheriques[p.identifier] = p
        trouves.append(Appareil(id: p.identifier, nom: (p.name ?? "Boîtier") + " (déjà connecté)", signal: 0, probable: true))
      }
      central.scanForPeripherals(withServices: nil) // le boîtier n'annonce pas forcément son service
    }
  }

  private func connecter(_ p: CBPeripheral) {
    peripherique = p
    p.delegate = self
    etat = .connexion
    central.connect(p) // sans délai : iOS attend que le boîtier soit à portée
  }

  private func recevoir(_ octets: [UInt8]) {
    paquets += 1
    etat = .ok
    let d = donneesTeslogic(decoderPaquet(octets), &memoire)
    if d != DonneesTeslogic() { surDonnees?(d) }
  }
}

extension SourceTeslogic: CBCentralManagerDelegate, CBPeripheralDelegate {
  nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
    MainActor.assumeIsolated {
      if central.state == .poweredOn && rechercheDemandee { rechercheDemandee = false; seConnecterOuChercher() }
    }
  }

  nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                  advertisementData: [String: Any], rssi RSSI: NSNumber) {
    let nom = peripheral.name ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String)
    let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
    let id = peripheral.identifier, signal = RSSI.intValue
    MainActor.assumeIsolated {
      let annonceService = services.contains(Self.service)
      let probable = annonceService || (nom ?? "").lowercased().contains("teslogic")
      // Appareils sans nom gardés seulement s'ils sont proches (sinon la liste serait envahie)
      guard nom?.isEmpty == false || probable || signal > -70 else { return }
      peripheriques[id] = peripheral
      if let i = trouves.firstIndex(where: { $0.id == id }) {
        trouves[i].signal = signal
        trouves[i].probable = trouves[i].probable || probable
      } else {
        trouves.append(Appareil(id: id, nom: nom.flatMap { $0.isEmpty ? nil : $0 } ?? "Sans nom (\(id.uuidString.prefix(4)))",
                                signal: signal, probable: probable))
      }
      // Boîtier probable en tête, puis le plus proche
      trouves.sort { ($0.probable ? 1 : 0, $0.signal) > ($1.probable ? 1 : 0, $1.signal) }
    }
  }

  nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
    MainActor.assumeIsolated { peripheral.discoverServices([Self.service]) }
  }

  nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
    MainActor.assumeIsolated {
      etat = .erreur("connexion impossible")
      if actif { central.connect(peripheral) }
    }
  }

  nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
    MainActor.assumeIsolated {
      guard actif else { return }
      etat = .erreur("connexion perdue")
      central.connect(peripheral) // reconnexion automatique dès que le boîtier revient
    }
  }

  nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
    MainActor.assumeIsolated {
      guard let s = peripheral.services?.first(where: { $0.uuid == Self.service }) else {
        etat = .erreur("ce n'est pas un boîtier Teslogic")
        return
      }
      peripheral.discoverCharacteristics([Self.caracteristique], for: s)
    }
  }

  nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
    MainActor.assumeIsolated {
      guard let c = service.characteristics?.first(where: { $0.uuid == Self.caracteristique }) else { return }
      peripheral.setNotifyValue(true, for: c)
    }
  }

  nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
    guard let valeur = characteristic.value else { return }
    let octets = [UInt8](valeur)
    MainActor.assumeIsolated { recevoir(octets) }
  }
}
