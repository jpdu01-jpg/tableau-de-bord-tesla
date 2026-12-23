// Petits outils communs aux tests (tous portés de ios/TableauDeBordCore/Tests).
package fr.tableaudebord.coeur

import kotlin.math.abs
import kotlin.test.assertNotNull
import kotlin.test.assertTrue

fun proche(obtenu: Double?, attendu: Double, tolerance: Double) {
  assertNotNull(obtenu, "attendu $attendu")
  assertTrue(abs(obtenu - attendu) <= tolerance, "attendu $attendu ± $tolerance, obtenu $obtenu")
}
