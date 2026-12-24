// Lecture et écriture du format « protobuf » (messages binaires de Tesla), réduit à ce dont l'app a besoin.
// Un message = une suite de champs : numéro du champ, type, valeur. Portage de Protobuf.kt.
import Foundation

/// Écrit un message champ par champ.
struct EcritureProto {
  private(set) var resultat: [UInt8] = []

  private mutating func varint(_ valeur: UInt64) {
    var v = valeur
    while v > 0x7f {
      resultat.append(UInt8(v & 0x7f) | 0x80)
      v >>= 7
    }
    resultat.append(UInt8(v))
  }
  mutating func entier(_ champ: Int, _ v: Int64) { varint(UInt64(champ * 8)); varint(UInt64(bitPattern: v)) }
  mutating func octets(_ champ: Int, _ o: [UInt8]) { varint(UInt64(champ * 8 + 2)); varint(UInt64(o.count)); resultat += o }
  mutating func message(_ champ: Int, _ contenu: (inout EcritureProto) -> Void) { octets(champ, proto(contenu)) }
  mutating func fixe32(_ champ: Int, _ v: UInt32) {
    varint(UInt64(champ * 8 + 5))
    for i in 0..<4 { resultat.append(UInt8(truncatingIfNeeded: v >> (8 * UInt32(i)))) }
  }
}

func proto(_ contenu: (inout EcritureProto) -> Void) -> [UInt8] {
  var e = EcritureProto()
  contenu(&e)
  return e.resultat
}

/// Message lu : dernière valeur de chaque champ.
struct MessageProto {
  enum Valeur { case entier(Int64), fixe32(UInt32), octets([UInt8]) }
  fileprivate var champs: [Int: Valeur] = [:]

  func present(_ champ: Int) -> Bool { champs[champ] != nil }
  func entier(_ champ: Int) -> Int64? { if case .entier(let v)? = champs[champ] { return v }; return nil }
  func fixe32(_ champ: Int) -> UInt32? { if case .fixe32(let v)? = champs[champ] { return v }; return nil }
  func flottant(_ champ: Int) -> Double? { fixe32(champ).map { Double(Float(bitPattern: $0)) }.flatMap { $0.isFinite ? $0 : nil } }
  func octets(_ champ: Int) -> [UInt8]? { if case .octets(let v)? = champs[champ] { return v }; return nil }
  func texte(_ champ: Int) -> String? { octets(champ).map { String(decoding: $0, as: UTF8.self) } }
  func message(_ champ: Int) -> MessageProto? { octets(champ).flatMap(lireProto) }
}

/// Lit un message, ou nil s'il est tronqué ou illisible.
func lireProto(_ o: [UInt8]) -> MessageProto? {
  var m = MessageProto()
  var i = 0
  func varint() -> UInt64? {
    var v: UInt64 = 0, decalage: UInt64 = 0
    while i < o.count && decalage < 64 {
      let b = o[i]
      i += 1
      v |= UInt64(b & 0x7f) << decalage
      if b & 0x80 == 0 { return v }
      decalage += 7
    }
    return nil
  }
  while i < o.count {
    guard let cle = varint() else { return nil }
    let champ = Int(truncatingIfNeeded: cle >> 3)
    switch cle & 7 {
    case 0:
      guard let v = varint() else { return nil }
      m.champs[champ] = .entier(Int64(bitPattern: v))
    case 1: // 64 bits fixes : jamais utilisé ici, sauté
      guard o.count - i >= 8 else { return nil }
      i += 8
    case 2:
      guard let longueur = varint(), longueur <= UInt64(o.count - i) else { return nil }
      m.champs[champ] = .octets(Array(o[i..<(i + Int(longueur))]))
      i += Int(longueur)
    case 5:
      guard o.count - i >= 4 else { return nil }
      m.champs[champ] = .fixe32((0..<4).reduce(UInt32(0)) { $0 | UInt32(o[i + $1]) << UInt32(8 * $1) })
      i += 4
    default: return nil
    }
  }
  return m
}
