// Deux modules : « coeur » (calculs purs, testés sans téléphone) et « app » (écran, GPS, Bluetooth).
pluginManagement {
  repositories { google(); mavenCentral(); gradlePluginPortal() }
}
dependencyResolutionManagement {
  repositories { google(); mavenCentral() }
}
rootProject.name = "TableauDeBord"
include(":coeur", ":app")
