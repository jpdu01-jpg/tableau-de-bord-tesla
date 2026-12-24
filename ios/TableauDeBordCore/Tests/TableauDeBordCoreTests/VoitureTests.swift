// Clés et messages d'exemple publiés par Tesla (protocol.md) : ils ne servent qu'aux tests.
import CryptoKit
import Foundation
import Testing
@testable import TableauDeBordCore

private func o(_ h: String) -> [UInt8] {
  let c = Array(h)
  return stride(from: 0, to: c.count, by: 2).map { UInt8(String(c[$0...($0 + 1)]), radix: 16)! }
}
private let vin = "5YJ30123456789ABC"
private let cleApp = try! CleVoiture(rawRepresentation: o("2538CDC29A97C19C1E99A637D6CF4F8C970C118B56EDE1E6323E6D162C4B30DB"))
private let publiqueApp = o("04b2b6bc68c2da0665ce656815594996c62394edd8bea905fe781a754fe6a845a714330902f225e9269d466e05b349981fda9d85cc23c6fb444aa73b629105dc6e")
private let publiqueVoiture = o("04c7a1f47138486aa4729971494878d33b1a24e39571f748a6e16c5955b3d877d3a6aaa0e955166474af5d32c410f439a2234137ad1bb085fd4e8813c958f11d97")
private let secret = o("1b2fce19967b79db696f909cff89ea9a")
private let adresse = o("2c907bd76c640d360b3027dc7404efde")
private let uuid = o("1588d5a30eabc6f8fc9a951b11f6fd11")
private let infoSession = o("0806124104c7a1f47138486aa4729971494878d33b1a24e39571f748a6e16c5955b3d877d3a6aaa0e955166474af5d32c410f439a2234137ad1bb085fd4e8813c958f11d971a104c463f9cc0d3d26906e982ed224adde6255a0a0000")
private let signatureSession = o("996c1fe38331be138f8039c194b14db2198846ed7d8251e6749284d7b32ea002")
private let nonce = o("dbf79447fa156674dae1caed")

