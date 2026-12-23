// Lecture et écriture du format « protobuf » (messages binaires de Tesla), réduit à ce dont l'app a besoin.
// Un message = une suite de champs : numéro du champ, type, valeur.
package fr.tableaudebord.coeur

import java.io.ByteArrayOutputStream

/** Écrit un message champ par champ. */
internal class EcritureProto {
  private val sortie = ByteArrayOutputStream()
  private fun varint(valeur: Long) {
    var v = valeur
    while (v and 0x7fL.inv() != 0L) {
      sortie.write(((v and 0x7f) or 0x80).toInt())
      v = v ushr 7
    }
    sortie.write(v.toInt())
  }
  fun entier(champ: Int, v: Long) = apply { varint(champ * 8L); varint(v) }
  fun octets(champ: Int, o: ByteArray) = apply { varint(champ * 8L + 2); varint(o.size.toLong()); sortie.write(o, 0, o.size) }
  fun message(champ: Int, contenu: EcritureProto.() -> Unit) = octets(champ, proto(contenu))
  fun fixe32(champ: Int, v: Int) = apply { varint(champ * 8L + 5); for (i in 0..3) sortie.write(v ushr (8 * i)) }
  fun resultat(): ByteArray = sortie.toByteArray()
}

internal fun proto(contenu: EcritureProto.() -> Unit): ByteArray = EcritureProto().apply(contenu).resultat()

/** Message lu : dernière valeur de chaque champ (Long pour un entier, Int pour 32 bits fixes, ByteArray pour le reste). */
internal class MessageProto(private val champs: Map<Int, Any>) {
  fun present(champ: Int) = champ in champs
  fun entier(champ: Int): Long? = champs[champ] as? Long
  fun fixe32(champ: Int): Int? = champs[champ] as? Int
  fun flottant(champ: Int): Double? = fixe32(champ)?.let { Float.fromBits(it).toDouble() }?.takeIf { it.isFinite() }
  fun octets(champ: Int): ByteArray? = champs[champ] as? ByteArray
  fun texte(champ: Int): String? = octets(champ)?.toString(Charsets.UTF_8)
  fun message(champ: Int): MessageProto? = octets(champ)?.let(::lireProto)
}

/** Lit un message, ou null s'il est tronqué ou illisible. */
internal fun lireProto(o: ByteArray): MessageProto? {
  val champs = mutableMapOf<Int, Any>()
  var i = 0
  fun varint(): Long? {
    var v = 0L
    var decalage = 0
    while (i < o.size && decalage < 64) {
      val b = o[i++].toInt()
      v = v or ((b and 0x7f).toLong() shl decalage)
      if (b and 0x80 == 0) return v
      decalage += 7
    }
    return null
  }
  while (i < o.size) {
    val cle = varint() ?: return null
    val champ = (cle ushr 3).toInt()
    when ((cle and 7).toInt()) {
      0 -> champs[champ] = varint() ?: return null
      1 -> { if (o.size - i < 8) return null; i += 8 } // 64 bits fixes : jamais utilisé ici, sauté
      2 -> {
        val longueur = varint() ?: return null
        if (longueur < 0 || longueur > o.size - i) return null
        champs[champ] = o.copyOfRange(i, i + longueur.toInt())
        i += longueur.toInt()
      }
      5 -> {
        if (o.size - i < 4) return null
        champs[champ] = (0..3).fold(0) { v, n -> v or ((o[i + n].toInt() and 0xff) shl (8 * n)) }
        i += 4
      }
      else -> return null
    }
  }
  return MessageProto(champs)
}
