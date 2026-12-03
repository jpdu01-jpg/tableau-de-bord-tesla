// Portage de tests/can.test.js — trames réelles de la capture Teslogic du 24/11/2026.
import Testing
@testable import TableauDeBordCore

private func hex(_ t: String) -> [UInt8] { t.split(separator: " ").map { UInt8($0, radix: 16)! } }
private func paquet(_ trames: String...) -> [UInt8] { hex(trames.joined(separator: " ")) }
private let batterieHT = "32 01 29 94 ab fe 99 3d 00 00" // 379,29 V, 34,1 A
private let vitesse = "57 12 31 cf 3a 23 2e 60 1d 01" // 35 km/h
private let niveau = "92 02 e6 52 bb ae ba 01 00 00" // SOCUI 72,4 %
private let energie0 = "52 03 00 80 87 0e 8c 0a 6d 0a" // capacité 74,38 kWh, reste 54,0 kWh
private let energie1 = "52 03 01 00 50 01 6d 0a a6 00" // réserve 3,36 kWh
private let regulateurActifTrame = "86 22 3c 2c 5b 23 02 08 00 00" // enclenché, 91 km/h
private let regulateurPret = "86 22 fd 12 32 23 02 0c 00 00" // prêt, 50 km/h proposés
private let autopilot = "99 13 01 0a ff 80 b0 44 f1 0b" // Autopilot 1, limitation 50 km/h
private let rapportP = "18 01 97 86 30 00 00 48 00 80"
private let rapportR = "18 11 48 6a 55 00 00 68 08 00"
private let rapportD = "18 01 51 64 95 00 00 c8 78 ff"
private let temperature = "32 03 0c 06 5f 5e 5f 00 00 00" // cellules entre 7,0 et 7,5 °C
private let tensions = "32 03 39 1f cb 07 17 3d 00 00" // numéro 1 : tensions des cellules (ignorées)

