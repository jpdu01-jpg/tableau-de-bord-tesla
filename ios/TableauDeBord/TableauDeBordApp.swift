// Point d'entrée de l'app iPhone : un seul écran, en paysage, toujours en mode sombre.
import SwiftUI

@main
struct TableauDeBordApp: App {
  @State private var tableau = Tableau()

  var body: some Scene {
    WindowGroup {
      EcranPrincipal()
        .environment(tableau)
        .preferredColorScheme(.dark)
        .persistentSystemOverlays(.hidden) // masque la barre « home » en bas de l'écran
        .statusBarHidden()
        .task {
          tableau.sauvegarderEnLigne() // envoie ce qui n'a pas pu l'être (pas de réseau en fin de trajet)
          // Comme « ?demo=1 » de l'app web : lancée avec l'argument -demo, l'app démarre directement en démonstration.
          if CommandLine.arguments.contains("-demo") { tableau.demarrer(demo: true) }
          if CommandLine.arguments.contains("-reel") { tableau.demarrer(demo: false) } // essais sur le simulateur
        }
    }
  }
}
