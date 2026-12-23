// Calculs purs, portage de ios/TableauDeBordCore (lui-même portage de src/lib) : aucune dépendance à Android.
plugins { id("org.jetbrains.kotlin.jvm") }

java {
  sourceCompatibility = JavaVersion.VERSION_17
  targetCompatibility = JavaVersion.VERSION_17
}
kotlin { compilerOptions { jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17) } }

// Listes (radars, bornes, route de démo) : les fichiers du paquet Swift, sans copie. outils/*.py les mettent à jour.
sourceSets.main { resources.srcDir("../../ios/TableauDeBordCore/Sources/TableauDeBordCore/Ressources") }

dependencies {
  implementation("org.jetbrains.kotlinx:kotlinx-serialization-json:1.13.0")
  testImplementation(kotlin("test"))
}
tasks.test { useJUnitPlatform() }
