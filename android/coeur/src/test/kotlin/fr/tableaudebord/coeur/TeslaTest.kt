package fr.tableaudebord.coeur

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import java.util.Base64
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertIs
import kotlin.test.assertNull
import kotlin.test.assertTrue

class TeslaTest {
  private val vin = "VIN_DE_TEST_00000"
  private val t0 = 1_795_521_600_000.0 // 24/11/2026 12:00 UTC
  private fun message(data: String, extra: String = "", vin: String = this.vin, date: String = "2026-11-24T12:00:00Z") =
    """{"vin":"$vin","createdAt":"$date","data":$data$extra}"""
  private fun lire(texte: String, maintenant: Double = t0) = interpreterTeslemetry(texte, vin, maintenant)
  private fun champs(data: String) = assertIs<EvenementTeslemetry.Donnees>(lire(message(data))).champs
  private fun n(v: Double) = ValeurTesla.Nombre(v)
  private fun donnees(m: MemoireTesla, vararg c: Pair<String, ValeurTesla>) = donneesTesla(mapOf(*c), m)

  @Test fun `position, rapport et valeurs invalides`() {
    assertEquals(ValeurTesla.Position(Point(48.589172, 2.246237)),
      valeurTeslemetry("DestinationLocation", Json.parseToJsonElement("""{"latitude":48.589172,"longitude":2.246237}""")))
    assertEquals(ValeurTesla.Texte("D"), valeurTeslemetry("Gear", JsonPrimitive("ShiftStateD")))
    assertEquals(ValeurTesla.Nul, valeurTeslemetry("DestinationName", null)); assertEquals(ValeurTesla.Nul, valeurTeslemetry("DestinationName", JsonNull))
    assertEquals(ValeurTesla.Texte("123"), valeurTeslemetry("DestinationName", JsonPrimitive("123"))) // reste un texte
  }
  @Test fun `rapport de boite transmis a l'app`() {
    val m = MemoireTesla()
    assertEquals("P", donneesTesla(champs("""{"Gear":"ShiftStateP"}"""), m).rapport)
    assertNull(donnees(m, "Gear" to ValeurTesla.Texte("Invalid")).rapport); assertNull(donnees(m, "Gear" to ValeurTesla.Nul).rapport)
  }
  @Test fun `chauffage batterie`() {
    val m = MemoireTesla()
    assertEquals(true, donneesTesla(champs("""{"BatteryHeaterOn":true}"""), m).chauffageBatterie)
    assertEquals(false, donnees(m, "BatteryHeaterOn" to ValeurTesla.Booleen(false)).chauffageBatterie)
    assertEquals(false, donnees(m, "BatteryHeaterOn" to ValeurTesla.Nul).chauffageBatterie) // valeur inconnue : voyant éteint
    assertNull(donnees(m, "BatteryLevel" to n(60.0)).chauffageBatterie) // champ absent : on garde l'état connu
  }
  @Test fun `conversion vers le tableau de bord`() {
    val trace = Base64.getEncoder().encodeToString(encoderPolyline(listOf(Point(48.6, 2.32), Point(48.59, 2.25))).toByteArray())
    val c = champs("""{"PackVoltage":380,"PackCurrent":-25,"DestinationName":"Arpajon","MilesToArrival":5.7727,"DestinationLocation":{"latitude":48.589172,"longitude":2.246237},"RouteLine":"$trace"}""")
    assertEquals(-9.5, donneesTesla(c, MemoireTesla()).puissanceKw) // récupération
    val nav = EtatNavigation().appliquer(navigationDepuisChamps(c))
    assertEquals("Arpajon", nav.destinationNom); assertEquals(48.589172, nav.destinationPos?.lat); assertEquals(2, nav.trace?.size)
    proche(nav.kmArrivee, 9.29, 0.01)
  }
  @Test fun `cache recent garde, cache ancien ignore`() {
    val texte = message("""{"BatteryLevel":67}""", ""","isCache":true""")
    assertTrue(assertIs<EvenementTeslemetry.Donnees>(lire(texte, t0 + 60000)).cache)
    assertEquals(EvenementTeslemetry.Perime, lire(texte, t0 + AGE_MAX_CACHE_MS + 1))
    assertFalse(assertIs<EvenementTeslemetry.Donnees>(lire(message("{}"))).cache)
  }
  @Test fun `etat de la voiture, autre voiture, texte illisible, date`() {
    assertEquals(EvenementTeslemetry.Etat("asleep"), lire("""{"vin":"$vin","createdAt":"2026-11-24T12:00:00Z","state":"asleep"}"""))
    assertEquals(EvenementTeslemetry.Autre, lire(message("{}", vin = "AUTRE"))); assertEquals(EvenementTeslemetry.Autre, lire("???"))
    assertEquals(t0, assertIs<EvenementTeslemetry.Donnees>(lire(message("{}"), 0.0)).t)
    assertEquals(t0 + 250, assertIs<EvenementTeslemetry.Donnees>(lire(message("{}", date = "2026-11-24T12:00:00.250Z"), 0.0)).t)
  }
  @Test fun `resume de la configuration`() {
    val r = resumerConfigTeslemetry(Json.parseToJsonElement("""{"fields":{"DestinationName":{},"BatteryLevel":{}},"streaming_allowance_percent":12.5}""") as JsonObject)!!
    assertEquals(2, r.nbChamps); assertTrue("RouteLine" in r.manquants); assertFalse("BatteryLevel" in r.manquants); assertEquals(12.5, r.allocationPct)
    assertNull(resumerConfigTeslemetry(JsonObject(emptyMap())))
  }
  @Test fun `voiture du compte`() {
    val compte = """{"vehicles":{"VIN_B":{},"VIN_A":{}}}"""
    assertEquals("VIN_A", choisirVin(compte, "")); assertEquals("VIN_B", choisirVin(compte, "VIN_B"))
    assertNull(choisirVin(compte, "VIN_C")); assertNull(choisirVin("???", ""))
  }
  @Test fun `reponse a une commande`() {
    assertTrue(lireReponseCommande(200, """{"response":{"result":true,"reason":""}}""").ok)
    assertEquals(ResultatCommande(false, raison = "low_battery"), lireReponseCommande(200, """{"response":{"result":false,"reason":"low_battery"}}"""))
    assertTrue(lireReponseCommande(0, null).reseau); assertTrue(lireReponseCommande(502, "<html>").reseau)
    assertFalse(lireReponseCommande(403, "").reseau); assertEquals("quota", lireReponseCommande(429, """{"error":"quota"}""").raison)
  }
  @Test fun affichage() {
    assertEquals("aaaaaaaaaa… (50 caractères)", texteValeur(ValeurTesla.Texte("a".repeat(50)), 10))
    assertEquals("47.94, 3.24", texteValeur(ValeurTesla.Position(Point(47.94, 3.24))))
    assertEquals("—", texteValeur(null)); assertEquals("64", texteValeur(n(64.0)))
  }
  @Test fun `puissance = tension x courant, meme recus separement`() {
    val m = MemoireTesla()
    assertNull(donnees(m, "PackVoltage" to n(400.0)).puissanceKw)
    assertEquals(20.0, donnees(m, "PackCurrent" to n(50.0)).puissanceKw); assertEquals(-10.0, donnees(m, "PackCurrent" to n(-25.0)).puissanceKw)
  }
  @Test fun `champ Power prioritaire`() {
    val m = MemoireTesla()
    assertEquals(30.0, donnees(m, "Power" to n(30.0), "PackVoltage" to n(400.0), "PackCurrent" to n(50.0)).puissanceKw)
    assertNull(donnees(m, "PackCurrent" to n(60.0)).puissanceKw)
  }
  @Test fun regulateur() {
    val m = MemoireTesla()
    assertEquals(Recu(130.0), donnees(m, "CruiseSetSpeed" to n(130.0)).regulateurKmh)
    proche(donneesTesla(mapOf("CruiseSetSpeed" to n(80.0)), m, UniteRegulateur.MPH).regulateurKmh?.valeur, 128.7, 0.1)
    assertEquals(Recu<Double>(null), donnees(m, "CruiseSetSpeed" to ValeurTesla.Nul).regulateurKmh); assertEquals(Recu<Double>(null), donnees(m, "CruiseSetSpeed" to n(0.0)).regulateurKmh)
    assertNull(donnees(m, "BatteryLevel" to n(60.0)).regulateurKmh) // pas reçu : rien ne change
    assertEquals(UniteRegulateur.KMH, devinerUniteRegulateur(130.0, 128.0)); assertEquals(UniteRegulateur.MPH, devinerUniteRegulateur(80.0, 128.0))
    assertNull(devinerUniteRegulateur(80.0, 90.0)); assertNull(devinerUniteRegulateur(50.0, 30.0))
  }
  @Test fun `batterie depuis Soc tant que BatteryLevel n'est pas arrive`() {
    val m = MemoireTesla()
    assertEquals(67.0, donnees(m, "Soc" to n(67.1)).batteriePct); assertEquals(66.0, donnees(m, "BatteryLevel" to n(66.0)).batteriePct)
    assertNull(donnees(m, "Soc" to n(70.4)).batteriePct)
  }
}
