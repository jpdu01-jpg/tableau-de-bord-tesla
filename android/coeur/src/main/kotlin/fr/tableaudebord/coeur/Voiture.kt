// Dialogue avec la voiture par son propre Bluetooth, sans boîtier ni abonnement.
// D'après le protocole publié par Tesla : https://github.com/teslamotors/vehicle-command (pkg/protocol/protocol.md).
//
// 1. L'app possède une clé, que la voiture accepte une fois pour toutes (carte posée sur la console, puis accord à l'écran).
//    Cette clé a le rôle « Vehicle Monitor » : elle peut lire les données, jamais ouvrir ni commander la voiture.
// 2. À chaque connexion, l'app et la voiture s'accordent sur un secret commun (échange de clés), qui chiffre la suite.
// 3. L'app demande l'état de conduite, la charge et la climatisation ; la voiture répond, chiffré.
//
// Tout est pur ici (aucun Bluetooth) : les messages d'exemple de Tesla servent de tests.
package fr.tableaudebord.coeur

import java.math.BigInteger
import java.security.AlgorithmParameters
import java.security.GeneralSecurityException
import java.security.KeyFactory
import java.security.MessageDigest
import java.security.PrivateKey
import java.security.PublicKey
import java.security.interfaces.ECPublicKey
import java.security.spec.ECGenParameterSpec
import java.security.spec.ECParameterSpec
import java.security.spec.ECPoint
import java.security.spec.ECPublicKeySpec
import java.util.zip.DataFormatException
import java.util.zip.Inflater
import javax.crypto.Cipher
import javax.crypto.KeyAgreement
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

const val SERVICE_TESLA = "00000211-b2d1-43f0-9b88-960cebf8b91e"
const val VERS_VOITURE = "00000212-b2d1-43f0-9b88-960cebf8b91e"
const val DEPUIS_VOITURE = "00000213-b2d1-43f0-9b88-960cebf8b91e"

/** Partie de la voiture à qui l'on parle : sécurité (portes, clés) ou écran central (conduite, navigation). */
enum class Domaine(val numero: Long) { SECURITE(2), ECRAN(3) }

/** VIN valide : 17 lettres et chiffres, sans I, O ni Q. */
fun vinValide(vin: String) = Regex("[A-HJ-NPR-Z0-9]{17}").matches(vin)

/** Nom Bluetooth de la voiture : S + début de l'empreinte SHA-1 du VIN + C. */
fun nomBluetooth(vin: String) = "S" + hex(sha("SHA-1", vin.toByteArray()).copyOf(8)) + "C"

internal fun hex(o: ByteArray) = o.joinToString("") { "%02x".format(it) }
private fun sha(nom: String, o: ByteArray) = MessageDigest.getInstance(nom).digest(o)
private fun hmac(cle: ByteArray, o: ByteArray) = Mac.getInstance("HmacSHA256").apply { init(SecretKeySpec(cle, "HmacSHA256")) }.doFinal(o)

// ---------- Morceaux Bluetooth ----------

/** Un message voyage précédé de sa longueur (2 octets) et découpé en morceaux. */
fun avecLongueur(message: ByteArray) = byteArrayOf((message.size shr 8).toByte(), message.size.toByte()) + message

/** Recolle les morceaux reçus. Un silence de plus d'une seconde jette le début d'un message incomplet. */
class Recollage {
  private var tampon = ByteArray(0)
  private var dernier = Double.NEGATIVE_INFINITY

  fun ajouter(morceau: ByteArray, maintenantMs: Double): List<ByteArray> {
    if (maintenantMs - dernier > 1000) tampon = ByteArray(0)
    dernier = maintenantMs
    tampon += morceau
    val messages = mutableListOf<ByteArray>()
    while (tampon.size >= 2) {
      val longueur = (tampon[0].toInt() and 0xff) * 256 + (tampon[1].toInt() and 0xff)
      if (longueur > TAILLE_MAX) { tampon = ByteArray(0); break }
      if (tampon.size < 2 + longueur) break
      messages += tampon.copyOfRange(2, 2 + longueur)
      tampon = tampon.copyOfRange(2 + longueur, tampon.size)
    }
    return messages
  }

  private companion object { const val TAILLE_MAX = 1024 }
}

// ---------- Clés ----------

/** Clé publique au format Tesla : 04, puis x et y sur 32 octets. */
fun octetsClePublique(cle: PublicKey): ByteArray {
  val w = (cle as ECPublicKey).w
  fun sur32(n: BigInteger) = n.toByteArray().let { o -> if (o.size > 32) o.copyOfRange(o.size - 32, o.size) else ByteArray(32 - o.size) + o }
  return byteArrayOf(4) + sur32(w.affineX) + sur32(w.affineY)
}

