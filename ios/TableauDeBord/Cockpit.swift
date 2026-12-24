// Tableau de bord en conduite : limitation, régulateur et batterie à gauche, compteur au centre,
// puissance et consommation à droite, trajet en bas. Affichage seulement : aucun calcul ici.
import SwiftUI
import TableauDeBordCore

struct Cockpit: View {
  @Environment(Tableau.self) private var t

  var body: some View {
    let e = t.ecran
    Group {
      if t.modeCarte {
        // Carte à gauche, compteurs compacts à droite
        HStack(spacing: 10) {
          Carte(e: e).frame(maxWidth: .infinity, maxHeight: .infinity)
          CompteursCompacts(e: e).frame(width: 330)
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
      } else {
        VStack(spacing: 4) {
          BarreHaut(e: e)
          HStack(alignment: .center, spacing: 12) {
            ColonneGauche(e: e).frame(width: 160)
            Compteur(vitesseKmh: e.vitesseKmh, limiteKmh: e.limiteKmh, autopilotActif: e.autopilotActif, zoneDanger: e.zoneDanger)
              .frame(maxWidth: .infinity, maxHeight: .infinity)
            ColonneDroite(e: e).frame(width: 190)
          }
          BarreBas(e: e)
        }
        .padding(.horizontal, 16).padding(.vertical, 6)
      }
    }
    // avant le toucher : un toucher sur l'alerte change aussi d'affichage
    .overlay { AngleMort(gauche: e.angleMortGauche, droit: e.angleMortDroit).ignoresSafeArea().allowsHitTesting(false) }
    .contentShape(.rect)
    .onTapGesture { withAnimation(.easeInOut(duration: 0.25)) { t.modeCarte.toggle() } }
  }
}

/// Alerte d'angle mort : bord de l'écran orange clignotant du côté du véhicule (sans bloquer les touchers).
struct AngleMort: View {
  let gauche, droit: Bool
  @State private var allume = false

  var body: some View {
    HStack(spacing: 0) {
      bord(.leading).opacity(gauche ? 1 : 0)
      Spacer()
      bord(.trailing).opacity(droit ? 1 : 0)
    }
    .opacity(allume ? 1 : 0.2)
    .allowsHitTesting(false)
    .onAppear { withAnimation(.easeInOut(duration: 0.5).repeatForever()) { allume = true } }
  }

  func bord(_ cote: UnitPoint) -> some View {
    LinearGradient(colors: [.orange, .orange.opacity(0)], startPoint: cote, endPoint: cote == .leading ? .trailing : .leading)
      .frame(width: 50)
  }
}

/// À côté de la carte : compteur (limitation et régulateur dans ses coins), puis 4 cases titrées de même taille.
struct CompteursCompacts: View {
  @Environment(Tableau.self) private var t
  let e: Ecran

