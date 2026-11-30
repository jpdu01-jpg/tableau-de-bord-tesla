// swift-tools-version:6.0
// Calculs du tableau de bord (portage Swift de src/lib/), sans accès au réseau ni à l'iPhone.
// Tests : `swift test` dans ce dossier (fonctionne même sans Xcode).
import PackageDescription

let package = Package(
  name: "TableauDeBordCore",
  platforms: [.iOS(.v17), .macOS(.v14)],
  products: [.library(name: "TableauDeBordCore", targets: ["TableauDeBordCore"])],
  targets: [
    .target(name: "TableauDeBordCore", resources: [.process("Ressources")]),
    .testTarget(name: "TableauDeBordCoreTests", dependencies: ["TableauDeBordCore"]),
  ]
)