internal fun lireClePublique(o: ByteArray): PublicKey {
  if (o.size != 65 || o[0].toInt() != 4) throw GeneralSecurityException("clé publique illisible")
  val courbe = AlgorithmParameters.getInstance("EC").apply { init(ECGenParameterSpec("secp256r1")) }.getParameterSpec(ECParameterSpec::class.java)
  val point = ECPoint(BigInteger(1, o.copyOfRange(1, 33)), BigInteger(1, o.copyOfRange(33, 65)))
  return KeyFactory.getInstance("EC").generatePublic(ECPublicKeySpec(point, courbe))
}

/** Secret commun : ECDH, puis 16 premiers octets de SHA-1 (imposé par Tesla). */
internal fun secretCommun(privee: PrivateKey, publique: PublicKey): ByteArray {
  val x = KeyAgreement.getInstance("ECDH").apply { init(privee); doPhase(publique, true) }.generateSecret()
  return sha("SHA-1", x).copyOf(16)
}

/**
 * Demande d'ajout de la clé de l'app, rôle « Vehicle Monitor » (lecture seule). La voiture attend ensuite une carte
 * posée sur le lecteur de la console et un accord sur son écran.
 */
fun demandeAjoutCle(clePublique: ByteArray): ByteArray {
  val operation = proto {
    message(16) { // WhitelistOperation
      message(5) { // addKeyToWhitelistAndAddPermissions
        message(1) { octets(1, clePublique) }
        entier(4, ROLE_LECTURE_SEULE)
      }
      message(6) { entier(1, 7) } // type de clé : téléphone Android
    }
  }
  return proto { message(1) { octets(2, operation); entier(3, 2) } } // 2 = autorisé par la carte présentée
}

private const val ROLE_LECTURE_SEULE = 5L // ROLE_VEHICLE_MONITOR

// ---------- Session chiffrée ----------

/** Ce que contient une réponse de la voiture. */
sealed interface Reponse {
  /** Session ouverte ou remise à jour. */
  data object SessionPrete : Reponse
  /** La voiture ne connaît pas la clé de l'app : il faut l'ajouter. */
  data object CleInconnue : Reponse
  data class Contenu(val octets: ByteArray) : Reponse
  /** Refus de la voiture (numéro d'erreur Tesla). `rouvrir` : la session doit être rouverte avant de recommencer. */
  data class Refus(val erreur: Int, val rouvrir: Boolean) : Reponse
  /** Message pour quelqu'un d'autre, périmé ou illisible. */
  data object Ignoree : Reponse
}

/** Une demande envoyée : ses octets, et de quoi reconnaître sa réponse. */
class Demande internal constructor(
  val octets: ByteArray,
  internal val domaine: Domaine,
  internal val adresse: ByteArray,
  internal val uuid: ByteArray,
  internal val empreinte: ByteArray?, // signature de la demande : elle authentifie aussi la réponse
)

