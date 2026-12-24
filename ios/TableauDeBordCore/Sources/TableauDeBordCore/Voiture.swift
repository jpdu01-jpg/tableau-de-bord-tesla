// Dialogue avec la voiture par son propre Bluetooth, sans boîtier ni abonnement. Portage de Voiture.kt (Android).
// D'après le protocole publié par Tesla : https://github.com/teslamotors/vehicle-command (pkg/protocol/protocol.md).
//
// 1. L'app possède une clé, que la voiture accepte une fois pour toutes (carte posée sur la console, puis accord à l'écran).
//    Cette clé a le rôle « Vehicle Monitor » : elle peut lire les données, jamais ouvrir ni commander la voiture.
// 2. À chaque connexion, l'app et la voiture s'accordent sur un secret commun (échange de clés), qui chiffre la suite.
// 3. L'app demande l'état de conduite, la charge et la climatisation ; la voiture répond, chiffré.
//
// Tout est pur ici (aucun Bluetooth) : les messages d'exemple de Tesla servent de tests.
import CryptoKit
import Foundation
import zlib

public let serviceTesla = "00000211-B2D1-43F0-9B88-960CEBF8B91E"
public let versVoiture = "00000212-B2D1-43F0-9B88-960CEBF8B91E"
public let depuisVoiture = "00000213-B2D1-43F0-9B88-960CEBF8B91E"

/// Partie de la voiture à qui l'on parle : sécurité (portes, clés) ou écran central (conduite, navigation).
public enum Domaine: Int64, Sendable { case securite = 2, ecran = 3 }

public typealias CleVoiture = P256.KeyAgreement.PrivateKey

/// VIN valide : 17 lettres et chiffres, sans I, O ni Q.
public func vinValide(_ vin: String) -> Bool { vin.wholeMatch(of: /[A-HJ-NPR-Z0-9]{17}/) != nil }

/// Nom Bluetooth de la voiture : S + début de l'empreinte SHA-1 du VIN + C.
public func nomBluetooth(vin: String) -> String { "S" + hex(Array(sha1(Array(vin.utf8)).prefix(8))) + "C" }

func hex(_ o: [UInt8]) -> String { o.map { String(format: "%02x", $0) }.joined() }
private func sha1(_ o: [UInt8]) -> [UInt8] { Array(Insecure.SHA1.hash(data: o)) } // imposé par Tesla

// ---------- Morceaux Bluetooth ----------

/// Un message voyage précédé de sa longueur (2 octets) et découpé en morceaux.
public func avecLongueur(_ message: [UInt8]) -> [UInt8] {
  [UInt8(truncatingIfNeeded: message.count >> 8), UInt8(truncatingIfNeeded: message.count)] + message
}

/// Recolle les morceaux reçus. Un silence de plus d'une seconde jette le début d'un message incomplet.
public struct Recollage: Sendable {
  private static let tailleMax = 1024
  private var tampon: [UInt8] = []
  private var dernier = -Double.infinity
  public init() {}

  public mutating func ajouter(_ morceau: [UInt8], maintenantMs: Double) -> [[UInt8]] {
    if maintenantMs - dernier > 1000 { tampon = [] }
    dernier = maintenantMs
    tampon += morceau
    var messages: [[UInt8]] = []
    while tampon.count >= 2 {
      let longueur = Int(tampon[0]) * 256 + Int(tampon[1])
      if longueur > Self.tailleMax { tampon = []; break }
      if tampon.count < 2 + longueur { break }
      messages.append(Array(tampon[2..<(2 + longueur)]))
      tampon.removeFirst(2 + longueur)
    }
    return messages
  }
}

// ---------- Clés ----------

/// Clé publique au format Tesla : 04, puis x et y sur 32 octets.
public func octetsClePublique(_ cle: CleVoiture) -> [UInt8] { Array(cle.publicKey.x963Representation) }

/// Secret commun : ECDH, puis 16 premiers octets de SHA-1 (imposé par Tesla) ; nil si la clé de la voiture est illisible.
func secretCommun(_ privee: CleVoiture, voiture: [UInt8]) -> [UInt8]? {
  guard voiture.count == 65, voiture[0] == 4,
        let publique = try? P256.KeyAgreement.PublicKey(x963Representation: voiture),
        let x = try? privee.sharedSecretFromKeyAgreement(with: publique) else { return nil }
  return Array(sha1(x.withUnsafeBytes { Array($0) }).prefix(16))
}