private func session(_ hasard: [UInt8]...) -> SessionVoiture {
  var h = hasard
  return SessionVoiture(vin: vin, cle: cleApp) { n in let r = h.removeFirst(); #expect(r.count == n); return r }
}
private func reponseSession(signature: [UInt8] = signatureSession, info: [UInt8] = infoSession, pour: [UInt8] = uuid) -> [UInt8] {
  proto {
    $0.message(6) { $0.octets(2, adresse) }; $0.message(7) { $0.entier(1, 3) }
    $0.message(13) { $0.message(6) { $0.octets(1, signature) } }; $0.octets(15, info); $0.octets(50, pour)
  }
}
/// Session ouverte (heure de la voiture : 2650 s), puis commande d'exemple chiffrée.
private func ouverte(compression: Bool = false) throws -> (SessionVoiture, DemandeVoiture) {
  let s = session(adresse, uuid, nonce, adresse, uuid)
  #expect(s.lire(reponseSession(), demande: s.demanderSession(), maintenantMs: 0) == .sessionPrete)
  return (s, try #require(s.chiffrer(o("120452020801"), maintenantMs: 0, compression: compression)))
}
/// Réponse chiffrée comme le fait la voiture.
private func chiffree(_ clair: [UInt8], _ d: DemandeVoiture, _ numero: Int = 1, drapeaux: Int = 0) throws -> [UInt8] {
  let iv = [UInt8](repeating: UInt8(numero), count: 12)
  func n(_ v: Int) -> String { String(format: "%08x", v) }
  let meta = o("000109" + "010103" + "0211" + hex(Array(vin.utf8)) + "0504" + n(numero) + "0704" + n(drapeaux) + "0811" + hex(d.empreinte!) + "0904" + n(0) + "ff")
  let b = try AES.GCM.seal(clair, using: SymmetricKey(data: secret), nonce: AES.GCM.Nonce(data: iv), authenticating: Array(SHA256.hash(data: meta)))
  return proto {
    $0.message(6) { $0.octets(2, adresse) }; $0.message(7) { $0.entier(1, 3) }
    $0.octets(10, Array(b.ciphertext))
    $0.message(13) { $0.message(9) { $0.octets(1, iv); $0.entier(2, Int64(numero)); $0.octets(3, Array(b.tag)) } }
    $0.octets(50, uuid)
    $0.entier(52, Int64(drapeaux))
  }
}

@Test("voiture : nom Bluetooth et VIN") func voitureNom() {
  #expect(nomBluetooth(vin: vin).wholeMatch(of: /S[0-9a-f]{16}C/) != nil)
  #expect(nomBluetooth(vin: vin) == "S" + hex(Array(Insecure.SHA1.hash(data: Data(vin.utf8)))).prefix(16) + "C")
  #expect(vinValide(vin)); #expect(!vinValide("5YJ3O123456789ABC")); #expect(!vinValide("5YJ3"))
}
@Test("voiture : secret commun de l'exemple Tesla") func voitureSecret() {
  #expect(secretCommun(cleApp, voiture: publiqueVoiture) == secret)
  #expect(octetsClePublique(cleApp) == publiqueApp)
  #expect(secretCommun(cleApp, voiture: [4, 1, 2]) == nil)
}
@Test("voiture : session authentique acceptée, falsifiée refusée") func voitureSession() {
  let s = session(adresse, uuid), d = s.demanderSession()
  var faux = signatureSession; faux[0] = 0
  #expect(s.lire(reponseSession(signature: faux), demande: d, maintenantMs: 0) == .ignoree); #expect(!s.prete)
  #expect(s.lire(reponseSession(pour: adresse), demande: d, maintenantMs: 0) == .ignoree) // réponse à une autre demande
  #expect(s.lire(reponseSession(), demande: d, maintenantMs: 0) == .sessionPrete); #expect(s.prete)
}
@Test("voiture : clé pas encore acceptée") func voitureCleInconnue() {
  let s = session(adresse, uuid)
  #expect(s.lire(reponseSession(info: proto { $0.entier(5, 1) }), demande: s.demanderSession(), maintenantMs: 0) == .cleInconnue)
  #expect(s.chiffrer([1], maintenantMs: 0) == nil) // session fermée : rien à envoyer
}
@Test("voiture : commande chiffrée identique à l'exemple Tesla") func voitureCommande() throws {
  let m = try #require(lireProto(try ouverte().1.octets))
  #expect(hex(m.octets(10)!) == "38038e8c0f2e")
  let g = try #require(m.message(13)?.message(5))
  #expect(hex(g.octets(5)!) == "c228e0ff64991481db3a7bbc133696c5")
  #expect(g.entier(3) == 7); #expect(g.fixe32(4) == 2655); #expect(m.entier(52) == 2)
  #expect(m.message(13)?.message(1)?.octets(1) == publiqueApp)
}
@Test("voiture : réponse déchiffrée une seule fois") func voitureReponse() throws {
  let (s, d) = try ouverte()
  let r = try chiffree([1, 2, 3], d)
  #expect(s.lire(r, demande: d, maintenantMs: 0) == .contenu([1, 2, 3]))
  #expect(s.lire(r, demande: d, maintenantMs: 0) == .ignoree) // rejouée
  var abimee = try chiffree([1], d, 2)
  abimee[abimee.count - 30] ^= 1
  #expect(s.lire(abimee, demande: d, maintenantMs: 0) == .ignoree)
}
@Test("voiture : réponse compressée, seulement si elle est authentique") func voitureCompressee() throws {
  let (s, d) = try ouverte(compression: true)
  let compresse = o("789c636462a42a040013380079") // « 0102 » répété 40 fois, compressé par zlib
  #expect(lireProto(d.octets)?.entier(52) == 18) // chiffrée + compression acceptée
  #expect(s.lire(try chiffree(compresse, d, 1, drapeaux: 8), demande: d, maintenantMs: 0) == .contenu(o(String(repeating: "0102", count: 40))))
  #expect(s.lire(try chiffree(compresse, d, 2), demande: d, maintenantMs: 0) == .contenu(compresse))
  #expect(s.lire(try chiffree(Array(compresse.prefix(8)), d, 3, drapeaux: 8), demande: d, maintenantMs: 0) == .ignoree) // tronquée
  #expect(s.lire(try chiffree(compresse, d, 4) + proto { $0.entier(52, 8) }, demande: d, maintenantMs: 0) == .ignoree) // drapeau ajouté après coup
}
@Test("voiture : réponse trop longue signalée, malgré sa signature invérifiable") func voitureTropLongue() throws {
  let (s, d) = try ouverte()
  func refus(_ n: Int64) -> ReponseVoiture {
    s.lire(proto {
      $0.message(6) { $0.octets(2, adresse) }; $0.message(7) { $0.entier(1, 3) }; $0.message(12) { $0.entier(1, 2); $0.entier(2, n) }
      $0.message(13) { $0.message(9) { $0.octets(1, [UInt8](repeating: 0, count: 12)); $0.entier(2, 1); $0.octets(3, [UInt8](repeating: 0, count: 16)) } }
      $0.octets(50, uuid)
    }, demande: d, maintenantMs: 0)
  }
  #expect(refus(25) == .refus(erreur: 25, rouvrir: false)); #expect(refus(9) == .ignoree)
}
@Test("voiture : refus et réponse non chiffrée") func voitureRefus() throws {
  let (s, d) = try ouverte()
  func refus(_ n: Int64) -> ReponseVoiture {
    s.lire(proto { $0.message(6) { $0.octets(2, adresse) }; $0.message(7) { $0.entier(1, 3) }; $0.message(12) { $0.entier(1, 2); $0.entier(2, n) }; $0.octets(50, uuid) },
           demande: d, maintenantMs: 0)
  }
  #expect(refus(3) == .cleInconnue); #expect(refus(15) == .refus(erreur: 15, rouvrir: true)); #expect(refus(1) == .refus(erreur: 1, rouvrir: false))
  #expect(s.lire(proto { $0.message(6) { $0.octets(2, adresse) }; $0.message(7) { $0.entier(1, 3) }; $0.octets(10, [1]); $0.octets(50, uuid) },
                 demande: d, maintenantMs: 0) == .ignoree)
}
@Test("voiture : la clé demandée est en lecture seule") func voitureLectureSeule() throws {
  let op = try #require(lireProto(demandeAjoutCle(publiqueApp))?.message(1))
  #expect(op.entier(3) == 2)
  let ajout = try #require(op.message(2)?.message(16)?.message(5))
  #expect(ajout.entier(4) == 5) // ROLE_VEHICLE_MONITOR
  #expect(ajout.message(1)?.octets(1) == publiqueApp)
}
@Test("voiture : morceaux recollés") func voitureMorceaux() {
  var r = Recollage()
  let m = avecLongueur((0..<300).map { UInt8(truncatingIfNeeded: $0) })
  egal(r.ajouter(Array(m[..<100]), maintenantMs: 0), [])
  egal(r.ajouter(Array(m[100...]) + avecLongueur([9]), maintenantMs: 50).map(\.count), [300, 1])
  _ = r.ajouter(Array(m[..<100]), maintenantMs: 100)
  egal(r.ajouter(avecLongueur([7]), maintenantMs: 5000), [[7]]) // le début perdu est oublié
}
@Test("voiture : présence à bord") func voiturePresence() {
  let uns: (Int) -> [UInt8] = { [UInt8](repeating: 1, count: $0) }
  let d = demanderPresence(hasard: uns)
  func r(_ p: Int64) -> [UInt8] { proto { $0.message(6) { $0.octets(2, uns(16)) }; $0.octets(10, proto { $0.message(1) { $0.entier(4, p) } }) } }
  #expect(lirePresence(r(2), demande: d) == true); #expect(lirePresence(r(1), demande: d) == false); #expect(lirePresence([8, 1], demande: d) == nil)
}

