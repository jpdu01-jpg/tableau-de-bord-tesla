// Point d'entrée : l'objet Tableau vit aussi longtemps que l'app, même quand l'écran est fermé pendant un trajet.
package fr.tableaudebord.app

import android.app.Application

class TableauDeBordApp : Application() {
  val tableau by lazy { Tableau(this) }
}