/// Demande d'ajout de la clé de l'app, rôle « Vehicle Monitor » (lecture seule). La voiture attend ensuite une carte
/// posée sur le lecteur de la console et un accord sur son écran.
public func demandeAjoutCle(_ clePublique: [UInt8]) -> [UInt8] {
  let roleLectureSeule: Int64 = 5 // ROLE_VEHICLE_MONITOR
  let operation = proto {
    $0.message(16) { // WhitelistOperation
      $0.message(5) { // addKeyToWhitelistAndAddPermissions
        $0.message(1) { $0.octets(1, clePublique) }
        $0.entier(4, roleLectureSeule)
      }
      $0.message(6) { $0.entier(1, 6) } // type de clé : iPhone
    }
  }
  return proto { $0.message(1) { $0.octets(2, operation); $0.entier(3, 2) } } // 2 = autorisé par la carte présentée
}

// ---------- Session chiffrée ----------

/// Ce que contient une réponse de la voiture.
public enum ReponseVoiture: Equatable, Sendable {
  /// Session ouverte ou remise à jour.
  case sessionPrete
  /// La voiture ne connaît pas la clé de l'app : il faut l'ajouter.
  case cleInconnue
  case contenu([UInt8])
  /// Refus de la voiture (numéro d'erreur Tesla). `rouvrir` : la session doit être rouverte avant de recommencer.
  case refus(erreur: Int, rouvrir: Bool)
  /// Message pour quelqu'un d'autre, périmé ou illisible.
  case ignoree
}

/// Une demande envoyée : ses octets, et de quoi reconnaître sa réponse.
public struct DemandeVoiture: Sendable {
  public let octets: [UInt8]
  let adresse: [UInt8]
  let uuid: [UInt8]
  let empreinte: [UInt8]? // signature de la demande : elle authentifie aussi la réponse
}

private enum Tag: UInt8 { case type = 0, domaine, vin, epoque, expire, compteur, defi, drapeaux, empreinte, erreur }

/// Informations signées avec le message : suite de (étiquette, longueur, valeur), terminée par ff.
private struct Meta {
  private var o: [UInt8] = []
  mutating func ajouter(_ tag: Tag, _ v: [UInt8]) { o += [tag.rawValue, UInt8(truncatingIfNeeded: v.count)] + v }
  mutating func nombre(_ tag: Tag, _ v: UInt32) { ajouter(tag, [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: v >> UInt32($0)) }) }
  var fin: [UInt8] { o + [0xff] }
}

/// Session chiffrée avec une partie de la voiture. `hasard` : octets aléatoires (fixes dans les tests).
public final class SessionVoiture {
  private static let dureeDemandeS = 5.0
  private static let reponseChiffree: UInt32 = 2
  // L'état de conduite dépasse souvent la taille permise en Bluetooth : la voiture refuse alors (erreur 25). On accepte
  // donc une réponse compressée. Ces deux drapeaux ne sont pas dans la documentation de Tesla, mais relevés par d'autres
  // projets : https://github.com/teslamotors/vehicle-command/issues/547 et https://github.com/yoziru/tesla-ble/pull/142
  private static let reponseCompressee: UInt32 = 8
  private static let compressionAcceptee: UInt32 = 16
  private static let erreurTropLongue = 25
  private static let aesGcmPersonnalise: UInt8 = 5
  private static let hmacSession: UInt8 = 6
  private static let aesGcmReponse: UInt8 = 9
  private static let erreursCle: Set<Int> = [3, 4] // inconnue, inactive
  private static let erreursSession: Set<Int> = [5, 6, 15, 17, 26] // signature, compteur, époque, délai dépassé, compteur répété

  private let vin: String
  private let clePrivee: CleVoiture
  private let clePublique: [UInt8]
  private let domaine: Domaine
  private let hasard: (Int) -> [UInt8]
  private var secret: [UInt8]?
  private var epoque: [UInt8] = []
  private var compteur: UInt32 = 0
  private var zeroMs = 0.0 // heure du téléphone quand l'horloge de la voiture valait 0
  private var compteursRecus: Set<UInt32> = [] // une réponse déjà vue est refusée
  private var demandeDesCompteurs: [UInt8]? // uuid de la demande concernée

