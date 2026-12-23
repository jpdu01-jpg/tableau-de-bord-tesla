// Carte de navigation : fond OpenStreetMap (OpenFreeMap, gratuit, sans clé) affiché par MapLibre.
// Elle suit la voiture, sens de la marche vers le haut, avec l'itinéraire et la destination.
// Elle ne réagit pas aux doigts : toucher l'écran change d'affichage.
package fr.tableaudebord.app

import android.graphics.Color as CouleurAndroid
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import fr.tableaudebord.coeur.Ecran
import fr.tableaudebord.coeur.Point
import fr.tableaudebord.coeur.PositionGPS
import fr.tableaudebord.coeur.texteHeure
import fr.tableaudebord.coeur.zoomPourVitesse
import org.maplibre.android.MapLibre
import org.maplibre.android.camera.CameraPosition
import org.maplibre.android.camera.CameraUpdateFactory
import org.maplibre.android.geometry.LatLng
import org.maplibre.android.maps.MapLibreMap
import org.maplibre.android.maps.MapView
import org.maplibre.android.maps.Style
import org.maplibre.android.style.layers.CircleLayer
import org.maplibre.android.style.layers.LineLayer
import org.maplibre.android.style.layers.Property
import org.maplibre.android.style.layers.SymbolLayer
import org.maplibre.android.style.layers.PropertyFactory.circleColor
import org.maplibre.android.style.layers.PropertyFactory.circleRadius
import org.maplibre.android.style.layers.PropertyFactory.circleStrokeColor
import org.maplibre.android.style.layers.PropertyFactory.circleStrokeWidth
import org.maplibre.android.style.layers.PropertyFactory.lineCap
import org.maplibre.android.style.layers.PropertyFactory.lineColor
import org.maplibre.android.style.layers.PropertyFactory.lineJoin
import org.maplibre.android.style.layers.PropertyFactory.lineWidth
import org.maplibre.android.style.layers.PropertyFactory.textColor
import org.maplibre.android.style.sources.GeoJsonSource
import org.maplibre.geojson.Feature
import org.maplibre.geojson.FeatureCollection
import org.maplibre.geojson.LineString
import kotlin.math.roundToInt
import org.maplibre.geojson.Point as PointCarte

private const val STYLE = "https://tiles.openfreemap.org/styles/dark"
private const val VOITURE_Y = 0.675f // hauteur de la voiture dans l'écran : on voit loin devant

@Composable
fun Carte(e: Ecran, position: PositionGPS?, info: String?, prechauffage: String?, modifier: Modifier = Modifier) {
  BoxWithConstraints(modifier.clip(RoundedCornerShape(14.dp)).background(Verre)) {
    val hauteur = maxHeight
    FondDeCarte(e, position)
    if (position != null) Fleche(Modifier.align(Alignment.TopCenter).offset(y = hauteur * VOITURE_Y - 20.dp).size(40.dp))
    else Text("En attente de la position GPS…", color = Doux, fontSize = 13.sp, modifier = Modifier.align(Alignment.Center))

    Column(Modifier.align(Alignment.TopCenter).padding(8.dp), Arrangement.spacedBy(4.dp), Alignment.CenterHorizontally) {
      val nom = e.navigation.destinationNom
      Etiquette(if (nom != null) "⚑ $nom" else if (e.navigation.active) "Itinéraire en cours" else "Aucune destination", 14)
      if (info != null) Etiquette(info, 11)
      if (prechauffage != null) Etiquette("🔋 $prechauffage", 11)
    }
    Text("© OpenMapTiles · © OpenStreetMap", color = Doux, fontSize = 9.sp, // mention obligatoire des auteurs de la carte
      modifier = Modifier.align(Alignment.BottomStart).padding(start = 12.dp, bottom = 5.dp))
    if (e.navigation.active) InfosItineraire(e, Modifier.align(Alignment.BottomCenter).padding(start = 8.dp, end = 8.dp, bottom = 26.dp))
  }
}

@Composable
private fun Etiquette(texte: String, taille: Int) =
  Text(texte, color = Texte, fontSize = taille.sp, maxLines = 1, overflow = TextOverflow.Ellipsis,
    modifier = Modifier.background(Color.Black.copy(0.75f), RoundedCornerShape(12.dp)).padding(horizontal = 12.dp, vertical = 4.dp))

/** La voiture : la carte tourne sous elle, la flèche pointe donc toujours vers le haut. */
@Composable
private fun Fleche(modifier: Modifier) = Canvas(modifier) {
  drawCircle(BleuTesla.copy(alpha = 0.3f))
  val (l, h) = size
  drawPath(Path().apply { moveTo(l * 0.5f, h * 0.2f); lineTo(l * 0.72f, h * 0.76f); lineTo(l * 0.5f, h * 0.64f); lineTo(l * 0.28f, h * 0.76f); close() }, Color.White)
}

