// Calculs géographiques de base (portage de Geo.swift et src/lib/geo.js).
package fr.tableaudebord.coeur

import kotlin.math.asin
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin
import kotlin.math.sqrt

/** Un point sur la Terre, en degrés. */
data class Point(val lat: Double, val lon: Double)

internal const val R_TERRE = 6371008.8 // rayon moyen de la Terre, en mètres
internal fun rad(d: Double) = d * Math.PI / 180
internal fun deg(r: Double) = r * 180 / Math.PI

/** Distance en mètres entre deux points (formule de haversine). */
fun distanceM(a: Point, b: Point): Double {
  val dLat = rad(b.lat - a.lat)
  val dLon = rad(b.lon - a.lon)
  val h = sin(dLat / 2).pow(2) + cos(rad(a.lat)) * cos(rad(b.lat)) * sin(dLon / 2).pow(2)
  return 2 * R_TERRE * asin(min(1.0, sqrt(h)))
}

/** Cap en degrés (0 = nord, 90 = est) pour aller de a vers b. */
fun capDeg(a: Point, b: Point): Double {
  val phi1 = rad(a.lat)
  val phi2 = rad(b.lat)
  val dl = rad(b.lon - a.lon)
  val y = sin(dl) * cos(phi2)
  val x = cos(phi1) * sin(phi2) - sin(phi1) * cos(phi2) * cos(dl)
  return normaliser360(deg(atan2(y, x)))
}

/** Point situé à `distance` mètres de `depart`, dans la direction `cap` (degrés). */
fun destination(depart: Point, cap: Double, distance: Double): Point {
  val delta = distance / R_TERRE
  val theta = rad(cap)
  val phi1 = rad(depart.lat)
  val phi2 = asin(sin(phi1) * cos(delta) + cos(phi1) * sin(delta) * cos(theta))
  val l2 = rad(depart.lon) + atan2(sin(theta) * sin(delta) * cos(phi1), cos(delta) - sin(phi1) * sin(phi2))
  return Point(deg(phi2), deg(l2))
}

/** Ramène un angle dans [0, 360[. */
fun normaliser360(a: Double): Double {
  val r = a % 360
  return if (r < 0) r + 360 else r
}

/** Écart signé de a vers b, dans ]-180, 180]. */
fun ecartAngle(a: Double, b: Double): Double {
  val d = normaliser360(b - a)
  return if (d > 180) d - 360 else d
}

data class DistanceSegment(val distance: Double, val cap: Double)

/**
 * Distance en mètres entre un point p et le segment [a, b], et cap du segment (a → b).
 * Projection plane locale : précise à quelques centimètres sur les petites distances.
 */
fun pointSegment(p: Point, a: Point, b: Point): DistanceSegment {
  val kx = cos(rad(p.lat)) * rad(1.0) * R_TERRE // mètres par degré de longitude
  val ky = rad(1.0) * R_TERRE // mètres par degré de latitude
  val ax = (a.lon - p.lon) * kx
  val ay = (a.lat - p.lat) * ky
  val dx = (b.lon - p.lon) * kx - ax
  val dy = (b.lat - p.lat) * ky - ay
  val len2 = dx * dx + dy * dy
  val t = if (len2 == 0.0) 0.0 else (-(ax * dx + ay * dy) / len2).coerceIn(0.0, 1.0)
  return DistanceSegment(hypot(ax + t * dx, ay + t * dy), capDeg(a, b))
}
