package com.navora.navora.car

import androidx.car.app.Screen
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.LifecycleOwner

/**
 * Method/EventChannel contract between Dart and the native car shell.
 * Must stay in sync with lib/features/car/car_channel.dart and
 * lib/features/car/car_navigation_snapshot.dart.
 */
object CarBridge {
  const val METHOD_CHANNEL = "navora/car"
  const val EVENT_CHANNEL = "navora/car/commands"

  const val METHOD_UPDATE_NAVIGATION = "updateNavigation"
  const val METHOD_CLEAR_NAVIGATION = "clearNavigation"
  const val METHOD_UPDATE_TRIPS = "updateTrips"
  const val METHOD_GET_STATE = "getState"
  const val METHOD_UPDATE_SEARCH_RESULTS = "updateSearchResults"
  const val METHOD_START_NAVIGATION_SERVICE = "startNavigationService"
  const val METHOD_STOP_NAVIGATION_SERVICE = "stopNavigationService"

  const val KEY_DESTINATION = "destination"
  const val KEY_MANEUVER_TEXT = "maneuverText"
  const val KEY_ROAD = "road"
  const val KEY_DISTANCE_M = "distanceM"
  const val KEY_DURATION_S = "durationS"
  const val KEY_STEP_M = "stepM"
  const val KEY_TITLES = "titles"

  /** W2-4 trip progress key (additive: absent payloads stay valid as 0). */
  const val KEY_COMPLETION_PERCENT = "completionPercent"

  // EventChannel payload keys.
  const val KEY_COMMAND = "command"
  const val KEY_ARG = "arg"
  const val KEY_AT_MS = "atMs"

  // Search-result payload keys.
  const val KEY_QUERY = "query"
  const val KEY_RESULTS = "results"
  const val KEY_FAILED = "failed"
  const val KEY_SEARCH_TITLE = "title"
  const val KEY_SEARCH_SUBTITLE = "subtitle"
  const val KEY_SEARCH_LAT = "lat"
  const val KEY_SEARCH_LNG = "lng"

  // Car -> phone commands (EventChannel payloads + CarNavState command queue).
  const val CMD_START_DEMO = "startDemo"
  const val CMD_END_NAVIGATION = "endNavigation"
  const val CMD_TOGGLE_MUTE = "toggleMute"
  const val CMD_SEARCH = "search"
  const val CMD_SELECT_TRIP = "selectTrip"
  const val CMD_SELECT_SEARCH_RESULT = "selectSearchResult"

  /**
   * W2-4 progress validation: additive key, absent means 0 so every legacy
   * payload keeps validating; when present it must be an integer 0..100.
   */
  fun isValidCompletionPercent(raw: Any?): Boolean {
    if (raw == null) return true
    val value = (raw as? Number)?.toInt() ?: return false
    return value in 0..CarNavState.MAX_COMPLETION_PERCENT
  }

  /** Pure validation for updateNavigation payloads (also mirrored in Dart tests). */
  fun isValidNavigationPayload(map: Map<*, *>?): Boolean {
    if (map == null) return false
    val dest = map[KEY_DESTINATION] as? String ?: return false
    if (dest.trim().isEmpty()) return false
    val dist = (map[KEY_DISTANCE_M] as? Number)?.toDouble() ?: return false
    val dur = (map[KEY_DURATION_S] as? Number)?.toLong() ?: return false
    val step = (map[KEY_STEP_M] as? Number)?.toDouble() ?: return false
    if (!isValidCompletionPercent(map[KEY_COMPLETION_PERCENT])) return false
    return dist >= 0 && dur >= 0 && step >= 0
  }

  fun sanitizeTitle(raw: String?): String =
    (raw ?: "").trim().take(CarNavState.MAX_TITLE_CHARS)

  fun sanitizeTitles(raw: List<*>?): List<String> =
    (raw ?: emptyList<Any>())
      .mapNotNull { it as? String }
      .map { it.trim().take(CarNavState.MAX_TITLE_CHARS) }
      .filter { it.isNotEmpty() }
      .distinct()
      .take(CarNavState.MAX_TRIPS)

  /**
   * Parses one car-search row from the Dart payload. Null when unusable so
   * the car never renders a half-built row (id, blank title, bad coords).
   */
  fun parseSearchResult(raw: Any?): CarSearchResult? {
    val map = raw as? Map<*, *> ?: return null
    val rawTitle = map[KEY_SEARCH_TITLE] as? String ?: return null
    val title = rawTitle.trim().take(CarNavState.MAX_TITLE_CHARS)
    if (title.isEmpty()) return null
    val subtitle = ((map[KEY_SEARCH_SUBTITLE] as? String) ?: "")
      .trim()
      .take(CarNavState.MAX_TEXT_CHARS)
    val lat = (map[KEY_SEARCH_LAT] as? Number)?.toDouble() ?: return null
    val lng = (map[KEY_SEARCH_LNG] as? Number)?.toDouble() ?: return null
    if (lat.isNaN() || lng.isNaN()) return null
    if (lat < -90 || lat > 90) return null
    if (lng < -180 || lng > 180) return null
    return CarSearchResult(title, subtitle, lat, lng)
  }

  /** Sanitized search rows for the car template (cap + car text limits). */
  fun sanitizeSearchResults(raw: List<*>?): List<CarSearchResult> =
    (raw ?: emptyList<Any>())
      .mapNotNull { parseSearchResult(it) }
      .take(CarNavState.MAX_SEARCH_RESULTS)
}

/**
 * Re-renders [this] screen whenever Dart pushes new navigation state.
 *
 * The car screens are action-driven; without this, a live maneuver/ETA push
 * would only show after the driver touched something (docs/ANDROID_AUTO.md
 * §3 open item). Listener attach/detach follows the screen lifecycle so a
 * paused screen never calls invalidate() out of state.
 */
fun Screen.invalidateOnCarStateChanges() {
  val listener = CarNavListener {
    if (lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) invalidate()
  }
  lifecycle.addObserver(
    object : LifecycleEventObserver {
      override fun onStateChanged(source: LifecycleOwner, event: Lifecycle.Event) {
        when (event) {
          Lifecycle.Event.ON_START -> CarNavState.addListener(listener)
          Lifecycle.Event.ON_STOP -> CarNavState.removeListener(listener)
          else -> Unit
        }
      }
    },
  )
}