  var body: some View {
    VStack(spacing: 8) {
      ZStack(alignment: .top) {
        Compteur(vitesseKmh: e.vitesseKmh, limiteKmh: e.limiteKmh, autopilotActif: e.autopilotActif, chiffres: false, zoneDanger: e.zoneDanger)
        HStack(alignment: .top) {
          PanneauLimite(limiteKmh: e.limiteKmh).scaleEffect(0.75).frame(width: 58, height: 58)
          Spacer()
          if let r = e.regulateurKmh { // régulateur affiché seulement en marche
            VStack(alignment: .trailing, spacing: 1) {
              Legende("Régulateur")
              HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(nombre(r)).font(.system(size: 22, weight: .semibold)).monospacedDigit()
                Text("km/h").font(.caption2).foregroundStyle(Color.doux)
              }
              .foregroundStyle(Color.accent)
            }
          }
        }
      }
      .frame(maxHeight: .infinity)
      Grid(horizontalSpacing: 8, verticalSpacing: 8) {
        GridRow {
          Tuile(legende: "Puissance", valeur: sansEspaces(textePuissance(e.puissanceKw)), unite: "kW") {
            Text(e.puissanceKw.map { $0 < 0 ? "récupération" : "" } ?? "")
          }
          Tuile(legende: "Batterie", valeur: nombre(e.batteriePct), unite: "%", couleur: couleurBatterie) {
            HStack(spacing: 4) {
              if let c = e.tempBatterieC {
                Text("\(nombre(c)) °C").foregroundStyle(c < 20 ? Color.accent : c >= 30 ? Color.ambre : Color.doux)
              }
              if e.chauffageBatterie {
                Image(systemName: "heat.waves").foregroundStyle(Color.ambre).symbolEffect(.pulse)
                  .accessibilityLabel("Préchauffage batterie")
              }
            }
          }
        }
        GridRow {
          Tuile(legende: "Conso", valeur: sansEspaces(texteConsoInstantanee(e.consoInstantanee)), unite: "kWh/100",
                teinte: (e.consoInstantanee ?? 0) < 0 ? .vert : nil) { // vert en récupération
            Text("moyenne \(nombre(e.moyenneKwh100, decimales: 1))")
          }
          Tuile(legende: "Trajet", valeur: nombre(e.distanceKm, decimales: 1), unite: "km") {
            Text(e.vent.map { "\($0.libelle.lowercased()) \(nombre(e.ventKmh)) km/h" } ?? "vent --")
          }
          .overlay(alignment: .topTrailing) {
            Button { t.arreter() } label: { Image(systemName: "stop.fill").font(.system(size: 12)) }
              .buttonStyle(BoutonPetit()).padding(6)
          }
        }
      }
    }
    .padding(.vertical, 4)
  }

  /// Même code couleur que l'icône de batterie de l'écran normal.
  var couleurBatterie: Color {
    guard let p = e.batteriePct else { return .texte }
    return p <= 10 ? .rouge : p <= 20 ? .ambre : .texte
  }
}

/// Les textes de puissance et de conso sont complétés d'espaces (largeur fixe) : inutile dans une case alignée à gauche.
func sansEspaces(_ texte: String) -> String { texte.trimmingCharacters(in: .whitespaces) }

/// Case titrée : titre en petites capitales, gros chiffre et unité, détail plus petit dessous.
struct Tuile<Detail: View>: View {
  let legende: String, valeur: String, unite: String
  var couleur: Color = .texte
  var teinte: Color? = nil // fond et bord colorés (ex. vert en récupération)
  @ViewBuilder var detail: Detail

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      Legende(legende)
      HStack(alignment: .firstTextBaseline, spacing: 3) {
        Text(valeur).font(.system(size: 26, weight: .semibold)).monospacedDigit().foregroundStyle(couleur)
        Text(unite).font(.caption2).foregroundStyle(Color.doux)
      }
      .lineLimit(1).minimumScaleFactor(0.7)
      detail.font(.system(size: 12)).foregroundStyle(Color.doux).lineLimit(1).frame(height: 15)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 12).padding(.vertical, 8)
    .background(teinte?.opacity(0.14) ?? Color.verre, in: .rect(cornerRadius: 12))
    .overlay(RoundedRectangle(cornerRadius: 12).stroke(teinte ?? Color.bord))
  }
}

// ---------- Haut : état des sources et nom de la route ----------

struct BarreHaut: View {
  @Environment(Tableau.self) private var t
  let e: Ecran
  @State private var choixBoitier = false

  var body: some View {
    HStack(spacing: 6) {
      if t.demo {
        Pastille("Démo", .simulation)
      } else {
        Pastille("GPS", t.gps.etat == .ok ? .ok : t.gps.etat == .refuse ? .erreur : .attente)
        Pastille("Cartes", etatLimite)
        Pastille("Météo", t.meteo.etat == .ok ? .ok : t.meteo.etat == .erreur ? .erreur : .attente)
        Pastille("Tesla", etatTeslemetry)
        Button { choixBoitier = true } label: { Pastille("Voiture", bluetooth ? etatVoiture : etatBoitier) }
      }
      Spacer()
      Text(e.nomRoute ?? "").font(.footnote).foregroundStyle(Color.doux).lineLimit(1)
      Spacer()
      Text(Date(timeIntervalSince1970: t.maintenantMs / 1000).formatted(date: .omitted, time: .shortened))
        .font(.footnote.monospacedDigit()).foregroundStyle(Color.texte)
    }
    .sheet(isPresented: $choixBoitier) { if bluetooth { VoitureBluetooth() } else { ChoixBoitier() } }
  }

