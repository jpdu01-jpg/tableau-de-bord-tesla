// Son de l'app, fabriqué à la volée (aucun fichier audio) : les mêmes notes que src/son.js et Son.swift.
package fr.tableaudebord.app

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioTrack
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.min

private const val FREQUENCE_ECH = 44100
private const val DUREE_S = 0.85

class Son(contexte: Context, private val portee: CoroutineScope) {
  private val audio = contexte.getSystemService(AudioManager::class.java)
  // Type « guidage » : entendu même téléphone en mode silencieux, au volume du multimédia
  private val attributs = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ASSISTANCE_NAVIGATION_GUIDANCE)
    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build()

  /**
   * Entrée dans une zone de danger : deux doubles notes montantes (la5 → mi6), au timbre doux et net,
   * pour ne pas les confondre avec les bips de la voiture.
   */
  fun zoneDanger() {
    portee.launch {
      val notes = echantillons(listOf(0.0 to 880.0, 0.18 to 1319.0, 0.48 to 880.0, 0.66 to 1319.0))
      // la musique baisse le temps du son, puis revient à son volume
      val priorite = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK).setAudioAttributes(attributs).build()
      audio.requestAudioFocus(priorite)
      var lecteur: AudioTrack? = null
      try {
        lecteur = AudioTrack.Builder().setAudioAttributes(attributs)
          .setAudioFormat(AudioFormat.Builder().setEncoding(AudioFormat.ENCODING_PCM_16BIT).setSampleRate(FREQUENCE_ECH)
            .setChannelMask(AudioFormat.CHANNEL_OUT_MONO).build())
          .setTransferMode(AudioTrack.MODE_STATIC).setBufferSizeInBytes(notes.size * 2).build()
        lecteur.write(notes, 0, notes.size)
        lecteur.play()
        delay((DUREE_S * 1000).toLong() + 300)
      } catch (_: RuntimeException) {
        // son indisponible sur ce téléphone : l'avertissement reste affiché
      } finally {
        lecteur?.release()
        audio.abandonAudioFocusRequest(priorite)
      }
    }
  }

  /** Notes (début en s, fréquence en Hz) en onde triangle : attaque courte, extinction rapide. */
  private fun echantillons(notes: List<Pair<Double, Double>>): ShortArray {
    val somme = DoubleArray((DUREE_S * FREQUENCE_ECH).toInt())
    for ((debut, frequence) in notes) {
      val premier = (debut * FREQUENCE_ECH).toInt()
      for (i in 0 until min((0.16 * FREQUENCE_ECH).toInt(), somme.size - premier)) {
        val t = i.toDouble() / FREQUENCE_ECH
        val triangle = 4 * abs(t * frequence % 1 - 0.5) - 1
        somme[premier + i] += 0.5 * triangle * min(1.0, t / 0.01) * exp(-t * 30)
      }
    }
    return ShortArray(somme.size) { (somme[it].coerceIn(-1.0, 1.0) * 32767).toInt().toShort() }
  }
}