/** Session chiffrée avec une partie de la voiture. `hasard` : octets aléatoires (fixes dans les tests). */
class SessionVoiture(
  private val vin: String,
  private val clePrivee: PrivateKey,
  private val clePublique: ByteArray,
  private val domaine: Domaine = Domaine.ECRAN,
  private val hasard: (Int) -> ByteArray,
) {
  private var secret: ByteArray? = null
  private var epoque = ByteArray(0)
  private var compteur = 0L
  private var zeroMs = 0.0 // heure du téléphone quand l'horloge de la voiture valait 0
  private val compteursRecus = mutableSetOf<Long>() // une réponse déjà vue est refusée
  private var demandeDesCompteurs: Demande? = null

  val prete: Boolean get() = secret != null
  fun fermer() { secret = null }

  private fun EcritureProto.entete(adresse: ByteArray) {
    message(6) { entier(1, domaine.numero) }
    message(7) { octets(2, adresse) }
  }

  /** Première demande de chaque connexion : la clé publique et l'horloge de la voiture. */
  fun demanderSession(): Demande {
    val adresse = hasard(16)
    val uuid = hasard(16)
    val octets = proto { entete(adresse); message(14) { octets(1, clePublique) }; octets(51, uuid) }
    return Demande(octets, domaine, adresse, uuid, null)
  }

  /** Chiffre une demande (AES-GCM). La session doit être prête. `compression` : accepter une réponse compressée (demandes de données). */
  fun chiffrer(contenu: ByteArray, maintenantMs: Double, compression: Boolean = false): Demande {
    val cle = checkNotNull(secret) { "session fermée" }
    compteur++
    val drapeaux = REPONSE_CHIFFREE or if (compression) COMPRESSION_ACCEPTEE else 0
    val expire = ((maintenantMs - zeroMs) / 1000).toLong().toInt() + DUREE_DEMANDE_S
    val meta = Meta().ajouter(TAG_TYPE, AES_GCM_PERSONNALISE).ajouter(TAG_DOMAINE, domaine.numero.toInt()).ajouter(TAG_VIN, vin.toByteArray())
      .ajouter(TAG_EPOQUE, epoque).nombre(TAG_EXPIRE, expire).nombre(TAG_COMPTEUR, compteur.toInt()).nombre(TAG_DRAPEAUX, drapeaux)
    val nonce = hasard(12)
    val sortie = aes(Cipher.ENCRYPT_MODE, cle, nonce, sha("SHA-256", meta.fin()), contenu)
    val signature = sortie.copyOfRange(contenu.size, sortie.size)
    val adresse = hasard(16)
    val uuid = hasard(16)
    val octets = proto {
      entete(adresse)
      octets(10, sortie.copyOf(contenu.size))
      message(13) {
        message(1) { octets(1, clePublique) }
        message(5) { octets(1, epoque); octets(2, nonce); entier(3, compteur); fixe32(4, expire); octets(5, signature) }
      }
      octets(51, uuid)
      entier(52, drapeaux.toLong())
    }
    return Demande(octets, domaine, adresse, uuid, byteArrayOf(AES_GCM_PERSONNALISE.toByte()) + signature)
  }

  /** Lit un message reçu, en réponse à `demande`. */
  fun lire(octets: ByteArray, demande: Demande, maintenantMs: Double): Reponse {
    val m = lireProto(octets) ?: return Reponse.Ignoree
    if (m.message(7)?.entier(1) != domaine.numero) return Reponse.Ignoree
    if (m.message(6)?.octets(2)?.contentEquals(demande.adresse) != true) return Reponse.Ignoree
    val pour = m.octets(50)
    if (pour != null && pour.isNotEmpty() && !pour.contentEquals(demande.uuid)) return Reponse.Ignoree
    val erreur = (m.message(12)?.entier(2) ?: 0L).toInt()

    val info = m.octets(15)
    if (info != null) {
      val s = lireProto(info) ?: return Reponse.Ignoree
      if (s.entier(5) == 1L) return Reponse.CleInconnue
      if (!ouvrir(info, s, demande.uuid, m.message(13)?.message(6)?.octets(1), maintenantMs)) return Reponse.Ignoree
      // une session jointe à un refus : à jour, il suffit de recommencer la demande
      return if (erreur == 0) Reponse.SessionPrete else Reponse.Refus(erreur, rouvrir = false)
    }
    if (erreur == ERREUR_CLE_INCONNUE || erreur == ERREUR_CLE_INACTIVE) return Reponse.CleInconnue
    // « Trop longue » arrive sans contenu, avec une signature invérifiable : sans danger, elle fait seulement échouer la demande.
    val tropLongue = erreur == ERREUR_TROP_LONGUE && (m.octets(10)?.isNotEmpty() != true)
    if (erreur != 0 && (m.message(13) == null || tropLongue)) return Reponse.Refus(erreur, rouvrir = erreur in ERREURS_SESSION)

    val contenu = m.octets(10) ?: return Reponse.Ignoree
    // Une réponse non chiffrée n'est pas authentifiée : on ne l'accepte pas.
    val gcm = m.message(13)?.message(9) ?: return Reponse.Ignoree
    val cle = secret ?: return Reponse.Ignoree
    val empreinte = demande.empreinte ?: return Reponse.Ignoree
    val nonce = gcm.octets(1)?.takeIf { it.size == 12 } ?: return Reponse.Ignoree
    val signature = gcm.octets(3) ?: return Reponse.Ignoree
    val numero = gcm.entier(2) ?: 0L
    val drapeaux = (m.entier(52) ?: 0L).toInt()
    val meta = Meta().ajouter(TAG_TYPE, AES_GCM_REPONSE).ajouter(TAG_DOMAINE, domaine.numero.toInt()).ajouter(TAG_VIN, vin.toByteArray())
      .nombre(TAG_COMPTEUR, numero.toInt()).nombre(TAG_DRAPEAUX, drapeaux)
      .ajouter(TAG_EMPREINTE, empreinte).nombre(TAG_ERREUR, erreur)
    val clair = try {
      aes(Cipher.DECRYPT_MODE, cle, nonce, sha("SHA-256", meta.fin()), contenu + signature)
    } catch (_: GeneralSecurityException) {
      return Reponse.Ignoree
    }
    if (demandeDesCompteurs !== demande) { compteursRecus.clear(); demandeDesCompteurs = demande }
    if (!compteursRecus.add(numero)) return Reponse.Ignoree
    if (erreur != 0) return Reponse.Refus(erreur, rouvrir = erreur in ERREURS_SESSION)
    if (drapeaux and REPONSE_COMPRESSEE == 0) return Reponse.Contenu(clair)
    return decompresser(clair)?.let { Reponse.Contenu(it) } ?: Reponse.Ignoree // seulement une fois l'authenticité vérifiée
  }

  /** Vérifie l'authenticité de la session envoyée par la voiture, puis l'adopte. */
  private fun ouvrir(info: ByteArray, s: MessageProto, uuid: ByteArray, signature: ByteArray?, maintenantMs: Double): Boolean {
    val cle = try {
      secretCommun(clePrivee, lireClePublique(s.octets(2) ?: return false))
    } catch (_: GeneralSecurityException) {
      return false
    }
    val meta = Meta().ajouter(TAG_TYPE, HMAC).ajouter(TAG_VIN, vin.toByteArray()).ajouter(TAG_DEFI, uuid)
    val attendue = hmac(hmac(cle, "session info".toByteArray()), meta.fin() + info)
    if (signature == null || !MessageDigest.isEqual(attendue, signature)) return false
    val nouvelleEpoque = s.octets(3) ?: return false
    val nouveauCompteur = s.entier(1) ?: 0L
    // Même époque : le compteur ne recule jamais (la voiture refuse un numéro déjà utilisé).
    compteur = if (secret?.contentEquals(cle) == true && epoque.contentEquals(nouvelleEpoque)) maxOf(compteur, nouveauCompteur) else nouveauCompteur
    secret = cle
    epoque = nouvelleEpoque
    zeroMs = maintenantMs - ((s.fixe32(4) ?: 0).toLong() and 0xffffffffL) * 1000.0
    return true
  }

  private fun aes(mode: Int, cle: ByteArray, nonce: ByteArray, associees: ByteArray, donnees: ByteArray): ByteArray =
    Cipher.getInstance("AES/GCM/NoPadding").apply {
      init(mode, SecretKeySpec(cle, "AES"), GCMParameterSpec(128, nonce))
      updateAAD(associees)
    }.doFinal(donnees)

  /** Contenu d'une réponse compressée (zlib) ; null si elle est abîmée ou trop grande. */
  private fun decompresser(o: ByteArray): ByteArray? {
    val zlib = Inflater()
    return try {
      zlib.setInput(o)
      val sortie = ByteArray(TAILLE_DECOMPRESSEE_MAX)
      val n = zlib.inflate(sortie)
      if (zlib.finished()) sortie.copyOf(n) else null
    } catch (_: DataFormatException) {
      null
    } finally {
      zlib.end()
    }
  }

  /** Informations signées avec le message : suite de (étiquette, longueur, valeur), terminée par ff. */
  private class Meta {
    private var o = ByteArray(0)
    fun ajouter(tag: Int, v: ByteArray) = apply { o += byteArrayOf(tag.toByte(), v.size.toByte()) + v }
    fun ajouter(tag: Int, v: Int) = ajouter(tag, byteArrayOf(v.toByte()))
    fun nombre(tag: Int, v: Int) = ajouter(tag, byteArrayOf((v ushr 24).toByte(), (v ushr 16).toByte(), (v ushr 8).toByte(), v.toByte()))
    fun fin() = o + 0xff.toByte()
  }

  private companion object {
    const val DUREE_DEMANDE_S = 5
    const val REPONSE_CHIFFREE = 2
    // L'état de conduite dépasse souvent la taille permise en Bluetooth (historique mensuel des kilomètres depuis
    // 2026.44, navigation) : la voiture refuse alors (erreur 25). On accepte donc une réponse compressée. Ces deux
    // drapeaux ne sont pas dans la documentation de Tesla, mais relevés par d'autres projets :
    // https://github.com/teslamotors/vehicle-command/issues/547 et https://github.com/yoziru/tesla-ble/pull/142
    const val REPONSE_COMPRESSEE = 8
    const val COMPRESSION_ACCEPTEE = 16
    const val TAILLE_DECOMPRESSEE_MAX = 4096
    const val ERREUR_TROP_LONGUE = 25
    const val AES_GCM_PERSONNALISE = 5
    const val HMAC = 6
    const val AES_GCM_REPONSE = 9
    const val TAG_TYPE = 0
    const val TAG_DOMAINE = 1
    const val TAG_VIN = 2
    const val TAG_EPOQUE = 3
    const val TAG_EXPIRE = 4
    const val TAG_COMPTEUR = 5
    const val TAG_DEFI = 6
    const val TAG_DRAPEAUX = 7
    const val TAG_EMPREINTE = 8
    const val TAG_ERREUR = 9
    const val ERREUR_CLE_INCONNUE = 3
    const val ERREUR_CLE_INACTIVE = 4
    val ERREURS_SESSION = setOf(5, 6, 15, 17, 26) // signature, compteur, époque, délai dépassé, compteur répété
  }
}