  var bluetooth: Bool { t.lectureVoiture == .bluetoothTesla }
  /// Avec le Bluetooth Tesla, des données récentes ne prouvent pas que Teslemetry répond : on regarde son flux.
  var etatTeslemetry: Pastille.Etat {
    if Reglages.jetonTeslemetry.isEmpty { return .eteint }
    return (bluetooth ? t.teslemetry.etat == .ok : e.teslaRecente) ? .ok : .erreur
  }
  var etatVoiture: Pastille.Etat {
    switch t.voiture.etat {
    case .eteinte: .eteint
    case .recherche, .cleAAjouter: .attente
    case .connectee: .ok
    case .erreur: .erreur
    }
  }

  var etatLimite: Pastille.Etat {
    switch e.sourceLimite {
    case .voiture: .ok
    case .mapbox: t.mapbox.etat == .ok ? .ok : t.mapbox.etat == .attente ? .attente : .erreur
    case .osm: t.osm.etat == .ok ? .ok : t.osm.etat == .attente ? .attente : .erreur
    case nil: .attente
    }
  }
  var etatBoitier: Pastille.Etat {
    if e.boitierRecent { return .ok }
    switch t.teslogic.etat {
    case .deconnecte: return .eteint
    case .recherche, .connexion: return .attente
    case .ok, .erreur: return .erreur
    }
  }
}

struct Pastille: View {
  enum Etat { case ok, attente, erreur, eteint, simulation }
  let texte: String, etat: Etat
  init(_ texte: String, _ etat: Etat) { self.texte = texte; self.etat = etat }
  var couleur: Color {
    switch etat { case .ok: .vert; case .attente: .ambre; case .erreur: .rouge; case .eteint: .doux; case .simulation: .accent }
  }
  var body: some View {
    HStack(spacing: 4) {
      Circle().fill(couleur).frame(width: 6, height: 6)
      Text(texte).font(.system(size: 11, weight: .medium)).foregroundStyle(Color.texte)
    }
    .padding(.horizontal, 8).padding(.vertical, 3)
    .background(Color.verre, in: .capsule).overlay(Capsule().stroke(Color.bord))
  }
}

/// Bluetooth Tesla : état de la connexion et ajout de la clé (dans les Réglages, et derrière la pastille « Voiture »).
struct EtatVoitureBluetooth: View {
  @Environment(Tableau.self) private var t

  var body: some View {
    Text(t.voiture.message).foregroundStyle(t.voiture.etat == .erreur ? Color.rouge : t.voiture.etat == .connectee ? Color.vert : Color.primary)
    if t.voiture.etat == .connectee { Text("Destination dans la voiture : \(t.voiture.derniereDestination ?? "aucune")") }
    if t.voiture.etat == .cleAAjouter { Button("Ajouter la clé") { t.voiture.demanderAjoutDeCle() } }
  }
}

struct VoitureBluetooth: View {
  @Environment(\.dismiss) private var fermer

  var body: some View {
    NavigationStack {
      List { Section { EtatVoitureBluetooth() } footer: { Text("Le VIN et le choix du boîtier Teslogic se changent dans les Réglages, hors trajet.") } }
        .navigationTitle("Bluetooth Tesla")
        .toolbar { Button("Fermer") { fermer() } }
    }
  }
}

/// Choix du boîtier Teslogic (la première fois), ou état de la connexion.
struct ChoixBoitier: View {
  @Environment(Tableau.self) private var t
  @Environment(\.dismiss) private var fermer

