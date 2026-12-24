// Accueil (démarrer / démo) puis tableau de bord.
import SwiftUI

struct EcranPrincipal: View {
  @Environment(Tableau.self) private var tableau

  var body: some View {
    ZStack {
      Color.fond.ignoresSafeArea()
      switch tableau.mode {
      case .accueil: Accueil()
      case .demo, .reel: Cockpit()
      }
    }
  }
}

struct Accueil: View {
  @Environment(Tableau.self) private var tableau
  @State private var reglages = false
  @State private var historique = false

  var body: some View {
    VStack(spacing: 12) {
      Text("Tableau de bord").font(.system(size: 32, weight: .semibold)).foregroundStyle(Color.texte)
      Text("Tesla Model Y · Voyage").foregroundStyle(Color.doux)
      HStack(spacing: 12) {
        Button("Démarrer le trajet") { tableau.demarrer(demo: false) }.buttonStyle(BoutonPrincipal())
        if tableau.trajetARreprendre {
          Button("Reprendre le trajet en cours") { tableau.demarrer(demo: false, reprendre: true) }.buttonStyle(BoutonSecondaire())
        }
      }
      HStack(spacing: 12) {
        Button("Mode démonstration") { tableau.demarrer(demo: true) }.buttonStyle(BoutonSecondaire())
        Button("Historique (\(tableau.historique.count))") { historique = true }.buttonStyle(BoutonSecondaire())
        Button("Réglages") { reglages = true }.buttonStyle(BoutonSecondaire())
      }
      if tableau.lectureVoiture == .bluetoothTesla && Reglages.vin.isEmpty {
        Text("Bluetooth Tesla choisi : saisis le VIN de la voiture dans les Réglages.")
          .font(.footnote).foregroundStyle(Color.ambre)
      } else if Reglages.jetonTeslemetry.isEmpty && tableau.lectureVoiture == .teslogic {
        Text("Aucun jeton Teslemetry : la navigation et la batterie viendront seulement du boîtier (Réglages).")
          .font(.footnote).foregroundStyle(Color.doux)
      }
    }
    .padding()
    .sheet(isPresented: $reglages) { EcranReglages() }
    .sheet(isPresented: $historique) { EcranHistorique() }
  }
}

struct BoutonPrincipal: ButtonStyle {
  @Environment(\.isEnabled) private var actif
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.headline).foregroundStyle(.white)
      .frame(minWidth: 230).padding(.vertical, 13)
      .background(LinearGradient(colors: [.bleu, .accent], startPoint: .leading, endPoint: .trailing), in: .rect(cornerRadius: 14))
      .opacity(actif ? (configuration.isPressed ? 0.7 : 1) : 0.35)
  }
}

struct BoutonSecondaire: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.headline).foregroundStyle(Color.texte)
      .padding(.horizontal, 18).padding(.vertical, 12)
      .background(Color.verre, in: .rect(cornerRadius: 14))
      .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.bord))
      .opacity(configuration.isPressed ? 0.7 : 1)
  }
}