// ---------- Présence (sans clé, sans garder la voiture éveillée) ----------

/** Demande à la partie sécurité si quelqu'un est à bord. Lisible sans clé ; ne réveille pas l'écran. */
fun demanderPresence(hasard: (Int) -> ByteArray): Demande {
  val adresse = hasard(16)
  val uuid = hasard(16)
  val octets = proto {
    message(6) { entier(1, Domaine.SECURITE.numero) }
    message(7) { octets(2, adresse) }
    octets(10, proto { message(1) { entier(1, 0) } })
    octets(51, uuid)
  }
  return Demande(octets, Domaine.SECURITE, adresse, uuid, null)
}

/** true : quelqu'un à bord ; false : personne ; null : autre message. */
fun lirePresence(octets: ByteArray, demande: Demande): Boolean? {
  val m = lireProto(octets) ?: return null
  if (m.message(6)?.octets(2)?.contentEquals(demande.adresse) != true) return null
  val etat = m.message(10)?.message(1) ?: return null
  return etat.entier(4) == 2L
}

// ---------- Données de la voiture ----------

enum class Donnees(internal val champ: Int) { CONDUITE(4), CHARGE(2), CLIMAT(3) }

/** Action → vehicleAction → getVehicleData → (conduite, charge ou climatisation). */
fun demandeDonnees(d: Donnees): ByteArray = proto { message(2) { message(1) { octets(d.champ, ByteArray(0)) } } }