  public init(vin: String, cle: CleVoiture, domaine: Domaine = .ecran, hasard: @escaping (Int) -> [UInt8] = octetsAleatoires) {
    self.vin = vin
    clePrivee = cle
    clePublique = octetsClePublique(cle)
    self.domaine = domaine
    self.hasard = hasard
  }

  public var prete: Bool { secret != nil }
  public func fermer() { secret = nil }

  private func entete(_ e: inout EcritureProto, _ adresse: [UInt8]) {
    e.message(6) { $0.entier(1, domaine.rawValue) }
    e.message(7) { $0.octets(2, adresse) }
  }

  /// Première demande de chaque connexion : la clé publique et l'horloge de la voiture.
  public func demanderSession() -> DemandeVoiture {
    let adresse = hasard(16), uuid = hasard(16)
    let octets = proto {
      entete(&$0, adresse)
      $0.message(14) { $0.octets(1, clePublique) }
      $0.octets(51, uuid)
    }
    return DemandeVoiture(octets: octets, adresse: adresse, uuid: uuid, empreinte: nil)
  }

  /// Chiffre une demande (AES-GCM) ; nil si la session n'est pas prête. `compression` : accepter une réponse compressée.
  public func chiffrer(_ contenu: [UInt8], maintenantMs: Double, compression: Bool = false) -> DemandeVoiture? {
    guard let cle = secret else { return nil }
    compteur &+= 1
    let drapeaux = Self.reponseChiffree | (compression ? Self.compressionAcceptee : 0)
    let expire = UInt32(max(0, min(Double(UInt32.max), ((maintenantMs - zeroMs) / 1000).rounded(.down) + Self.dureeDemandeS)))
    var meta = Meta()
    meta.ajouter(.type, [Self.aesGcmPersonnalise])
    meta.ajouter(.domaine, [UInt8(domaine.rawValue)])
    meta.ajouter(.vin, Array(vin.utf8))
    meta.ajouter(.epoque, epoque)
    meta.nombre(.expire, expire)
    meta.nombre(.compteur, compteur)
    meta.nombre(.drapeaux, drapeaux)
    let nonce = hasard(12)
    guard let n = try? AES.GCM.Nonce(data: nonce),
          let boite = try? AES.GCM.seal(contenu, using: SymmetricKey(data: cle), nonce: n, authenticating: Array(SHA256.hash(data: meta.fin)))
    else { return nil }
    let signature = Array(boite.tag)
    let adresse = hasard(16), uuid = hasard(16)
    let octets = proto {
      entete(&$0, adresse)
      $0.octets(10, Array(boite.ciphertext))
      $0.message(13) {
        $0.message(1) { $0.octets(1, clePublique) }
        $0.message(5) {
          $0.octets(1, epoque); $0.octets(2, nonce); $0.entier(3, Int64(compteur)); $0.fixe32(4, expire); $0.octets(5, signature)
        }
      }
      $0.octets(51, uuid)
      $0.entier(52, Int64(drapeaux))
    }
    return DemandeVoiture(octets: octets, adresse: adresse, uuid: uuid, empreinte: [Self.aesGcmPersonnalise] + signature)
  }

