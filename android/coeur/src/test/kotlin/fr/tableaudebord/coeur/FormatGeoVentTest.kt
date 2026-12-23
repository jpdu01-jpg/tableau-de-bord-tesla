package fr.tableaudebord.coeur

import kotlin.test.Test
import kotlin.test.assertEquals

class FormatTest {
  private fun t(v: Double?) = texteConsoInstantanee(v)
  private fun p(v: Double?) = textePuissance(v)

  @Test fun `conso, une decimale sous 10`() { assertEquals(" 9,6", t(9.64)); assertEquals("-5,7", t(-5.71)) }
  @Test fun `conso, entier a partir de 10`() { assertEquals("  12", t(12.3)); assertEquals(" -12", t(-12.3)) }
  @Test fun `conso, 9,96 arrondi a 10`() { assertEquals("  10", t(9.96)); assertEquals(" -10", t(-9.96)) }
  @Test fun `conso bornee`() { assertEquals(" -99", t(-250.0)); assertEquals(" 999", t(1500.0)) }
  @Test fun `conso, pas de moins zero`() = assertEquals(" 0,0", t(-0.02))
  @Test fun `valeurs inconnues`() { assertEquals("  --", t(null)); assertEquals("  --", p(null)) }
  @Test fun `toujours 4 caracteres`() {
    var v = -150.0
    while (v <= 1100) {
      assertEquals(4, t(v).length, "$v → « ${t(v)} »")
      assertEquals(4, p(v).length, "$v → « ${p(v)} »")
      v += 0.37
    }
  }
  @Test fun `puissance, entier sur 4 caracteres`() {
    assertEquals("   3", p(3.4)); assertEquals(" -12", p(-12.4)); assertEquals(" 105", p(105.0))
  }
  @Test fun `puissance bornee`() { assertEquals(" -99", p(-150.0)); assertEquals(" 999", p(1200.0)) }
  @Test fun `puissance, pas de moins zero`() = assertEquals("   0", p(-0.3))
}

class GeoTest {
  private val paris = Point(48.8566, 2.3522)
  private val lyon = Point(45.764, 4.8357)

  @Test fun `distance Paris - Lyon`() { proche(distanceM(paris, lyon) / 1000, 392.0, 2.0); assertEquals(0.0, distanceM(paris, paris)) }
  @Test fun caps() {
    proche(capDeg(Point(48.0, 2.0), Point(49.0, 2.0)), 0.0, 0.01)
    proche(capDeg(Point(0.0, 2.0), Point(0.0, 3.0)), 90.0, 0.01)
    proche(capDeg(paris, lyon), 150.5, 0.5)
  }
  @Test fun `destination puis distance et cap retrouves`() {
    val b = destination(paris, 135.0, 1000.0)
    proche(distanceM(paris, b), 1000.0, 0.5)
    proche(capDeg(paris, b), 135.0, 0.1)
  }
  @Test fun angles() {
    assertEquals(270.0, normaliser360(-90.0))
    assertEquals(20.0, ecartAngle(350.0, 10.0))
    assertEquals(-20.0, ecartAngle(10.0, 350.0))
  }
  @Test fun `point a 111 m d'un segment nord-sud`() {
    val r = pointSegment(Point(48.5, 2.0015), Point(48.0, 2.0), Point(49.0, 2.0))
    proche(r.distance, 110.7, 1.0)
    proche(r.cap, 0.0, 0.01)
  }
  @Test fun `point au-dela de l'extremite`() {
    val b = Point(48.001, 2.0)
    val p = Point(48.002, 2.0)
    proche(pointSegment(p, Point(48.0, 2.0), b).distance, distanceM(p, b), 0.5)
  }
}

class VentTest {
  private fun libelle(ventVientDe: Double, vitesse: Double, cap: Double) = ventRelatif(ventVientDe, vitesse, cap).libelle

  @Test fun `vent de face`() {
    val v = ventRelatif(0.0, 20.0, 0.0)
    assertEquals("Vent de face", v.libelle)
    proche(v.face, 20.0, 0.01)
    proche(v.rotationFleche, 180.0, 0.01)
  }
  @Test fun `vent arriere`() {
    val v = ventRelatif(0.0, 20.0, 180.0)
    assertEquals("Vent arrière", v.libelle)
    proche(v.face, -20.0, 0.01)
  }
  @Test fun `vent lateral gauche`() {
    val v = ventRelatif(270.0, 20.0, 0.0)
    assertEquals("Latéral gauche", v.libelle)
    proche(v.lateral, -20.0, 0.01)
    proche(v.rotationFleche, 90.0, 0.01)
  }
  @Test fun `autres directions`() {
    assertEquals("Latéral droite", libelle(90.0, 20.0, 0.0))
    assertEquals("De face, droite", libelle(45.0, 20.0, 0.0))
    assertEquals("Vent de face", libelle(350.0, 20.0, 10.0)) // passage par 0°
    assertEquals("Vent faible", libelle(0.0, 3.0, 0.0))
  }
}
