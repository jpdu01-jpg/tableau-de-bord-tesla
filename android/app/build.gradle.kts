// App Android (Jetpack Compose). Kotlin est intégré au plugin Android depuis la version 9.
plugins {
  id("com.android.application")
  id("org.jetbrains.kotlin.plugin.compose")
}

android {
  namespace = "fr.tableaudebord.app"
  compileSdk { version = release(37) { minorApiLevel = 2 } }
  defaultConfig {
    applicationId = "fr.tableaudebord.app"
    minSdk = 26 // Android 8
    targetSdk = 36
    versionCode = 1
    versionName = "0.1"
  }
  compileOptions {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
  }
  buildFeatures { compose = true }
}

dependencies {
  implementation(project(":coeur"))
  implementation(platform("androidx.compose:compose-bom:2026.12.00"))
  implementation("androidx.compose.material3:material3")
  implementation("androidx.activity:activity-compose:1.13.1")
  implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.11.0")
  implementation("org.maplibre.gl:android-sdk:13.8.0") // carte libre, sans clé
}
