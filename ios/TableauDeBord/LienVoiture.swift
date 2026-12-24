// Liaison Core Bluetooth avec la voiture : recherche, connexion, envoi et réception de messages entiers.
// Une seule opération à la fois ; chacune attend sa réponse, avec un délai maximal.
import CoreBluetooth
import TableauDeBordCore

struct ErreurVoiture: Error { let message: String }

@MainActor
final class LienVoiture: NSObject {
  private static let service = CBUUID(string: serviceTesla)
  private static let ecriture = CBUUID(string: versVoiture)
  private static let lecture = CBUUID(string: depuisVoiture)

  private var central: CBCentralManager!
  private var nomCherche: String?
  private var trouvee: CBPeripheral?
  private var voiture: CBPeripheral?
  private var versElle: CBCharacteristic?
  private var recus: [[UInt8]] = []
  private var recollage = Recollage()
  // Avancement, mis à jour par iOS
  private var connectee = false
  private var coupee = false
  private var abonnee = false
  private var echec: String?
  private var morceauEcrit = false
  private var reprise: CheckedContinuation<Void, Never>?

  override init() {
    super.init()
    central = CBCentralManager(delegate: self, queue: nil) // file principale ; demande l'autorisation Bluetooth
  }

  // ---------- Attente ----------

  /// Attend que `condition` soit vraie ; false au bout de `secondes`. Une liaison coupée ou un refus d'iOS lève une erreur.
  private func attendre(_ secondes: Double, _ condition: () -> Bool) async throws -> Bool {
    let fin = ContinuousClock.now + .seconds(secondes)
    while true {
      try Task.checkCancellation()
      if condition() { return true }
      if let e = echec { throw ErreurVoiture(message: e) }
      if coupee { throw ErreurVoiture(message: "Liaison coupée, nouvel essai…") }
      let reste = fin - ContinuousClock.now
      if reste <= .zero { return false }
      let minuteur = Task { [weak self] in
        try? await Task.sleep(for: reste)
        if !Task.isCancelled { self?.reveiller() }
      }
      await withTaskCancellationHandler {
        await withCheckedContinuation { c in
          reprise = c
          if Task.isCancelled { reveiller() }
        }
      } onCancel: {
        Task { @MainActor [weak self] in self?.reveiller() }
      }
      minuteur.cancel()
    }
  }

  /// Un événement est arrivé : l'attente en cours revérifie sa condition.
  private func reveiller() {
    reprise?.resume()
    reprise = nil
  }

  // ---------- Opérations ----------

  /// Trouve la voiture (déjà connue de cet iPhone, déjà connectée par l'app Tesla, ou par recherche), puis s'y connecte.
  /// Renvoie son identifiant iOS, à mémoriser : la reconnexion marche alors aussi écran verrouillé.
  func ouvrir(nom: String, connu: UUID?) async throws -> UUID {
    echec = nil
    coupee = false
    // état connu en un instant, sauf la première fois : iOS attend la réponse à la demande d'autorisation
    _ = try await attendre(60) { ![.unknown, .resetting].contains(central.state) }
    guard central.state == .poweredOn else {
      let raison = switch central.state {
        case .unauthorized: "Bluetooth non autorisé (Réglages iOS → Tableau de bord)"
        case .poweredOff: "Bluetooth éteint sur l'iPhone"
        default: "Bluetooth indisponible"
      }
      throw ErreurVoiture(message: raison)
    }
    if let connu, let p = central.retrievePeripherals(withIdentifiers: [connu]).first {
      if try await connecter(p, delai: 20) { return p.identifier }
      fermer() // peut-être un identifiant périmé : on cherche à nouveau
      coupee = false
    }
    // La voiture déjà reliée à l'iPhone par l'app Tesla peut ne plus s'annoncer.
    trouvee = central.retrieveConnectedPeripherals(withServices: [Self.service]).first { $0.name == nom }
    if trouvee == nil {
      nomCherche = nom
      central.scanForPeripherals(withServices: nil) // la voiture n'annonce pas ce service : on la reconnaît à son nom
      defer { central.stopScan(); nomCherche = nil }
      _ = try await attendre(25) { trouvee != nil }
    }
    guard let p = trouvee else { throw ErreurVoiture(message: "Voiture introuvable (trop loin, ou VIN incorrect)") }
    guard try await connecter(p, delai: 20) else { throw ErreurVoiture(message: "Connexion à la voiture impossible") }
    return p.identifier
  }