  var body: some View {
    NavigationStack {
      List {
        Section {
          switch t.teslogic.etat {
          case .ok: Text("Connecté · \(t.teslogic.paquets) paquets reçus")
          case .connexion: Text("Connexion au boîtier mémorisé… (la voiture doit être allumée)")
          case .recherche: Text("Recherche des appareils Bluetooth autour…")
          case .deconnecte: Text("Non connecté")
          case .erreur(let m): Text("Problème : \(m)")
          }
        }
        if t.teslogic.etat == .recherche {
          Section {
            ForEach(t.teslogic.trouves) { a in
              Button { t.teslogic.choisir(a); fermer() } label: {
                HStack {
                  if a.probable { Image(systemName: "star.fill").foregroundStyle(.yellow) }
                  Text(a.nom)
                  Spacer()
                  if a.signal != 0 { Text("\(a.signal) dBm").foregroundStyle(.secondary) }
                }
              }
            }
          } header: {
            Text("Choisis le boîtier Teslogic")
          } footer: {
            Text("★ = annonce le service du boîtier Teslogic. Les autres sont triés du plus proche au plus loin. Voiture allumée, ferme l'onglet Safari de l'app web s'il est encore connecté au boîtier.")
          }
        } else {
          Button("Choisir un autre boîtier") { t.teslogic.rechoisir() }
        }
      }
      .navigationTitle("Boîtier Teslogic")
      .toolbar { Button("Fermer") { fermer() } }
    }
  }
}

// ---------- Gauche ----------

struct ColonneGauche: View {
  let e: Ecran

  var body: some View {
    VStack(spacing: 4) {
      PanneauLimite(limiteKmh: e.limiteKmh)
      Legende(e.sourceLimite.map { "Limitation · \($0.rawValue)" } ?? "Limitation")
      HStack(alignment: .firstTextBaseline, spacing: 3) {
        Image(systemName: "gauge.with.dots.needle.67percent").font(.system(size: 14))
        Text(nombre(e.regulateurKmh)).font(.system(size: 24, weight: .semibold)).monospacedDigit()
        Text("km/h").font(.caption2).foregroundStyle(Color.doux)
      }
      .foregroundStyle(e.regulateurKmh != nil ? Color.accent : Color.doux)
      .padding(.top, 8)
      Legende("Régulateur")
      Batterie(pct: e.batteriePct, tempC: e.tempBatterieC, chauffe: e.chauffageBatterie).padding(.top, 8)
      Legende("Batterie")
    }
  }
}

struct PanneauLimite: View {
  let limiteKmh: Double?
  var body: some View {
    ZStack {
      Circle().fill(.white)
      Circle().strokeBorder(Color.rouge, lineWidth: 9)
      Text(limiteKmh.map { String(Int($0)) } ?? "--")
        .font(.system(size: 30, weight: .bold)).foregroundStyle(.black).monospacedDigit()
    }
    .frame(width: 76, height: 76)
    .opacity(limiteKmh == nil ? 0.4 : 1)
    .animation(.easeOut(duration: 0.3), value: limiteKmh)
  }
}

struct Batterie: View {
  let pct: Double?
  let tempC: Double?
  var chauffe = false // voyant de préchauffage
  var couleur: Color {
    guard let pct else { return .doux }
    return pct <= 10 ? .rouge : pct <= 20 ? .ambre : .vert
  }
  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 4) {
      ZStack(alignment: .leading) {
        RoundedRectangle(cornerRadius: 3).stroke(Color.doux, lineWidth: 1.5).frame(width: 28, height: 14)
        RoundedRectangle(cornerRadius: 1.5).fill(couleur)
          .frame(width: max(0, min(1, (pct ?? 0) / 100)) * 24, height: 10).padding(.leading, 2)
      }
      .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2 }
      Text(nombre(pct)).font(.system(size: 24, weight: .semibold)).monospacedDigit()
      Text("%").font(.caption2).foregroundStyle(Color.doux)
      if let tempC {
        // sous 20 °C la recharge rapide est bridée ; vers 30 °C et plus, la batterie est préchauffée
        Text("\(nombre(tempC)) °C").font(.system(size: 18)).lineLimit(1).fixedSize().padding(.leading, 6)
          .foregroundStyle(tempC < 20 ? Color.accent : tempC >= 30 ? Color.ambre : Color.texte)
      }
      if chauffe {
        // orange qui pulse doucement tant que le chauffage de la batterie est en marche
        Image(systemName: "heat.waves").font(.system(size: 18)).foregroundStyle(Color.ambre)
          .symbolEffect(.pulse).accessibilityLabel("Préchauffage batterie")
      }
    }
    .foregroundStyle(Color.texte)
    .minimumScaleFactor(0.7)
  }
}

