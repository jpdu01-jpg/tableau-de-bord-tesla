// Réglages de l'app. Les clés, le VIN et la clé de la voiture sont chiffrés avec une clé gardée par Android
// (Keystore, impossible à extraire du téléphone) : jamais dans le code ni dans git.
package fr.tableaudebord.app

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import fr.tableaudebord.coeur.CompteurMapbox
import fr.tableaudebord.coeur.octetsClePublique
import java.security.GeneralSecurityException
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.spec.ECGenParameterSpec
import java.security.spec.PKCS8EncodedKeySpec
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Clé de l'app pour la voiture : la partie privée ne quitte jamais le téléphone. */
class CleVoiture(val privee: PrivateKey, val publique: ByteArray)

class Reglages(contexte: Context) {
  private val prefs = contexte.getSharedPreferences("reglages", Context.MODE_PRIVATE)

  var jetonMapbox: String
    get() = lire("mapbox")
    set(v) = ecrire("mapbox", v)
  var jetonTeslemetry: String
    get() = lire("teslemetry")
    set(v) = ecrire("teslemetry", v)
  var vin: String
    get() = lire("vin")
    set(v) = ecrire("vin", v)

  var compteurMapbox: CompteurMapbox?
    get() = prefs.getString("mapbox-mois", null)?.let { CompteurMapbox(it, prefs.getInt("mapbox-n", 0)) }
    set(v) = prefs.edit().putString("mapbox-mois", v?.mois).putInt("mapbox-n", v?.n ?: 0).apply()

  /** Unité de la consigne du régulateur Teslemetry, devinée en roulant ; null : pas encore. */
  var regulateurEnMph: Boolean?
    get() = if (prefs.contains("regulateur-mph")) prefs.getBoolean("regulateur-mph", true) else null
    set(v) = prefs.edit().apply { if (v == null) remove("regulateur-mph") else putBoolean("regulateur-mph", v) }.apply()

  /** Créée la première fois, puis toujours la même : la voiture ne l'accepte qu'une fois. */
  val cleVoiture: CleVoiture by lazy {
    val privee = lire("cle-voiture-privee")
    val publique = lire("cle-voiture-publique")
    if (privee.isNotEmpty() && publique.isNotEmpty()) {
      CleVoiture(KeyFactory.getInstance("EC").generatePrivate(PKCS8EncodedKeySpec(octets(privee))), octets(publique))
    } else {
      val paire = KeyPairGenerator.getInstance("EC").apply { initialize(ECGenParameterSpec("secp256r1")) }.generateKeyPair()
      val o = octetsClePublique(paire.public)
      ecrire("cle-voiture-privee", texte(paire.private.encoded))
      ecrire("cle-voiture-publique", texte(o))
      CleVoiture(paire.private, o)
    }
  }

  // ---------- Chiffrement ----------

  private fun texte(o: ByteArray) = Base64.encodeToString(o, Base64.NO_WRAP)
  private fun octets(t: String) = Base64.decode(t, Base64.NO_WRAP)

  private fun cleAndroid(): SecretKey {
    val magasin = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
    (magasin.getKey(ALIAS, null) as? SecretKey)?.let { return it }
    return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").apply {
      init(KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
        .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
    }.generateKey()
  }

  private fun lire(nom: String): String {
    val o = prefs.getString(nom, null)?.let(::octets) ?: return ""
    return try {
      val c = Cipher.getInstance("AES/GCM/NoPadding")
      c.init(Cipher.DECRYPT_MODE, cleAndroid(), GCMParameterSpec(128, o, 0, 12))
      c.doFinal(o, 12, o.size - 12).toString(Charsets.UTF_8)
    } catch (_: GeneralSecurityException) {
      "" // illisible (clé Android perdue) : à ressaisir
    }
  }

  /** Valeur vide = effacer. */
  private fun ecrire(nom: String, valeur: String) {
    val v = valeur.trim()
    if (v.isEmpty()) {
      prefs.edit().remove(nom).apply()
      return
    }
    val c = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, cleAndroid()) }
    prefs.edit().putString(nom, texte(c.iv + c.doFinal(v.toByteArray()))).apply()
  }

  private companion object { const val ALIAS = "reglages" }
}