  private func connecter(_ p: CBPeripheral, delai: Double) async throws -> Bool {
    voiture = p
    p.delegate = self
    connectee = false
    abonnee = false
    versElle = nil
    recus = []
    recollage = Recollage()
    central.connect(p)
    guard try await attendre(delai, { connectee }) else { return false }
    p.discoverServices([Self.service])
    guard try await attendre(10, { abonnee }) else { throw ErreurVoiture(message: "Service Tesla sans réponse") }
    return true
  }

  func envoyer(_ message: [UInt8]) async throws {
    guard let p = voiture, let c = versElle else { throw ErreurVoiture(message: "Voiture déconnectée") }
    // « withoutResponse » donne la taille d'un vrai paquet ; l'autre valeur (512) suppose des écritures longues
    let taille = max(20, p.maximumWriteValueLength(for: .withoutResponse))
    let octets = avecLongueur(message)
    for debut in stride(from: 0, to: octets.count, by: taille) {
      morceauEcrit = false
      p.writeValue(Data(octets[debut..<min(debut + taille, octets.count)]), for: c, type: .withResponse)
      guard try await attendre(5, { morceauEcrit }) else { throw ErreurVoiture(message: "Envoi à la voiture impossible") }
    }
  }

  /// Prochain résultat que `lire` reconnaît parmi les messages reçus ; nil au bout de `secondes`.
  func recevoir<R>(_ secondes: Double, _ lire: ([UInt8]) -> R?) async throws -> R? {
    var resultat: R?
    _ = try await attendre(secondes) {
      while resultat == nil, !recus.isEmpty { resultat = lire(recus.removeFirst()) }
      return resultat != nil
    }
    return resultat
  }

  func fermer() {
    if let p = voiture { central.cancelPeripheralConnection(p) }
    voiture = nil
    versElle = nil
    trouvee = nil
    recus = []
  }
}

extension LienVoiture: CBCentralManagerDelegate, CBPeripheralDelegate {
  nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
    MainActor.assumeIsolated {
      if voiture != nil && central.state != .poweredOn { coupee = true } // Bluetooth éteint en route
      reveiller()
    }
  }

  nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                  advertisementData: [String: Any], rssi RSSI: NSNumber) {
    let annonce = advertisementData[CBAdvertisementDataLocalNameKey] as? String
    MainActor.assumeIsolated {
      guard let nom = nomCherche, trouvee == nil, annonce == nom || peripheral.name == nom else { return }
      trouvee = peripheral
      reveiller()
    }
  }

  nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
    MainActor.assumeIsolated {
      guard peripheral === voiture else { return }
      connectee = true
      reveiller()
    }
  }

  nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
    MainActor.assumeIsolated { perdre(peripheral) }
  }

  nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
    MainActor.assumeIsolated { perdre(peripheral) }
  }

  /// `voiture` est déjà vide quand c'est l'app qui a fermé la liaison.
  private func perdre(_ p: CBPeripheral) {
    guard p === voiture else { return }
    coupee = true
    reveiller()
  }

  private func echouer(_ message: String) {
    echec = message
    reveiller()
  }

  nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
    MainActor.assumeIsolated {
      guard let s = peripheral.services?.first(where: { $0.uuid == Self.service }) else { return echouer("Service Tesla absent") }
      peripheral.discoverCharacteristics([Self.ecriture, Self.lecture], for: s)
    }
  }

  nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
    MainActor.assumeIsolated {
      let c = service.characteristics ?? []
      guard let e = c.first(where: { $0.uuid == Self.ecriture }), let l = c.first(where: { $0.uuid == Self.lecture })
      else { return echouer("Service Tesla incomplet") }
      versElle = e
      peripheral.setNotifyValue(true, for: l)
    }
  }

  nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
    let refuse = error != nil
    MainActor.assumeIsolated {
      if refuse { return echouer("Abonnement à la voiture refusé") }
      abonnee = true
      reveiller()
    }
  }

  nonisolated func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
    let refuse = error != nil
    MainActor.assumeIsolated {
      if refuse { return echouer("Envoi à la voiture refusé") }
      morceauEcrit = true
      reveiller()
    }
  }

  nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
    guard let valeur = characteristic.value else { return }
    let octets = [UInt8](valeur)
    MainActor.assumeIsolated {
      recus += recollage.ajouter(octets, maintenantMs: ProcessInfo.processInfo.systemUptime * 1000)
      reveiller()
    }
  }
}