// ---------- Compteur ----------

struct Compteur: View {
  let vitesseKmh: Double
  let limiteKmh: Double?
  let autopilotActif: Bool
  var chiffres = true // false sur l'écran carte : petit compteur, les chiffres chevaucheraient la vitesse
  var zoneDanger = false // radar fixe à proximité : jamais sa position (interdit), seulement une longue zone autour
  static let vitesseMax = 200.0
  static let debut = -135.0, fin = 135.0 // arc de 270°, 0° = en haut

  var depasse: Bool { limiteKmh.map { vitesseKmh > $0 + 3 } ?? false }
  func angle(_ kmh: Double) -> Double { Self.debut + min(max(kmh, 0), Self.vitesseMax) / Self.vitesseMax * (Self.fin - Self.debut) }

  var body: some View {
    GeometryReader { g in
      let taille = min(g.size.width, g.size.height)
      let r = taille / 2 * 0.86
      let centre = CGPoint(x: g.size.width / 2, y: g.size.height / 2)
      ZStack {
        Arc(debut: Self.debut, fin: Self.fin, rayon: r, centre: centre)
          .stroke(Color.white.opacity(0.07), style: StrokeStyle(lineWidth: 12, lineCap: .round))
        if vitesseKmh >= 1 {
          Arc(debut: Self.debut, fin: angle(vitesseKmh), rayon: r, centre: centre)
            .stroke(depasse ? AnyShapeStyle(Color.rouge) : AnyShapeStyle(AngularGradient(colors: [.bleu, .accent], center: .center)),
                    style: StrokeStyle(lineWidth: 12, lineCap: .round))
            .shadow(color: (depasse ? Color.rouge : Color.accent).opacity(0.6), radius: 6)
        }
        Graduations(rayon: r, centre: centre, angle: angle, chiffres: chiffres)
        if let limiteKmh {
          Trait(angle: angle(limiteKmh), r1: r - 10, r2: r + 10, centre: centre)
            .stroke(Color.rouge, style: StrokeStyle(lineWidth: 4, lineCap: .round))
        }
        VStack(spacing: 0) {
          Text(nombre(vitesseKmh)).font(.system(size: taille * 0.3, weight: .semibold)).monospacedDigit()
            .foregroundStyle(depasse ? Color.rouge : Color.texte)
          Text("KM/H").font(.system(size: taille * 0.05)).foregroundStyle(Color.doux).kerning(2)
          Image(systemName: "steeringwheel").font(.system(size: taille * 0.09))
            .foregroundStyle(Color.bleuTesla).opacity(autopilotActif ? 1 : 0).padding(.top, 4)
        }
        .position(centre)
        if zoneDanger {
          // dans l'ouverture en bas du compteur
          Label("ZONE DE DANGER", systemImage: "exclamationmark.triangle.fill")
            .font(.system(size: max(11, taille * 0.045), weight: .semibold)).kerning(1).lineLimit(1).fixedSize()
            .foregroundStyle(Color.ambre)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(Color.ambre.opacity(0.14), in: .capsule).overlay(Capsule().stroke(Color.ambre))
            .position(x: centre.x, y: centre.y + r * 0.92)
        }
      }
    }
  }
}

func pointArc(_ centre: CGPoint, _ r: Double, _ angleDeg: Double) -> CGPoint {
  let a = (angleDeg - 90) * .pi / 180 // 0° = en haut, sens horaire
  return CGPoint(x: centre.x + r * cos(a), y: centre.y + r * sin(a))
}