  /// Lit un message reçu, en réponse à `demande`.
  public func lire(_ octets: [UInt8], demande: DemandeVoiture, maintenantMs: Double) -> ReponseVoiture {
    guard let m = lireProto(octets), m.message(7)?.entier(1) == domaine.rawValue,
          m.message(6)?.octets(2) == demande.adresse else { return .ignoree }
    if let pour = m.octets(50), !pour.isEmpty, pour != demande.uuid { return .ignoree }
    let erreur = Int(m.message(12)?.entier(2) ?? 0)

    if let info = m.octets(15) {
      guard let s = lireProto(info) else { return .ignoree }
      if s.entier(5) == 1 { return .cleInconnue }
      guard ouvrir(info, s, uuid: demande.uuid, signature: m.message(13)?.message(6)?.octets(1), maintenantMs: maintenantMs) else { return .ignoree }
      // une session jointe à un refus : à jour, il suffit de recommencer la demande
      return erreur == 0 ? .sessionPrete : .refus(erreur: erreur, rouvrir: false)
    }
    if Self.erreursCle.contains(erreur) { return .cleInconnue }
    // « Trop longue » arrive sans contenu, avec une signature invérifiable : sans danger, elle fait seulement échouer la demande.
    let tropLongue = erreur == Self.erreurTropLongue && (m.octets(10) ?? []).isEmpty
    let refus = ReponseVoiture.refus(erreur: erreur, rouvrir: Self.erreursSession.contains(erreur))
    if erreur != 0 && (m.message(13) == nil || tropLongue) { return refus }

    // Une réponse non chiffrée n'est pas authentifiée : on ne l'accepte pas.
    guard let contenu = m.octets(10), let gcm = m.message(13)?.message(9), let cle = secret, let empreinte = demande.empreinte,
          let nonce = gcm.octets(1), nonce.count == 12, let signature = gcm.octets(3) else { return .ignoree }
    let numero = UInt32(truncatingIfNeeded: gcm.entier(2) ?? 0)
    let drapeaux = UInt32(truncatingIfNeeded: m.entier(52) ?? 0)
    var meta = Meta()
    meta.ajouter(.type, [Self.aesGcmReponse])
    meta.ajouter(.domaine, [UInt8(domaine.rawValue)])
    meta.ajouter(.vin, Array(vin.utf8))
    meta.nombre(.compteur, numero)
    meta.nombre(.drapeaux, drapeaux)
    meta.ajouter(.empreinte, empreinte)
    meta.nombre(.erreur, UInt32(truncatingIfNeeded: erreur))
    guard let n = try? AES.GCM.Nonce(data: nonce), let boite = try? AES.GCM.SealedBox(nonce: n, ciphertext: contenu, tag: signature),
          let clair = try? AES.GCM.open(boite, using: SymmetricKey(data: cle), authenticating: Array(SHA256.hash(data: meta.fin)))
    else { return .ignoree }
    if demandeDesCompteurs != demande.uuid { compteursRecus = []; demandeDesCompteurs = demande.uuid }
    guard compteursRecus.insert(numero).inserted else { return .ignoree }
    if erreur != 0 { return refus }
    if drapeaux & Self.reponseCompressee == 0 { return .contenu(Array(clair)) }
    return decompresser(Array(clair)).map { .contenu($0) } ?? .ignoree // seulement une fois l'authenticité vérifiée
  }

  /// Vérifie l'authenticité de la session envoyée par la voiture, puis l'adopte.
  private func ouvrir(_ info: [UInt8], _ s: MessageProto, uuid: [UInt8], signature: [UInt8]?, maintenantMs: Double) -> Bool {
    guard let voiture = s.octets(2), let cle = secretCommun(clePrivee, voiture: voiture),
          let signature, let nouvelleEpoque = s.octets(3) else { return false }
    var meta = Meta()
    meta.ajouter(.type, [Self.hmacSession])
    meta.ajouter(.vin, Array(vin.utf8))
    meta.ajouter(.defi, uuid)
    let cleSession = HMAC<SHA256>.authenticationCode(for: Array("session info".utf8), using: SymmetricKey(data: cle))
    guard HMAC<SHA256>.isValidAuthenticationCode(signature, authenticating: meta.fin + info, using: SymmetricKey(data: Data(cleSession)))
    else { return false }
    let nouveauCompteur = UInt32(truncatingIfNeeded: s.entier(1) ?? 0)
    // Même époque : le compteur ne recule jamais (la voiture refuse un numéro déjà utilisé).
    compteur = secret == cle && epoque == nouvelleEpoque ? max(compteur, nouveauCompteur) : nouveauCompteur
    secret = cle
    epoque = nouvelleEpoque
    zeroMs = maintenantMs - Double(s.fixe32(4) ?? 0) * 1000
    return true
  }
}

public func octetsAleatoires(_ n: Int) -> [UInt8] {
  var g = SystemRandomNumberGenerator() // générateur cryptographique sur iPhone et Mac
  return (0..<n).map { _ in UInt8.random(in: 0...255, using: &g) }
}