/** Réponse de la voiture → message pour la conduite, ou null si elle est illisible ou refusée. */
fun lireDonneesVoiture(octets: ByteArray): MessageTesla? {
  val r = lireProto(octets) ?: return null
  if (r.message(1)?.entier(1) == 2L) return null // OPERATIONSTATUS_ERROR
  val v = r.message(2) ?: return null
  val conduite = v.message(5)
  return MessageTesla(
    donnees = DonneesTesla(
      puissanceKw = conduite?.entier(103)?.toInt()?.toDouble(),
      rapport = conduite?.message(1)?.let { s -> RAPPORTS.firstOrNull { s.present(it.first) }?.second },
      batteriePct = v.message(3)?.entier(114)?.toDouble(),
      chauffageBatterie = v.message(4)?.entier(122)?.let { it != 0L },
    ),
    navigation = conduite?.let(::navigationVoiture) ?: ChangementsNavigation(),
  )
}

private val RAPPORTS = listOf(2 to "P", 3 to "R", 4 to "N", 5 to "D")

/**
 * L'état de conduite décrit toute la navigation : ce qui manque n'existe plus. Une position seule ne suffit pas à
 * conclure qu'un trajet est en cours : il faut aussi un nom ou une distance restante.
 * L'itinéraire (`trace`) n'est pas fourni par la voiture : l'app le calcule (Itineraire.kt).
 */
private fun navigationVoiture(c: MessageProto): ChangementsNavigation {
  val km = c.flottant(9)?.let { it * MILE_KM }
  val nom = c.texte(7)?.ifEmpty { null } ?: if (km != null && km > 0) "Destination" else null
  if (nom == null) return ChangementsNavigation(Recu(null), Recu(null), Recu(null), Recu(null), Recu(null), Recu(null), Recu(null))
  val pos = c.message(12)?.let { p -> Point(p.flottant(1) ?: return@let null, p.flottant(2) ?: return@let null) }
    ?.takeIf { it.lat != 0.0 || it.lon != 0.0 }
  return ChangementsNavigation(
    destinationNom = Recu(nom),
    destinationPos = Recu(pos),
    minutesArrivee = Recu(c.flottant(8)),
    kmArrivee = Recu(km),
    retardTraficMin = Recu(c.flottant(10)),
    batterieArriveePct = Recu(c.flottant(11)),
  )
}