private extension EcritureProto {
  mutating func f(_ champ: Int, _ v: Double) { fixe32(champ, Float(v).bitPattern) }
}
private func conduite(_ contenu: (inout EcritureProto) -> Void) -> MessageTesla? { lireDonneesVoiture(proto { $0.message(2) { $0.message(5, contenu) } }) }
@Test("voiture : demande de l'état de conduite") func voitureDemandeConduite() { #expect(hex(demandeDonnees(.conduite)) == "12040a022200") }
@Test("voiture : état de conduite avec destination") func voitureDestination() throws {
  let m = try #require(conduite {
    $0.message(1) { $0.octets(5, []) }; $0.entier(103, -12)
    $0.octets(7, Array("Électra Auxerre".utf8)); $0.f(8, 42); $0.f(9, 50); $0.f(10, 3); $0.f(11, 28)
    $0.message(12) { $0.f(1, 47.7986); $0.f(2, 3.5672) }
  })
  #expect(m.donnees.rapport == "D"); #expect(m.donnees.puissanceKw == -12)
  var n = EtatNavigation(); n.appliquer(m.navigation)
  #expect(n.destinationNom == "Électra Auxerre"); proche(n.kmArrivee, 80.47, 0.01); proche(n.minutesArrivee, 42, 0)
  proche(n.destinationPos?.lat, 47.7986, 1e-5); proche(n.destinationPos?.lon, 3.5672, 1e-5)
  proche(n.batterieArriveePct, 28, 0); proche(n.retardTraficMin, 3, 0)
}
@Test("voiture : destination supprimée, même si la position reste") func voitureSansDestination() throws {
  var n = EtatNavigation()
  n.destinationNom = "Lyon"; n.destinationPos = Point(lat: 45, lon: 4); n.trace = [Point(lat: 45, lon: 4), Point(lat: 46, lon: 4)]; n.minutesArrivee = 12
  n.appliquer(try #require(conduite { $0.message(1) { $0.octets(2, []) }; $0.message(12) { $0.f(1, 45); $0.f(2, 4) } }).navigation)
  #expect(n == EtatNavigation())
}
@Test("voiture : batterie et chauffage, sans toucher à la navigation") func voitureBatterie() throws {
  let c = try #require(lireDonneesVoiture(proto { $0.message(2) { $0.message(3) { $0.entier(114, 71) } } }))
  #expect(c.donnees.batteriePct == 71); #expect(c.navigation.vide)
  #expect(lireDonneesVoiture(proto { $0.message(2) { $0.message(4) { $0.entier(122, 1) } } })?.donnees.chauffageBatterie == true)
  #expect(lireDonneesVoiture(proto { $0.message(1) { $0.entier(1, 2) } }) == nil) // refus
}
@Test("protobuf : message tronqué ou absurde refusé sans planter") func protobufAbime() {
  #expect(lireProto([0x0a, 5, 1]) == nil); #expect(lireProto([0x0d, 1]) == nil); #expect(lireProto([0x80]) == nil)
  #expect(lireProto([0x0a, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 1]) == nil) // longueur gigantesque
  #expect(lireProto([0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 1]) == nil)
}
