// Portage de tests/historique.test.js et tests/sauvegarde.test.js
import Foundation
import Testing
@testable import TableauDeBordCore

private let depart: Double = {
  let c = DateComponents(calendar: .current, year: 2026, month: 11, day: 24, hour: 8, minute: 5)
  return c.date!.timeIntervalSince1970 * 1000 // 24/11/2026 08:05, heure locale
}()
private let minute = 60000.0

@Test("historique : premier résumé (batterie, destination, météo)") func premierResume() {
  let r = resumeTrajet(nil, MesuresTrajet(debut: depart, maintenant: depart + 10 * minute, distanceKm: 12, energieKwh: 2.1,
    batteriePct: 66, destination: "Arpajon", temperature: 8, ventKmh: 20, ventFaceKmh: 15))
  #expect(r.batterieDebutPct == 66); #expect(r.batterieFinPct == 66); #expect(r.destination == "Arpajon")
  let d = detailsTrajet(r)
  #expect(d.dureeMin == 10); proche(d.kwh100, 17.5, 0.001); proche(d.vitesseMoyKmh, 72, 0.001)
  #expect(d.temperatureMoy == 8); #expect(d.ventFaceMoyKmh == 15)
}
@Test("historique : mise à jour (batterie de départ gardée, météo pondérée par les km)") func miseAJour() {
  var r = resumeTrajet(nil, MesuresTrajet(debut: depart, maintenant: depart + minute, distanceKm: 10, energieKwh: 2, batteriePct: 66,
    temperature: 10, ventKmh: 20, ventFaceKmh: 20))
  r = resumeTrajet(r, MesuresTrajet(debut: depart, maintenant: depart + 2 * minute, distanceKm: 40, energieKwh: 7, batteriePct: 60,
    temperature: 2, ventKmh: 10, ventFaceKmh: -10))
  #expect(r.batterieDebutPct == 66); #expect(r.batterieFinPct == 60); #expect(r.tempMin == 2); #expect(r.tempMax == 10)
  let d = detailsTrajet(r)
  #expect(d.batterieUtiliseePct == 6)
  proche(d.temperatureMoy, 4, 1e-9); proche(d.ventMoyKmh, 12.5, 1e-9); proche(d.ventFaceMoyKmh, -2.5, 1e-9)
}
@Test("historique : valeurs manquantes → gardées ou vides") func valeursManquantes() {
  var r = resumeTrajet(nil, MesuresTrajet(debut: depart, maintenant: depart + minute, distanceKm: 5, energieKwh: 1, batteriePct: 70, destination: "Paris"))
  r = resumeTrajet(r, MesuresTrajet(debut: depart, maintenant: depart + 2 * minute, distanceKm: 6, energieKwh: 1.2))
  #expect(r.batterieFinPct == 70); #expect(r.destination == "Paris")
  #expect(detailsTrajet(r).temperatureMoy == nil); #expect(detailsTrajet(r).ventFaceMoyKmh == nil)
  var court = r; court.distanceKm = 0.8
  #expect(detailsTrajet(court).kwh100 == nil)
}
@Test("historique : trajet trop court ignoré, même départ remplacé, plus récent en tête") func majListe() {
  let a = ResumeTrajet(debut: 1000, fin: 2000, distanceKm: 5), b = ResumeTrajet(debut: 5000, fin: 6000, distanceKm: 3)
  var h = majHistorique(majHistorique([], a), b)
  #expect(h.count == 2); #expect(h[0].debut == 5000)
  var a2 = a; a2.distanceKm = 8
  h = majHistorique(h, a2)
  #expect(h.count == 2); #expect(h[1].distanceKm == 8)
  #expect(majHistorique(h, ResumeTrajet(debut: 9000, fin: 9000, distanceKm: distanceMinKm - 0.1)) == h)
}
@Test("historique : température batterie moyenne (pondérée par les km)") func tempBatterie() {
  let a = resumeTrajet(nil, MesuresTrajet(debut: depart, maintenant: depart + minute, distanceKm: 10, energieKwh: 1, temperatureBatterie: 15))
  let b = resumeTrajet(a, MesuresTrajet(debut: depart, maintenant: depart + 2 * minute, distanceKm: 40, energieKwh: 5, temperatureBatterie: 35))
  let c = resumeTrajet(b, MesuresTrajet(debut: depart, maintenant: depart + 3 * minute, distanceKm: 50, energieKwh: 6)) // boîtier absent
  #expect(abs(detailsTrajet(c).temperatureBatterieMoy! - 30) < 1e-9) // (10×15 + 30×35) / 40
  #expect(detailsTrajet(ResumeTrajet(debut: 0, fin: minute, distanceKm: 5)).temperatureBatterieMoy == nil)
  #expect(historiqueCsv([c]).components(separatedBy: "\r\n")[1].contains(";30,0;"))
}
@Test("historique : taille limitée") func tailleLimitee() {
  var h: [ResumeTrajet] = []
  for i in 0..<(tailleMaxHistorique + 5) { h = majHistorique(h, ResumeTrajet(debut: Double(i), fin: Double(i), distanceKm: 1)) }
  #expect(h.count == tailleMaxHistorique); #expect(h[0].debut == Double(tailleMaxHistorique + 4))
}
@Test("historique : export CSV (français, « ; », du plus ancien au plus récent)") func exportCsv() {
  let r1 = resumeTrajet(nil, MesuresTrajet(debut: depart, maintenant: depart + 45 * minute, distanceKm: 52.34, energieKwh: 8.765,
    batteriePct: 66, destination: #"Gare; quai "B""#, temperature: 3.25, ventKmh: 18, ventFaceKmh: -0.2))
  let r2 = ResumeTrajet(debut: depart - 86_400_000, fin: depart - 86_400_000 + 5 * minute, distanceKm: 0.9, energieKwh: 0.1)
  let lignes = historiqueCsv([r1, r2]).components(separatedBy: "\r\n")
  #expect(lignes[0] == entetesCsv.joined(separator: ";"))
  #expect(lignes.count == 4)
  #expect(lignes[1].hasPrefix("23/11/2026;08:05;08:10;5;0,9;0,10;;"), "\(lignes[1])")
  #expect(lignes[2] == #"24/11/2026;08:05;08:50;45;52,3;8,77;16,7;70;66;66;0;3,3;3,3;3,3;;18;0;"Gare; quai ""B""""#)
  #expect(lignes[3] == "")
}
@Test("historique : totaux (consommation moyenne pondérée par les km)") func totaux() {
  let t = totauxHistorique([
    ResumeTrajet(debut: 0, fin: 30 * minute, distanceKm: 40, energieKwh: 6),
    ResumeTrajet(debut: 0, fin: 15 * minute, distanceKm: 10, energieKwh: 3),
  ])
  #expect(t.trajets == 2); #expect(t.distanceKm == 50); #expect(t.energieKwh == 9); #expect(t.dureeMin == 45)
  proche(t.kwh100, 18, 1e-9)
  #expect(totauxHistorique([]).kwh100 == nil)
}
@Test("historique : lecture du format de l'app web (champs absents tolérés)") func lectureWeb() {
  let json = #"[{"debut":1,"fin":2,"distanceKm":3,"energieKwh":0.5,"destination":"Arpajon","tempMin":null},{"debut":"x"},null]"#
  let l = lireTrajets(Data(json.utf8))
  #expect(l.count == 1); #expect(l[0].destination == "Arpajon"); #expect(l[0].kmTemp == 0)
}

private func t(_ debut: Double, _ fin: Double, _ destination: String? = nil) -> ResumeTrajet {
  var r = ResumeTrajet(debut: debut, fin: fin, distanceKm: 10); r.destination = destination; return r
}
@Test("sauvegarde : tout est à envoyer la première fois") func sauvPremiere() { #expect(aEnvoyer([t(1, 10), t(2, 20)]).count == 2) }
@Test("sauvegarde : seuls les trajets nouveaux ou prolongés sont renvoyés") func sauvNouveaux() {
  let envoyes = marquerEnvoyes([:], [t(1, 10), t(2, 20)])
  let liste = [t(3, 30), t(2, 25), t(1, 10)]
  #expect(aEnvoyer(liste, envoyes).map(\.debut) == [3, 2])
  #expect(aEnvoyer(liste, marquerEnvoyes(envoyes, liste)).isEmpty)
}
@Test("sauvegarde : découpage en paquets") func sauvPaquets() {
  #expect(paquets((0..<450).map { t(Double($0), Double($0)) }).map(\.count) == [200, 200, 50])
  #expect(paquets([ResumeTrajet]()).isEmpty)
}
@Test("sauvegarde : fusion (version la plus avancée gardée, téléphone prioritaire à égalité)") func sauvFusion() {
  let f = fusionnerHistoriques([t(3, 30, "local"), t(1, 10, "local")], [t(3, 35, "distant"), t(2, 20), t(1, 10, "distant")])
  #expect(f.map(\.debut) == [3, 2, 1]); #expect(f[0].destination == "distant"); #expect(f[2].destination == "local")
}
@Test("sauvegarde : fusion limite la taille") func sauvTaille() {
  let f = fusionnerHistoriques((0..<(tailleMaxHistorique + 10)).map { t(Double($0), Double($0)) }, [])
  #expect(f.count == tailleMaxHistorique); #expect(f[0].debut == Double(tailleMaxHistorique + 9))
}

@Test("sauvegarde : format JSON identique à l'app web (même base Cloudflare)") func formatWeb() throws {
  var r = ResumeTrajet(debut: 1_764_512_345_000, fin: 1_764_512_399_123, distanceKm: 12.5, energieKwh: 2.1)
  r.destination = "Arpajon"; r.batterieDebutPct = 66
  let json = try #require(String(data: try JSONEncoder().encode(r), encoding: .utf8))
  #expect(json.contains(#""debut":1764512345000"#)) // entier : clé primaire de la table D1
  #expect(json.contains(#""destination":"Arpajon""#)); #expect(json.contains(#""batterieDebutPct":66"#))
  #expect(json.contains(#""kmTemp":0"#))
  let relu = lireTrajets(Data("[\(json)]".utf8))
  #expect(relu == [r])
}

@Test("sauvegarde : heures entières (fractions de milliseconde du GPS iPhone refusées par la base)") func heuresEntieres() throws {
  var t = Trajet()
  t.ajouterPosition(PositionGPS(lat: 48, lon: 2, precision: 5, vitesse: 20, t: 1_764_512_345_123.456))
  t.ajouterPosition(PositionGPS(lat: 48.01, lon: 2, precision: 5, vitesse: 20, t: 1_764_512_405_987.6))
  #expect(t.debut == 1_764_512_345_123); #expect(t.dernierMouvement == 1_764_512_405_988)
  let r = resumeTrajet(nil, MesuresTrajet(debut: 1_000.4, maintenant: 2_000.6, distanceKm: 1, energieKwh: 0))
  #expect(r.debut == 1_000); #expect(r.fin == 2_001)
  // trajets déjà enregistrés avec des fractions : arrondis à la lecture
  let relu = lireTrajets(Data(#"[{"debut":1764512345123.456,"fin":1764512405987.6,"distanceKm":3}]"#.utf8))
  #expect(relu.first?.debut == 1_764_512_345_123)
  let json = try #require(String(data: try JSONEncoder().encode(relu), encoding: .utf8))
  #expect(json.contains(#""debut":1764512345123,"#) || json.contains(#""debut":1764512345123}"#))
  var ancien = Trajet(); ancien.debut = 1.6; ancien.dernierMouvement = 2.4
  ancien.arrondirHeures()
  #expect(ancien.debut == 2); #expect(ancien.dernierMouvement == 2)
}

@Test("sauvegarde : trajets supprimés retirés") func supprimes() {
  let liste = [t(3, 30), t(2, 20), t(1, 10)]
  #expect(retirerSupprimes(liste, [2]).map(\.debut) == [3, 1])
  #expect(retirerSupprimes(liste, []) == liste)
  #expect(retirerSupprimes(liste, [9]) == liste)
}