@Composable
private fun InfosItineraire(e: Ecran, modifier: Modifier) {
  val n = e.navigation
  val duree = n.minutesArrivee?.roundToInt()?.let { m -> if (m < 60) "$m min" else "${m / 60} h ${(m % 60).toString().padStart(2, '0')}" } ?: "--"
  Row(modifier.fillMaxWidth().background(Color.Black.copy(0.82f), RoundedCornerShape(12.dp)).padding(horizontal = 12.dp, vertical = 5.dp), Arrangement.SpaceBetween) {
    Info("Arrivée", e.heureArriveeMs?.let(::texteHeure) ?: "--:--", null)
    Info("Restant", nombre(n.kmArrivee, if ((n.kmArrivee ?: 99.0) < 10) 1 else 0), "km")
    Info("Durée", duree, null)
    Info("Trafic", n.retardTraficMin?.let { "+${nombre(it)}" } ?: "--", "min")
    Info("Batt. arrivée", nombre(n.batterieArriveePct), "%")
  }
}

@Composable
private fun FondDeCarte(e: Ecran, position: PositionGPS?) {
  val contexte = LocalContext.current
  val vue = remember {
    MapLibre.getInstance(contexte)
    MapView(contexte).apply { onCreate(null) }
  }
  var carte by remember { mutableStateOf<MapLibreMap?>(null) }
  var style by remember { mutableStateOf<Style?>(null) }

  // La carte suit la vie de l'écran (arrêtée quand l'app n'est plus visible)
  val cycle = LocalLifecycleOwner.current.lifecycle
  DisposableEffect(cycle) {
    val suivre = LifecycleEventObserver { _, ev ->
      when (ev) {
        Lifecycle.Event.ON_START -> vue.onStart()
        Lifecycle.Event.ON_RESUME -> vue.onResume()
        Lifecycle.Event.ON_PAUSE -> vue.onPause()
        Lifecycle.Event.ON_STOP -> vue.onStop()
        else -> Unit
      }
    }
    cycle.addObserver(suivre) // rejoue ON_START et ON_RESUME si l'écran est déjà visible
    vue.getMapAsync { c ->
      c.uiSettings.setAllGesturesEnabled(false)
      c.uiSettings.isCompassEnabled = false
      c.uiSettings.isLogoEnabled = false
      c.uiSettings.isAttributionEnabled = false // remplacée par la mention toujours visible, plus haut
      c.setStyle(Style.Builder().fromUri(STYLE)) { s -> preparer(s); style = s }
      carte = c
    }
    onDispose {
      cycle.removeObserver(suivre)
      if (cycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) vue.onPause()
      if (cycle.currentState.isAtLeast(Lifecycle.State.STARTED)) vue.onStop()
      vue.onDestroy()
    }
  }
  AndroidView({ vue }, Modifier.fillMaxSize())

  var suivie by remember { mutableStateOf(false) }
  LaunchedEffect(carte, position) {
    val c = carte ?: return@LaunchedEffect
    val p = position ?: return@LaunchedEffect
    val camera = CameraUpdateFactory.newCameraPosition(CameraPosition.Builder()
      .target(LatLng(p.lat, p.lon)).zoom(zoomPourVitesse(e.vitesseKmh)).bearing(p.cap ?: c.cameraPosition.bearing).tilt(50.0)
      .padding(0.0, vue.height * (2.0 * VOITURE_Y - 1), 0.0, 0.0).build())
    if (suivie) c.easeCamera(camera, 950, false) else { c.moveCamera(camera); suivie = true }
  }
  LaunchedEffect(style, e.navigation.trace) {
    val points = e.navigation.trace.orEmpty().map(::surCarte)
    style?.getSourceAs<GeoJsonSource>("itineraire")?.setGeoJson(
      FeatureCollection.fromFeatures(if (points.size < 2) emptyList() else listOf(Feature.fromGeometry(LineString.fromLngLats(points)))))
  }
  LaunchedEffect(style, e.navigation.destinationPos) {
    style?.getSourceAs<GeoJsonSource>("destination")?.setGeoJson(
      FeatureCollection.fromFeatures(listOfNotNull(e.navigation.destinationPos?.let { Feature.fromGeometry(surCarte(it)) })))
  }
}

private fun surCarte(p: Point): PointCarte = PointCarte.fromLngLat(p.lon, p.lat)

private fun preparer(s: Style) {
  // Le style sombre est trop discret pour la conduite : routes et noms plus clairs
  for (couche in s.layers) {
    if (couche is LineLayer && couche.sourceLayer == "transportation") {
      couche.setProperties(lineColor(CouleurAndroid.parseColor(if ("casing" in couche.id) "#1c232b" else "#465362")))
    } else if (couche is SymbolLayer) couche.setProperties(textColor(CouleurAndroid.parseColor("#b9c4d0")))
  }
  s.addSource(GeoJsonSource("itineraire"))
  s.addSource(GeoJsonSource("destination"))
  for ((nom, couleur, largeur) in listOf(Triple("bord", "#0b2a66", 11f), Triple("trait", "#3e82ff", 7f))) {
    s.addLayer(LineLayer("itineraire-$nom", "itineraire").withProperties(
      lineColor(CouleurAndroid.parseColor(couleur)), lineWidth(largeur), lineCap(Property.LINE_CAP_ROUND), lineJoin(Property.LINE_JOIN_ROUND)))
  }
  s.addLayer(CircleLayer("destination", "destination").withProperties(
    circleColor(CouleurAndroid.parseColor("#3e82ff")), circleRadius(9f), circleStrokeColor(CouleurAndroid.WHITE), circleStrokeWidth(3f)))
}
