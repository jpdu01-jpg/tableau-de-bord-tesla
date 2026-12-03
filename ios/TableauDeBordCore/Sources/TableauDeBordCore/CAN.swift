// Décodage des trames CAN du boîtier Teslogic V2 (Bluetooth) — portage de src/lib/can.js.
//
// Le boîtier envoie des paquets de 240 octets = 24 trames de 10 octets :
//   2 octets : identifiant du message (petit-boutiste ; le chiffre des milliers en hexadécimal = numéro du bus CAN)
//   8 octets : contenu du message.
// Positions des valeurs : fichiers « DBC » publics d'opendbc, vérifiées sur une capture réelle (24/11/2026).
import Foundation

/// Lit `n` bits à partir du bit `debut` (ordre petit-boutiste, comme Tesla).
public func lireBits(_ octets: ArraySlice<UInt8>, _ debut: Int, _ n: Int, signe: Bool = false) -> Int {
  var v = 0
  let base = octets.startIndex
  for i in 0..<n {
    let b = debut + i
    let index = base + (b >> 3)
    if index < octets.endIndex, octets[index] & (1 << (b & 7)) != 0 { v += 1 << i }
  }
  return signe && v >= 1 << (n - 1) ? v - (1 << n) : v
}

public func lireBits(_ octets: [UInt8], _ debut: Int, _ n: Int, signe: Bool = false) -> Int {
  lireBits(octets[...], debut, n, signe: signe)
}

public struct TrameCAN: Sendable {
  public var id: Int
  public var octets: ArraySlice<UInt8>
}

/// Découpe un paquet Bluetooth en trames.
public func decouperTrames(_ paquet: [UInt8]) -> [TrameCAN] {
  stride(from: 0, through: paquet.count - 10, by: 10).map { i in
    TrameCAN(id: Int(paquet[i]) | Int(paquet[i + 1]) << 8, octets: paquet[(i + 2)..<(i + 10)])
  }
}

/// Valeurs brutes d'un paquet (seulement celles présentes ; la dernière trame de chaque type l'emporte).
public struct ValeursCAN: Equatable, Sendable {
  public var tensionV, courantA, vitesseKmh, batteriePct: Double?
  public var energiePleineKwh, energieRestanteKwh, reserveKwh: Double?
  public var consigneKmh: Double?
  public var etatRegulateur, etatAutopilot: Int?
  /// nil = pas reçu ; .some(nil) = la voiture ne connaît pas de limitation.
  public var limiteKmh: Double??
  /// Alerte d'angle mort (DAS_blindSpotRearLeft/Right) : 0 = rien, 1 et 2 = alerte, 3 = indisponible.
  public var angleMortGauche, angleMortDroit: Int?
  public var rapport: String??
  public var tempBatterieMinC, tempBatterieMaxC: Double?
  public init() {}
}

let rapports = [1: "P", 2: "R", 3: "N", 4: "D"] // 0 = invalide, 7 = indisponible

public func decoderPaquet(_ paquet: [UInt8]) -> ValeursCAN {
  var v = ValeursCAN()
  for t in decouperTrames(paquet) {
    let o = t.octets
    switch t.id {
    case 0x118, 0x1118: // état du moteur (DI_systemStatus) : rapport de boîte
      v.rapport = .some(rapports[lireBits(o, 21, 3)])
    case 0x132: // batterie haute tension : tension et courant (positif = la batterie se décharge)
      v.tensionV = Double(lireBits(o, 0, 16)) * 0.01
      v.courantA = Double(lireBits(o, 16, 16, signe: true)) * -0.1
    case 0x257, 0x1257: // vitesse affichée au tableau de bord
      v.vitesseKmh = Double(lireBits(o, 24, 9))
    case 0x292: // niveau de batterie (« SOCUI », secours si 0x352 n'est pas encore arrivé)
      v.batteriePct = Double(lireBits(o, 10, 10)) * 0.1
    case 0x352: // énergie de la batterie, en deux messages alternés
      switch lireBits(o, 0, 2) {
      case 0:
        v.energiePleineKwh = Double(lireBits(o, 16, 16)) * 0.02
        v.energieRestanteKwh = Double(lireBits(o, 32, 16)) * 0.02
      case 1:
        v.reserveKwh = Double(lireBits(o, 16, 16)) * 0.01 // réserve que la voiture ne montre pas
      default: break
      }
    case 0x332: // températures des cellules (BattBrickMinMax), message 0 ; le message 1 porte les tensions
      if lireBits(o, 0, 2) == 0 {
        v.tempBatterieMaxC = Double(lireBits(o, 16, 8)) * 0.5 - 40
        v.tempBatterieMinC = Double(lireBits(o, 24, 8)) * 0.5 - 40
      }
    case 0x1286, 0x2286: // DI_state : état du régulateur et consigne (le 0x286 du bus 0 est figé)
      v.etatRegulateur = lireBits(o, 12, 3)
      let c = Double(lireBits(o, 15, 9)) * 0.5
      v.consigneKmh = lireBits(o, 24, 1) == 1 ? c : c * mileKm // bit d'unité : 1 = km/h, 0 = mph
    case 0x1399: // Autopilot et limitation connue de la voiture (bus 1 seulement)
      v.etatAutopilot = lireBits(o, 0, 4)
      v.angleMortGauche = lireBits(o, 4, 2) // alerte d'angle mort à l'arrière, gauche puis droite
      v.angleMortDroit = lireBits(o, 6, 2)
      let l = lireBits(o, 8, 5) // par pas de 5 km/h ; 31 = aucune, 0 = inconnue
      if l != 0 { v.limiteKmh = .some(l == 31 ? nil : Double(l * 5)) }
    default: break
    }
  }
  return v
}

