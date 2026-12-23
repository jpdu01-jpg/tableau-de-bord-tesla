// Clés et messages d'exemple publiés par Tesla (protocol.md) : ils ne servent qu'aux tests.
package fr.tableaudebord.coeur

import java.math.BigInteger
import java.security.AlgorithmParameters
import java.security.KeyFactory
import java.security.MessageDigest
import java.security.PrivateKey
import java.security.spec.ECGenParameterSpec
import java.security.spec.ECParameterSpec
import java.security.spec.ECPrivateKeySpec
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertIs
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class VoitureTest {
  private fun o(h: String) = h.chunked(2).map { it.toInt(16).toByte() }.toByteArray()
  private fun privee(h: String): PrivateKey {
    val courbe = AlgorithmParameters.getInstance("EC").apply { init(ECGenParameterSpec("secp256r1")) }.getParameterSpec(ECParameterSpec::class.java)
    return KeyFactory.getInstance("EC").generatePrivate(ECPrivateKeySpec(BigInteger(h, 16), courbe))
  }
  private val vin = "5YJ30123456789ABC"
  private val cleApp = privee("2538CDC29A97C19C1E99A637D6CF4F8C970C118B56EDE1E6323E6D162C4B30DB")
  private val publiqueApp = o("04b2b6bc68c2da0665ce656815594996c62394edd8bea905fe781a754fe6a845a714330902f225e9269d466e05b349981fda9d85cc23c6fb444aa73b629105dc6e")
  private val publiqueVoiture = o("04c7a1f47138486aa4729971494878d33b1a24e39571f748a6e16c5955b3d877d3a6aaa0e955166474af5d32c410f439a2234137ad1bb085fd4e8813c958f11d97")
  private val secret = o("1b2fce19967b79db696f909cff89ea9a")
  private val adresse = o("2c907bd76c640d360b3027dc7404efde")
  private val uuid = o("1588d5a30eabc6f8fc9a951b11f6fd11")
  private val infoSession = o("0806124104c7a1f47138486aa4729971494878d33b1a24e39571f748a6e16c5955b3d877d3a6aaa0e955166474af5d32c410f439a2234137ad1bb085fd4e8813c958f11d971a104c463f9cc0d3d26906e982ed224adde6255a0a0000")
  private val signatureSession = o("996c1fe38331be138f8039c194b14db2198846ed7d8251e6749284d7b32ea002")

  private fun session(vararg hasard: ByteArray) = hasard.toMutableList().let { h -> SessionVoiture(vin, cleApp, publiqueApp) { n -> h.removeAt(0).also { assertEquals(n, it.size) } } }
  private fun reponseSession(signature: ByteArray = signatureSession, info: ByteArray = infoSession, pour: ByteArray = uuid) = proto {
    message(6) { octets(2, adresse) }; message(7) { entier(1, 3) }
    message(13) { message(6) { octets(1, signature) } }; octets(15, info); octets(50, pour)
  }
  private val nonce = o("dbf79447fa156674dae1caed")
  /** Session ouverte (heure de la voiture : 2650 s), puis commande d'exemple chiffrée. */
  private fun ouverte(compression: Boolean = false): Pair<SessionVoiture, Demande> {
    val s = session(adresse, uuid, nonce, adresse, uuid)
    assertEquals(Reponse.SessionPrete, s.lire(reponseSession(), s.demanderSession(), 0.0))
    return s to s.chiffrer(o("120452020801"), 0.0, compression)
  }

  @Test fun `nom Bluetooth et VIN`() {
    assertTrue(Regex("S[0-9a-f]{16}C").matches(nomBluetooth(vin)))
    assertEquals("S" + hex(MessageDigest.getInstance("SHA-1").digest(vin.toByteArray())).take(16) + "C", nomBluetooth(vin))
    assertTrue(vinValide(vin)); assertFalse(vinValide("5YJ3O123456789ABC")); assertFalse(vinValide("5YJ3"))
  }
  @Test fun `secret commun de l'exemple Tesla`() {
    assertContentEquals(secret, secretCommun(cleApp, lireClePublique(publiqueVoiture)))
    assertContentEquals(publiqueApp, octetsClePublique(lireClePublique(publiqueApp)))
  }
  @Test fun `session authentique acceptee, falsifiee refusee`() {
    val s = session(adresse, uuid)
    val d = s.demanderSession()
    val faux = signatureSession.copyOf().also { it[0] = 0 }
    assertEquals(Reponse.Ignoree, s.lire(reponseSession(faux), d, 0.0)); assertFalse(s.prete)
    assertEquals(Reponse.Ignoree, s.lire(reponseSession(pour = adresse), d, 0.0)) // réponse à une autre demande
    assertEquals(Reponse.SessionPrete, s.lire(reponseSession(), d, 0.0)); assertTrue(s.prete)
  }
  @Test fun `cle pas encore acceptee par la voiture`() {
    val s = session(adresse, uuid)
    assertEquals(Reponse.CleInconnue, s.lire(reponseSession(info = proto { entier(5, 1) }), s.demanderSession(), 0.0))
  }
  @Test fun `commande chiffree identique a l'exemple Tesla`() {
    val m = lireProto(ouverte().second.octets)!!
    assertEquals("38038e8c0f2e", hex(m.octets(10)!!))
    val g = m.message(13)!!.message(5)!!
    assertEquals("c228e0ff64991481db3a7bbc133696c5", hex(g.octets(5)!!))
    assertEquals(7L, g.entier(3)); assertEquals(2655, g.fixe32(4)); assertEquals(2L, m.entier(52))
    assertContentEquals(publiqueApp, m.message(13)!!.message(1)!!.octets(1))
  }

  /** Réponse chiffrée comme le fait la voiture. */
  private fun chiffree(clair: ByteArray, d: Demande, numero: Int = 1, erreur: Int = 0, drapeaux: Int = 0): ByteArray {
    val iv = ByteArray(12) { numero.toByte() }
    fun n(v: Int) = "%08x".format(v)
    val meta = o("000109" + "010103" + "0211" + hex(vin.toByteArray()) + "0504" + n(numero) + "0704" + n(drapeaux) + "0811" + hex(d.empreinte!!) + "0904" + n(erreur) + "ff")
    val c = Cipher.getInstance("AES/GCM/NoPadding")
    c.init(Cipher.ENCRYPT_MODE, SecretKeySpec(secret, "AES"), GCMParameterSpec(128, iv))
    c.updateAAD(MessageDigest.getInstance("SHA-256").digest(meta))
    val s = c.doFinal(clair)
    return proto {
      message(6) { octets(2, adresse) }; message(7) { entier(1, 3) }
      octets(10, s.copyOf(clair.size))
      if (erreur != 0) message(12) { entier(1, 2); entier(2, erreur.toLong()) }
      message(13) { message(9) { octets(1, iv); entier(2, numero.toLong()); octets(3, s.copyOfRange(clair.size, s.size)) } }
      octets(50, uuid)
      entier(52, drapeaux.toLong())
    }
  }
  @Test fun `reponse dechiffree une seule fois`() {
    val (s, d) = ouverte()
    val r = chiffree(byteArrayOf(1, 2, 3), d)
    assertContentEquals(byteArrayOf(1, 2, 3), assertIs<Reponse.Contenu>(s.lire(r, d, 0.0)).octets)
    assertEquals(Reponse.Ignoree, s.lire(r, d, 0.0)) // rejouée
    assertEquals(Reponse.Ignoree, s.lire(chiffree(byteArrayOf(1), d, 2).also { it[it.size - 20] = 0 }, d, 0.0)) // abîmée
  }
  @Test fun `reponse compressee, seulement si elle est authentique`() {
    val (s, d) = ouverte(compression = true)
    val compresse = o("789c636462a42a040013380079") // « 0102 » répété 40 fois, compressé par zlib
    assertEquals(18L, lireProto(d.octets)!!.entier(52)) // chiffrée + compression acceptée
    assertEquals("0102".repeat(40), hex(assertIs<Reponse.Contenu>(s.lire(chiffree(compresse, d, 1, drapeaux = 8), d, 0.0)).octets))
    assertContentEquals(compresse, assertIs<Reponse.Contenu>(s.lire(chiffree(compresse, d, 2), d, 0.0)).octets)
    assertEquals(Reponse.Ignoree, s.lire(chiffree(compresse.copyOf(8), d, 3, drapeaux = 8), d, 0.0)) // tronquée
    assertEquals(Reponse.Ignoree, s.lire(chiffree(compresse, d, 4) + proto { entier(52, 8) }, d, 0.0)) // drapeau ajouté après coup
  }
  @Test fun `reponse trop longue signalee, malgre sa signature inverifiable`() {
    val (s, d) = ouverte()
    fun refus(n: Long) = s.lire(proto {
      message(6) { octets(2, adresse) }; message(7) { entier(1, 3) }; message(12) { entier(1, 2); entier(2, n) }
      message(13) { message(9) { octets(1, ByteArray(12)); entier(2, 1); octets(3, ByteArray(16)) } }; octets(50, uuid)
    }, d, 0.0)
    assertEquals(Reponse.Refus(25, false), refus(25)); assertEquals(Reponse.Ignoree, refus(9))
  }
  @Test fun `refus de la voiture`() {
    val (s, d) = ouverte()
    fun refus(n: Long) = s.lire(proto { message(6) { octets(2, adresse) }; message(7) { entier(1, 3) }; message(12) { entier(1, 2); entier(2, n) }; octets(50, uuid) }, d, 0.0)
    assertEquals(Reponse.CleInconnue, refus(3)); assertEquals(Reponse.Refus(15, true), refus(15)); assertEquals(Reponse.Refus(1, false), refus(1))
  }
  @Test fun `reponse non chiffree refusee`() {
    val (s, d) = ouverte()
    assertEquals(Reponse.Ignoree, s.lire(proto { message(6) { octets(2, adresse) }; message(7) { entier(1, 3) }; octets(10, byteArrayOf(1)); octets(50, uuid) }, d, 0.0))
  }
  @Test fun `la cle demandee est en lecture seule`() {
    val op = lireProto(demandeAjoutCle(publiqueApp))!!.message(1)!!
    assertEquals(2L, op.entier(3))
    val ajout = op.message(2)!!.message(16)!!.message(5)!!
    assertEquals(5L, ajout.entier(4)) // ROLE_VEHICLE_MONITOR
    assertContentEquals(publiqueApp, ajout.message(1)!!.octets(1))
  }
  @Test fun `morceaux recolles`() {
    val r = Recollage()
    val m = avecLongueur(ByteArray(300) { it.toByte() })
    assertTrue(r.ajouter(m.copyOf(100), 0.0).isEmpty())
    val lus = r.ajouter(m.copyOfRange(100, 302) + avecLongueur(byteArrayOf(9)), 50.0)
    assertEquals(listOf(300, 1), lus.map { it.size })
    r.ajouter(m.copyOf(100), 100.0)
    assertEquals(1, r.ajouter(avecLongueur(byteArrayOf(7)), 5000.0).size) // le début perdu est oublié
  }
  @Test fun `presence a bord`() {
    val d = demanderPresence { ByteArray(it) { 1 } }
    fun r(p: Long) = proto { message(6) { octets(2, ByteArray(16) { 1 }) }; octets(10, proto { message(1) { entier(4, p) } }) }
    assertEquals(true, lirePresence(r(2), d)); assertEquals(false, lirePresence(r(1), d)); assertNull(lirePresence(byteArrayOf(8, 1), d))
  }

  private fun EcritureProto.f(champ: Int, v: Double) = fixe32(champ, v.toFloat().toBits())
  private fun conduite(contenu: EcritureProto.() -> Unit) = lireDonneesVoiture(proto { message(2) { message(5, contenu) } })
  @Test fun `demande de l'etat de conduite`() = assertEquals("12040a022200", hex(demandeDonnees(Donnees.CONDUITE)))
  @Test fun `etat de conduite avec destination`() {
    val m = assertNotNull(conduite {
      message(1) { octets(5, ByteArray(0)) }; entier(103, -12)
      octets(7, "Électra Auxerre".toByteArray()); f(8, 42.0); f(9, 50.0); f(10, 3.0); f(11, 28.0)
      message(12) { f(1, 47.7986); f(2, 3.5672) }
    })
    assertEquals("D", m.donnees.rapport); assertEquals(-12.0, m.donnees.puissanceKw)
    val n = EtatNavigation().appliquer(m.navigation)
    assertEquals("Électra Auxerre", n.destinationNom); proche(n.kmArrivee, 80.47, 0.01); proche(n.minutesArrivee, 42.0, 0.0)
    proche(n.destinationPos?.lat, 47.7986, 1e-5); proche(n.destinationPos?.lon, 3.5672, 1e-5)
    proche(n.batterieArriveePct, 28.0, 0.0); proche(n.retardTraficMin, 3.0, 0.0)
  }
  @Test fun `destination supprimee, meme si la position reste`() {
    val avant = EtatNavigation("Lyon", Point(45.0, 4.0), listOf(Point(45.0, 4.0), Point(46.0, 4.0)), 12.0, 10.0)
    assertEquals(EtatNavigation(), avant.appliquer(conduite { message(1) { octets(2, ByteArray(0)) }; message(12) { f(1, 45.0); f(2, 4.0) } }!!.navigation))
  }
  @Test fun `batterie et chauffage, sans toucher a la navigation`() {
    val c = lireDonneesVoiture(proto { message(2) { message(3) { entier(114, 71) } } })!!
    assertEquals(71.0, c.donnees.batteriePct); assertEquals(ChangementsNavigation(), c.navigation)
    assertEquals(true, lireDonneesVoiture(proto { message(2) { message(4) { entier(122, 1) } } })!!.donnees.chauffageBatterie)
    assertNull(lireDonneesVoiture(proto { message(1) { entier(1, 2) } })) // refus
  }
}
