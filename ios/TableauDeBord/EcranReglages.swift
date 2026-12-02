// Réglages : clé Mapbox, jeton Teslemetry (gardés dans le trousseau de l'iPhone), test de la connexion Teslemetry.
import SwiftUI
import TableauDeBordCore

struct EcranReglages: View {
  @Environment(\.dismiss) private var fermer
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
          SecureField(Reglages.jetonMapbox.isEmpty ? "pk.…" : "Clé enregistrée (saisir pour remplacer)", text: $mapbox)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
          Button("Enregistrer") { Reglages.jetonMapbox = mapbox; mapbox = ""; maj += 1 }
        } header: { Text("Clé Mapbox (limitations de vitesse)") } footer: { Text(infoMapbox) }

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
    }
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