/// Contenu d'une réponse compressée (zlib) ; nil si elle est abîmée ou trop grande.
private func decompresser(_ o: [UInt8]) -> [UInt8]? {
  var taille = uLongf(4096)
  var sortie = [UInt8](repeating: 0, count: Int(taille))
  guard uncompress(&sortie, &taille, o, uLong(o.count)) == Z_OK else { return nil }
  return Array(sortie.prefix(Int(taille)))
}

// ---------- Présence (sans clé, sans garder la voiture éveillée) ----------

/// Demande à la partie sécurité si quelqu'un est à bord. Lisible sans clé ; ne réveille pas l'écran.
public func demanderPresence(hasard: (Int) -> [UInt8] = octetsAleatoires) -> DemandeVoiture {
  let adresse = hasard(16), uuid = hasard(16)
  let octets = proto {
    $0.message(6) { $0.entier(1, Domaine.securite.rawValue) }
    $0.message(7) { $0.octets(2, adresse) }
    $0.octets(10, proto { $0.message(1) { $0.entier(1, 0) } })
    $0.octets(51, uuid)
  }
  return DemandeVoiture(octets: octets, adresse: adresse, uuid: uuid, empreinte: nil)
}

/// true : quelqu'un à bord ; false : personne ; nil : autre message.
public func lirePresence(_ octets: [UInt8], demande: DemandeVoiture) -> Bool? {
  guard let m = lireProto(octets), m.message(6)?.octets(2) == demande.adresse, let etat = m.message(10)?.message(1) else { return nil }
  return etat.entier(4) == 2
}

// ---------- Données de la voiture ----------

public enum DonneesVoiture: Int, Sendable { case conduite = 4, charge = 2, climat = 3 }

/// Action → vehicleAction → getVehicleData → (conduite, charge ou climatisation).
public func demandeDonnees(_ d: DonneesVoiture) -> [UInt8] { proto { $0.message(2) { $0.message(1) { $0.octets(d.rawValue, []) } } } }

/// Réponse de la voiture → message pour la conduite, ou nil si elle est illisible ou refusée.
public func lireDonneesVoiture(_ octets: [UInt8]) -> MessageTesla? {
  guard let r = lireProto(octets), r.message(1)?.entier(1) != 2, let v = r.message(2) else { return nil } // 2 : OPERATIONSTATUS_ERROR
  var m = MessageTesla()
  if let c = v.message(5) {
    m.donnees.puissanceKw = c.entier(103).map { Double(Int32(truncatingIfNeeded: $0)) }
    let rapports = [(2, "P"), (3, "R"), (4, "N"), (5, "D")]
    m.donnees.rapport = c.message(1).flatMap { s in rapports.first { s.present($0.0) }?.1 }
    m.navigation = navigationVoiture(c)
  }
  m.donnees.batteriePct = v.message(3)?.entier(114).map(Double.init)
  m.donnees.chauffageBatterie = v.message(4)?.entier(122).map { $0 != 0 }
  return m
}

/// L'état de conduite décrit toute la navigation : ce qui manque n'existe plus. Une position seule ne suffit pas à
/// conclure qu'un trajet est en cours : il faut aussi un nom ou une distance restante.
/// L'itinéraire (`trace`) n'est pas fourni par la voiture : l'app le calcule (Itineraire.swift).
private func navigationVoiture(_ c: MessageProto) -> ChangementsNavigation {
  var n = ChangementsNavigation()
  let km = c.flottant(9).map { $0 * mileKm }
  let nom = c.texte(7)?.nilSiVide ?? ((km ?? 0) > 0 ? "Destination" : nil)
  guard let nom else {
    n.destinationNom = .some(nil); n.destinationPos = .some(nil); n.trace = .some(nil); n.minutesArrivee = .some(nil)
    n.kmArrivee = .some(nil); n.retardTraficMin = .some(nil); n.batterieArriveePct = .some(nil)
    return n
  }
  var pos: Point?
  if let p = c.message(12), let lat = p.flottant(1), let lon = p.flottant(2), lat != 0 || lon != 0 { pos = Point(lat: lat, lon: lon) }
  n.destinationNom = .some(nom)
  n.destinationPos = .some(pos)
  n.minutesArrivee = .some(c.flottant(8))
  n.kmArrivee = .some(km)
  n.retardTraficMin = .some(c.flottant(10))
  n.batterieArriveePct = .some(c.flottant(11))
  return n
}