struct Arc: Shape {
  var debut, fin, rayon: Double
  var centre: CGPoint
  var animatableData: Double { get { fin } set { fin = newValue } }
  func path(in _: CGRect) -> Path {
    Path { p in
      p.addArc(center: centre, radius: rayon, startAngle: .degrees(debut - 90), endAngle: .degrees(fin - 90), clockwise: false)
    }
  }
}

struct Trait: Shape {
  var angle, r1, r2: Double
  var centre: CGPoint
  func path(in _: CGRect) -> Path {
    Path { p in p.move(to: pointArc(centre, r1, angle)); p.addLine(to: pointArc(centre, r2, angle)) }
  }
}

struct Graduations: View {
  let rayon: Double
  let centre: CGPoint
  let angle: (Double) -> Double
  var chiffres = true
  var body: some View {
    ZStack {
      ForEach(Array(stride(from: 0, through: Int(Compteur.vitesseMax), by: 10)), id: \.self) { v in
        let majeure = v % 20 == 0
        Trait(angle: angle(Double(v)), r1: rayon - 14, r2: rayon - (majeure ? 24 : 19), centre: centre)
          .stroke(Color.white.opacity(majeure ? 0.5 : 0.25), lineWidth: majeure ? 2 : 1)
        if majeure && chiffres {
          Text("\(v)").font(.system(size: 10)).foregroundStyle(Color.doux)
            .position(pointArc(centre, rayon - 36, angle(Double(v))))
        }
      }
    }
  }
}

// ---------- Droite ----------

struct ColonneDroite: View {
  let e: Ecran

  var body: some View {
    VStack(spacing: 6) {
      JaugePuissance(kw: e.puissanceKw).frame(height: 80)
      HStack(alignment: .firstTextBaseline, spacing: 3) {
        Text(textePuissance(e.puissanceKw)).font(.system(size: 26, weight: .semibold, design: .monospaced))
        Text("kW").font(.caption2).foregroundStyle(Color.doux)
      }
      VStack(alignment: .leading, spacing: 6) {
        Legende("Instantanée")
        HStack(alignment: .firstTextBaseline, spacing: 3) {
          Text(texteConsoInstantanee(e.consoInstantanee)).font(.system(size: 22, weight: .semibold, design: .monospaced))
          Text("kWh/100 km").font(.caption2).foregroundStyle(Color.doux)
        }
        GeometryReader { g in
          ZStack(alignment: .leading) {
            Capsule().fill(Color.white.opacity(0.07))
            Capsule().fill(LinearGradient(colors: [.vert, .ambre, .rouge], startPoint: .leading, endPoint: .trailing))
              .frame(width: g.size.width * max(0, min(1, (e.consoInstantanee ?? 0) / 40)))
          }
        }
        .frame(height: 5)
        Legende("Moyenne du trajet")
        HStack(alignment: .firstTextBaseline, spacing: 3) {
          Text(nombre(e.moyenneKwh100, decimales: 1)).font(.system(size: 22, weight: .semibold)).foregroundStyle(Color.accent)
          Text("kWh/100 km").font(.caption2).foregroundStyle(Color.doux)
        }
      }
      .padding(10)
      // vert en récupération d'énergie
      .background((e.consoInstantanee ?? 0) < 0 ? Color.vert.opacity(0.14) : Color.verre, in: .rect(cornerRadius: 12))
      .overlay(RoundedRectangle(cornerRadius: 12).stroke((e.consoInstantanee ?? 0) < 0 ? Color.vert : Color.bord))
    }
    .foregroundStyle(Color.texte)
  }
}

struct JaugePuissance: View {
  let kw: Double?
  static let min = -60.0, max = 150.0
  func angle(_ v: Double) -> Double { -90 + (Swift.min(Swift.max(v, Self.min), Self.max) - Self.min) / (Self.max - Self.min) * 180 }

