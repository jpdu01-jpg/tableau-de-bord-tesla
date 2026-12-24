// Réglages : lecture de la voiture (boîtier Teslogic ou Bluetooth Tesla), clé Mapbox, jeton Teslemetry (gardés dans le trousseau de l'iPhone), test de la connexion Teslemetry.
import SwiftUI
import TableauDeBordCore

struct EcranReglages: View {
  @Environment(\.dismiss) private var fermer
  @State private var lecture = Reglages.lectureVoiture
  @State private var vin = ""
  @State private var problemeVin: String?
  @State private var mapbox = ""
  @State private var teslemetry = ""
  @State private var adresseSauvegarde = Reglages.adresseSauvegarde
  @State private var mdpSauvegarde = ""
  @Environment(Tableau.self) private var tableau
  @State private var resultatTest = ""
  @State private var testEnCours = false
  @State private var maj = 0 // force le rafraîchissement des textes d'état après un enregistrement

  var body: some View {
    NavigationStack {
      Form {
        Section {
          Picker("Lecture de la voiture", selection: $lecture) {
            ForEach(LectureVoiture.allCases, id: \.self) { Text($0.nom) }
          }
          .pickerStyle(.segmented)
          if lecture == .bluetoothTesla { reglagesBluetooth }
        } header: { Text("Lecture de la voiture") } footer: { Text(infoLecture) }

        Section {
          SecureField(Reglages.jetonMapbox.isEmpty ? "pk.…" : "Clé enregistrée (saisir pour remplacer)", text: $mapbox)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
          Button("Enregistrer") { Reglages.jetonMapbox = mapbox; mapbox = ""; maj += 1 }
        } header: { Text("Clé Mapbox (limitations de vitesse, itinéraire du Bluetooth Tesla)") } footer: { Text(infoMapbox) }

        Section {
          SecureField(Reglages.jetonTeslemetry.isEmpty ? "Jeton de la console Teslemetry" : "Jeton enregistré (saisir pour remplacer)", text: $teslemetry)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
          Button("Enregistrer") { Reglages.jetonTeslemetry = teslemetry; teslemetry = ""; maj += 1 }
          Button(testEnCours ? "Test en cours…" : "Tester la connexion Teslemetry") { Task { await tester() } }
            .disabled(Reglages.jetonTeslemetry.isEmpty || testEnCours)
          if !resultatTest.isEmpty { Text(resultatTest).font(.footnote.monospaced()) }
        } header: { Text("Jeton Teslemetry (données de la voiture)") } footer: {
          Text("Une app native lit Teslemetry directement : le relais Cloudflare n'est plus nécessaire.")
        }

        Section {
          TextField("https://sauvegarde-trajets.….workers.dev", text: $adresseSauvegarde)
            .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
          SecureField(Reglages.motDePasseSauvegarde.isEmpty ? "Mot de passe (le même que dans Cloudflare)" : "Mot de passe enregistré (saisir pour remplacer)", text: $mdpSauvegarde)
          Button("Enregistrer") {
            Sauvegarde.changerAdresse(adresseSauvegarde)
            if !mdpSauvegarde.isEmpty { Reglages.motDePasseSauvegarde = mdpSauvegarde }
            else if adresseSauvegarde.isEmpty { Reglages.motDePasseSauvegarde = "" } // tout vide : désactivée
            mdpSauvegarde = ""
            maj += 1
            tableau.sauvegarderEnLigne(manuel: true)
          }
        } header: { Text("Sauvegarde en ligne des trajets (Worker Cloudflare)") } footer: {
          Text("Les mêmes adresse et mot de passe que dans l'app web : les deux apps partagent la sauvegarde.")
        }

        Section {
          Text("Les clés restent dans le trousseau de cet iPhone. Laisser vide et enregistrer pour effacer.")
            .font(.footnote).foregroundStyle(.secondary)
        }
      }
      .id(maj)
      .navigationTitle("Réglages")
      .toolbar { Button("Fermer") { fermer() } }
      .onChange(of: lecture) { _, l in
        Reglages.lectureVoiture = l
        tableau.voiture.arreter()
      }
      .onDisappear { tableau.fermerReglages() }
    }
  }

  @ViewBuilder var reglagesBluetooth: some View {
    let enregistre = Reglages.vin
    TextField(enregistre.isEmpty ? "VIN de la voiture (17 caractères)" : "VIN enregistré : …\(enregistre.suffix(4)) (saisir pour remplacer)", text: $vin)
      .textInputAutocapitalization(.characters).autocorrectionDisabled()
    Button("Enregistrer le VIN") { enregistrerVin(vin) }
    if enregistre.isEmpty && !Reglages.jetonTeslemetry.isEmpty {
      Button("Récupérer le VIN avec Teslemetry") {
        Task {
          do { enregistrerVin(try await Teslemetry.vin(jeton: Reglages.jetonTeslemetry)) }
          catch { problemeVin = "Échec : \(error.localizedDescription)" }
        }
      }
    }
    if let problemeVin { Text(problemeVin).font(.footnote).foregroundStyle(Color.rouge) }
    if !enregistre.isEmpty {
      if tableau.voiture.etat == .eteinte { Button("Connecter la voiture") { tableau.connecterVoiture() } }
      EtatVoitureBluetooth()
    }
  }