let autopilotActif = [3, 4, 5] // actif, actif restreint, navigation Autopilot
let regulateurActif = [2, 3, 4] // actif, arrêté derrière un véhicule, pied sur l'accélérateur
let alerteAngleMort = [1, 2] // véhicule présent, alerte forte (clignotant mis de ce côté)

/// Données du boîtier pour le tableau de bord (nil = pas d'information dans ce paquet).
public struct DonneesTeslogic: Equatable, Sendable {
  public var puissanceKw, vitesseKmh, batteriePct, tempBatterieC: Double?
  public var autopilotActif: Bool?
  /// .some(nil) = régulateur pas enclenché (rien à afficher).
  public var regulateurKmh: Double??
  public var limiteKmh: Double??
  public var angleMortGauche, angleMortDroit: Bool?
  public var rapport: String?
  public init() {}
}

/// Énergies gardées d'un paquet à l'autre (les deux messages 0x352 n'arrivent pas ensemble).
public struct MemoireTeslogic: Sendable {
  public var energiePleineKwh, energieRestanteKwh, reserveKwh: Double?
  public init() {}
}

public func donneesTeslogic(_ v: ValeursCAN, _ memoire: inout MemoireTeslogic) -> DonneesTeslogic {
  var d = DonneesTeslogic()
  if let u = v.tensionV, let i = v.courantA { d.puissanceKw = u * i / 1000 }
  d.vitesseKmh = v.vitesseKmh
  if let e = v.energiePleineKwh { memoire.energiePleineKwh = e }
  if let e = v.energieRestanteKwh { memoire.energieRestanteKwh = e }
  if let e = v.reserveKwh { memoire.reserveKwh = e }
  if let pleine = memoire.energiePleineKwh, pleine > 0, let reste = memoire.energieRestanteKwh,
     let reserve = memoire.reserveKwh, pleine > reserve {
    // pourcentage affiché par la voiture : énergie restante hors réserve / capacité hors réserve
    if v.energieRestanteKwh != nil || v.reserveKwh != nil || v.energiePleineKwh != nil {
      d.batteriePct = max(0, arrondiJS((reste - reserve) / (pleine - reserve) * 100))
    }
  } else if let b = v.batteriePct {
    d.batteriePct = arrondiJS(b)
  }
  if let a = v.etatAutopilot { d.autopilotActif = autopilotActif.contains(a) } // volant bleu à l'écran
  if let r = v.etatRegulateur {
    d.regulateurKmh = .some(regulateurActif.contains(r) && (v.consigneKmh ?? 0) > 0 ? arrondiJS(v.consigneKmh!) : nil)
  }
  d.limiteKmh = v.limiteKmh
  d.angleMortGauche = v.angleMortGauche.map { alerteAngleMort.contains($0) }
  d.angleMortDroit = v.angleMortDroit.map { alerteAngleMort.contains($0) }
  if let r = v.rapport ?? nil { d.rapport = r }
  // Cellules les plus froides : ce sont elles qui limitent la puissance de recharge
  d.tempBatterieC = v.tempBatterieMinC
  return d
}

public func donneesTeslogic(_ v: ValeursCAN) -> DonneesTeslogic {
  var m = MemoireTeslogic()
  return donneesTeslogic(v, &m)
}