  var body: some View {
    GeometryReader { g in
      let r = Swift.min(g.size.width / 2, g.size.height) * 0.85
      let centre = CGPoint(x: g.size.width / 2, y: g.size.height * 0.95)
      let zero = angle(0), valeur = angle(kw ?? 0)
      ZStack {
        Arc(debut: -90, fin: 90, rayon: r, centre: centre).stroke(Color.white.opacity(0.07), lineWidth: 9)
        if abs(valeur - zero) >= 0.5 {
          Arc(debut: Swift.min(zero, valeur), fin: Swift.max(zero, valeur), rayon: r, centre: centre)
            .stroke((kw ?? 0) < 0 ? Color.vert : Color.accent, lineWidth: 9)
        }
        Trait(angle: zero, r1: r - 9, r2: r + 9, centre: centre).stroke(Color.white.opacity(0.6), lineWidth: 2)
      }
    }
  }
}

// ---------- Bas ----------

struct BarreBas: View {
  @Environment(Tableau.self) private var t
  let e: Ecran

  var duree: String {
    let min = Int(e.dureeS / 60)
    return "\(min / 60):\(String(format: "%02d", min % 60))"
  }

  var body: some View {
    HStack(spacing: 16) {
      Info("Trajet", nombre(e.distanceKm, decimales: 1), "km")
      Info("Durée", duree, nil)
      Info("Énergie", nombre(e.energieKwh, decimales: 1), "kWh")
      if e.navigation.active {
        Info(e.navigation.destinationNom ?? "Itinéraire", nombre(e.navigation.kmArrivee), "km")
        Info("Arrivée", e.heureArrivee?.formatted(date: .omitted, time: .shortened) ?? "--:--", nil)
      }
      Vent(vent: e.vent, vitesse: e.ventKmh)
      Info("Extérieur", nombre(e.temperature), "°C")
      Spacer(minLength: 0)
      Button("Nouveau") { t.nouveauTrajet() }.buttonStyle(BoutonPetit())
      Button { t.arreter() } label: { Image(systemName: "stop.fill") }.buttonStyle(BoutonPetit())
    }
    .padding(.horizontal, 14).padding(.vertical, 7)
    .background(Color.verre, in: .rect(cornerRadius: 14))
    .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.bord))
  }
}

/// Vent vu du dessus, avant de la voiture en haut : la flèche montre d'où il vient.
struct Vent: View {
  let vent: VentRelatif?
  let vitesse: Double?
  var body: some View {
    HStack(spacing: 6) {
      ZStack {
        Circle().stroke(Color.bord, lineWidth: 1.5)
        RoundedRectangle(cornerRadius: 4).fill(Color.doux.opacity(0.6)).frame(width: 9, height: 16)
        if let vent {
          // flèche dessinée venant de l'avant, tournée de l'angle d'où vient le vent
          Image(systemName: "arrow.down").font(.system(size: 11, weight: .bold))
            .foregroundStyle(vent.face > 5 ? Color.ambre : vent.face < -5 ? Color.vert : Color.accent)
            .offset(y: -13).rotationEffect(.degrees(vent.angleRelatif))
        }
      }
      .frame(width: 34, height: 34)
      Info(vent?.libelle ?? "Vent", nombre(vitesse), "km/h")
    }
  }
}

struct Info: View {
  let legende: String, valeur: String, unite: String?
  init(_ legende: String, _ valeur: String, _ unite: String?) { self.legende = legende; self.valeur = valeur; self.unite = unite }
  var body: some View {
    VStack(alignment: .leading, spacing: 1) {
      Legende(legende)
      HStack(alignment: .firstTextBaseline, spacing: 2) {
        Text(valeur).font(.system(size: 18, weight: .semibold)).monospacedDigit().lineLimit(1)
        if let unite { Text(unite).font(.caption2).foregroundStyle(Color.doux) }
      }
      .foregroundStyle(Color.texte)
    }
  }
}

struct Legende: View {
  let texte: String
  init(_ texte: String) { self.texte = texte }
  var body: some View {
    Text(texte.uppercased()).font(.system(size: 9, weight: .medium)).kerning(1).foregroundStyle(Color.doux)
  }
}

struct BoutonPetit: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.subheadline).foregroundStyle(Color.texte)
      .padding(.horizontal, 12).padding(.vertical, 7)
      .background(Color.white.opacity(configuration.isPressed ? 0.15 : 0.07), in: .rect(cornerRadius: 9))
  }
}