@Test("CAN : lecture de bits petit-boutiste") func bits() {
  #expect(lireBits(hex("29 94"), 0, 16) == 0x9429)
  #expect(lireBits(hex("ab fe"), 0, 16, signe: true) == -341)
  #expect(lireBits(hex("65 41"), 12, 4) == 4)
}
@Test("CAN : découpage d'un paquet en trames de 10 octets") func decoupage() {
  let t = decouperTrames(paquet(batterieHT, vitesse))
  #expect(t.count == 2); #expect(t[0].id == 0x132); #expect(t[1].id == 0x1257); #expect(t[1].octets.count == 8)
}
@Test("CAN : tension, courant et puissance") func puissanceCAN() {
  let v = decoderPaquet(paquet(batterieHT))
  proche(v.tensionV, 379.29, 0.001); proche(v.courantA, 34.1, 0.001)
  proche(donneesTeslogic(v).puissanceKw, 12.93, 0.01)
}
@Test("CAN : récupération = puissance négative") func recupCAN() {
  proche(donneesTeslogic(decoderPaquet(paquet("32 01 29 94 55 01 00 00 00 00"))).puissanceKw, -12.93, 0.01)
}
@Test("CAN : vitesse, batterie, régulateur, limitation") func vitesseEtc() {
  let v = decoderPaquet(paquet(vitesse, niveau, regulateurPret, autopilot))
  #expect(v.vitesseKmh == 35); proche(v.batteriePct, 72.4, 0.001); proche(v.consigneKmh, 50, 0.001)
  #expect(v.etatRegulateur == 1); #expect(v.etatAutopilot == 1); #expect(v.limiteKmh == .some(50))
  let d = donneesTeslogic(v)
  #expect(d.vitesseKmh == 35); #expect(d.batteriePct == 72); #expect(d.limiteKmh == .some(50))
  #expect(d.regulateurKmh == .some(nil)) // seulement prêt : on n'affiche pas
  #expect(d.autopilotActif == false)
}
@Test("CAN : batterie affichée = énergie hors réserve (71 %)") func energie() {
  var m = MemoireTeslogic()
  let e0 = decoderPaquet(paquet(energie0))
  proche(e0.energiePleineKwh, 74.38, 0.001); proche(e0.energieRestanteKwh, 54.0, 0.001)
  #expect(donneesTeslogic(e0, &m).batteriePct == nil) // réserve pas encore connue
  let e1 = decoderPaquet(paquet(energie1, niveau))
  proche(e1.reserveKwh, 3.36, 0.001)
  #expect(donneesTeslogic(e1, &m).batteriePct == 71)
  #expect(donneesTeslogic(decoderPaquet(paquet(niveau)), &m).batteriePct == nil) // 0x292 ne l'écrase plus
}
@Test("CAN : consigne affichée quand le régulateur est enclenché") func consigne() {
  let v = decoderPaquet(paquet(regulateurActifTrame))
  #expect(v.etatRegulateur == 2)
  #expect(donneesTeslogic(v).regulateurKmh == .some(91))
  #expect(donneesTeslogic(v).autopilotActif == nil)
  #expect(donneesTeslogic(decoderPaquet(paquet("86 22 3c 2c 5b 22 02 08 00 00"))).regulateurKmh == .some(146)) // mph
  #expect(donneesTeslogic(decoderPaquet(paquet("86 02 e5 28 5d 28 31 00 00 00"))).regulateurKmh == nil) // bus 0 figé
}
@Test("CAN : Autopilot actif pour les états 3, 4, 5 seulement") func autopilotEtats() {
  let etats = [0, 1, 2, 3, 4, 5, 8].map { donneesTeslogic(decoderPaquet(paquet("99 13 0\($0) 0a 00 00 00 00 00 00"))).autopilotActif }
  #expect(etats == [false, false, false, true, true, true, false])
  #expect(donneesTeslogic(decoderPaquet(paquet(vitesse))).autopilotActif == nil)
}
@Test("CAN : limitation « aucune » (31) → nil, « inconnue » (0) → ignorée") func limitation() {
  #expect(decoderPaquet(paquet("99 13 01 1f 00 00 00 00 00 00")).limiteKmh == .some(nil))
  #expect(decoderPaquet(paquet("99 13 01 00 00 00 00 00 00 00")).limiteKmh == nil)
}
@Test("CAN : angle mort gauche et droit (DAS_status, bits 4-5 et 6-7)") func angleMort() {
  func am(_ octet: String) -> DonneesTeslogic { donneesTeslogic(decoderPaquet(paquet("99 13 \(octet) 0a 00 00 00 00 00 00"))) }
  #expect(am("01").angleMortGauche == false); #expect(am("01").angleMortDroit == false)
  #expect(am("11").angleMortGauche == true); #expect(am("21").angleMortGauche == true)
  #expect(am("41").angleMortDroit == true); #expect(am("81").angleMortDroit == true)
  #expect(am("41").angleMortGauche == false)
  #expect(am("f1").angleMortGauche == false); #expect(am("f1").angleMortDroit == false) // 3 = indisponible
  #expect(donneesTeslogic(decoderPaquet(paquet(vitesse))).angleMortGauche == nil)
}
@Test("CAN : messages inconnus ignorés, paquet vide") func inconnus() {
  #expect(decoderPaquet(paquet("99 03 01 0a 00 00 00 00 00 00")) == ValeursCAN())
  #expect(donneesTeslogic(decoderPaquet([])) == DonneesTeslogic())
}
@Test("CAN : rapport de boîte P, R, D") func rapportsCAN() {
  #expect(donneesTeslogic(decoderPaquet(paquet(rapportP))).rapport == "P")
  #expect(donneesTeslogic(decoderPaquet(paquet(rapportR))).rapport == "R")
  #expect(donneesTeslogic(decoderPaquet(paquet(rapportD))).rapport == "D")
  #expect(donneesTeslogic(decoderPaquet(paquet(vitesse))).rapport == nil)
}
@Test("CAN : température de la batterie = cellules les plus froides") func temperatureCAN() {
  let v = decoderPaquet(paquet(temperature))
  #expect(v.tempBatterieMaxC == 7.5); #expect(v.tempBatterieMinC == 7)
  #expect(donneesTeslogic(v).tempBatterieC == 7)
  #expect(decoderPaquet(paquet(tensions)).tempBatterieMinC == nil)
  #expect(donneesTeslogic(decoderPaquet(paquet(vitesse))).tempBatterieC == nil)
}