  var infoLecture: String {
    lecture == .teslogic
      ? "Boîtier branché dans la voiture : données les plus complètes (vitesse affichée, régulateur, limitation lue par la voiture, angles morts, température de batterie)."
      : "Sans boîtier : puissance, batterie et son chauffage, rapport, destination. La vitesse vient du GPS ; pas de régulateur, d'angles morts ni de température de batterie. La première fois, à bord : « Connecter la voiture », « Ajouter la clé », puis carte Tesla sur la console centrale et accord sur l'écran de la voiture. Cette clé permet seulement de lire : elle ne peut ni ouvrir ni démarrer la voiture. On la retire dans la voiture : Contrôles → Serrures."
  }

  /// Vide = effacer.
  func enregistrerVin(_ saisi: String) {
    let v = saisi.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    guard v.isEmpty || vinValide(v) else {
      problemeVin = "Un VIN a 17 lettres et chiffres, sans I, O ni Q. Il est sur l'écran de la voiture : Contrôles → Logiciel."
      return
    }
    if v != Reglages.vin { tableau.voiture.arreter() }
    Reglages.vin = v
    vin = ""
    problemeVin = nil
    maj += 1
  }

  var infoMapbox: String {
    guard !Reglages.jetonMapbox.isEmpty else { return "Aucune clé : les limitations viennent d'OpenStreetMap (moins fiable)." }
    let c = SourceMapbox.compteur
    let ceMois = c?.mois == Date().formatted(.iso8601.year().month()) ? c!.n : 0
    return "Clé enregistrée · \(ceMois) requêtes ce mois-ci (gratuit jusqu'à 100 000)"
  }

  /// Véhicule, champs configurés dans la console Teslemetry (tout est gratuit, la voiture n'est pas réveillée).
  func tester() async {
    testEnCours = true
    defer { testEnCours = false }
    var lignes: [String] = []
    do {
      let jeton = Reglages.jetonTeslemetry
      let vin = try await Teslemetry.vin(jeton: jeton)
      lignes.append("Véhicule trouvé : VIN …\(vin.suffix(4))")
      if let r = resumerConfigTeslemetry(try await Teslemetry.config(vin: vin, jeton: jeton)) {
        lignes.append("Streaming : \(r.nbChamps) champs configurés")
        lignes.append(r.manquants.isEmpty ? "Tous les champs du tableau de bord sont configurés ✓"
                      : "Champs à ajouter dans la console : \(r.manquants.joined(separator: ", "))")
      } else {
        lignes.append("Streaming : aucun champ configuré dans la console Teslemetry.")
      }
    } catch {
      lignes.append("Échec : \(error.localizedDescription)")
    }
    resultatTest = lignes.joined(separator: "\n")
  }
}

/// Historique des trajets : liste, export CSV (feuille de partage : Fichiers, Mail…), effacement.
struct EcranHistorique: View {
  @Environment(Tableau.self) private var tableau
  @Environment(\.dismiss) private var fermer
  @State private var confirmerEffacement = false

  var body: some View {
    NavigationStack {
      List {
        let t = totauxHistorique(tableau.historique)
        Section {
          Button("Sauvegarder maintenant") { tableau.sauvegarderEnLigne(manuel: true) }.disabled(!Sauvegarde.configuree)
          Button("Récupérer la sauvegarde (trajets de l'app web compris)") { tableau.recupererSauvegarde() }.disabled(!Sauvegarde.configuree)
          Text(tableau.infoSauvegarde).font(.footnote).foregroundStyle(.secondary)
        }
        Section {
          Text("\(t.trajets) trajets · \(nombre(t.distanceKm)) km · \(nombre(t.energieKwh, decimales: 1)) kWh · moyenne \(nombre(t.kwh100, decimales: 1)) kWh/100 km")
            .font(.footnote)
        }
        ForEach(tableau.historique, id: \.debut) { r in
          let d = detailsTrajet(r)
          VStack(alignment: .leading, spacing: 2) {
            Text("\(texteDate(r.debut)) · \(texteHeure(r.debut)) → \(texteHeure(r.fin))\(r.destination.map { " · \($0)" } ?? "")")
            Text("\(nombre(r.distanceKm, decimales: 1)) km · \(nombre(d.kwh100, decimales: 1)) kWh/100 km · batterie \(nombre(r.batterieDebutPct)) → \(nombre(r.batterieFinPct)) %\(d.temperatureBatterieMoy.map { " · \(nombre($0)) °C" } ?? "")")
              .font(.footnote).foregroundStyle(.secondary)
          }
        }
      }
      .navigationTitle("Historique")
      .onAppear { tableau.majInfoSauvegarde() }
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Fermer") { fermer() } }
        ToolbarItem(placement: .primaryAction) { ShareLink("Exporter en CSV", item: tableau.fichierCsv()) }
        ToolbarItem(placement: .destructiveAction) { Button("Effacer", role: .destructive) { confirmerEffacement = true } }
      }
      .confirmationDialog("Effacer l'historique de cet iPhone ? Pense à l'exporter avant.", isPresented: $confirmerEffacement, titleVisibility: .visible) {
        Button("Effacer", role: .destructive) { tableau.effacerHistorique() }
      }
    }
  }
}
