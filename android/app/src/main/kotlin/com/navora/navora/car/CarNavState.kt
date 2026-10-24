package com.navora.navora.car

import androidx.car.app.model.Distance
import androidx.car.app.navigation.model.Maneuver
import java.util.Locale
import java.util.concurrent.CopyOnWriteArrayList

/** One car command waiting for the Dart side (FIFO queue, one poll per tick). */
data class CarCommandEvent(
  val command: String,
  val arg: String,
  val atMs: Long,
  val sequence: Long,
)

/** One car-safe destination search row mirrored from a Photon result. */
data class CarSearchResult(
  val title: String,
  val subtitle: String,
  val lat: Double,
  val lng: Double,
)

/** Re-render hook for car screens (live maneuver/ETA pushes from Dart). */
fun interface CarNavListener {
  fun onCarStateChanged()
}

/**
 * Single source of truth for Android Auto templates.
 *
 * Dart (phone) is the brain: MainActivity forwards MethodChannel payloads here.
 * Car Screens only read. Car actions write back via [postCarCommand], which
 * MainActivity relays to Dart over the EventChannel (FIFO, one per poll).
 *
 * Kept free of Flutter imports so it stays unit-testable on the JVM.
 */
object CarNavState {
  const val MAX_TRIPS = 6
  const val MAX_TITLE_CHARS = 40
  const val MAX_TEXT_CHARS = 120
  const val MAX_SEARCH_RESULTS = 5

  /** W2-4 trip progress wire range (integer percent). */
  const val MAX_COMPLETION_PERCENT = 100

  /** Upper bound for the command queue: car taps must never grow it unbounded. */
  const val MAX_QUEUED_COMMANDS = 16

  @Volatile var navigating: Boolean = false
  @Volatile var destinationName: String = ""
  @Volatile var roadName: String = ""
  @Volatile var nextManeuverText: String = ""
  @Volatile var stepDistanceM: Double = 0.0
  @Volatile var distanceM: Double = 0.0
  @Volatile var durationSec: Long = 0L

  /** W2-4 trip progress 0..100 mirrored from the phone guidance bar. */
  @Volatile var completionPercent: Int = 0
  @Volatile var muted: Boolean = false
  @Volatile var tripTitles: List<String> = emptyList()

  // Car search state: the phone resolves Photon and pushes rows back here.
  @Volatile var searchQuery: String = ""
  @Volatile var searchResults: List<CarSearchResult> = emptyList()
  @Volatile var searchFailed: Boolean = false
  @Volatile var searchCompleted: Boolean = false

  @Volatile var lastCarCommand: String = ""
  @Volatile var lastCarCommandArg: String = ""
  @Volatile var lastCarCommandAtMs: Long = 0L

  private val listeners = CopyOnWriteArrayList<CarNavListener>()
  private val commandQueue = ArrayDeque<CarCommandEvent>()
  private var commandSequence: Long = 0L

  /** Registers a screen to re-render on every Dart push (idempotent). */
  fun addListener(listener: CarNavListener) {
    listeners.addIfAbsent(listener)
  }

  fun removeListener(listener: CarNavListener) {
    listeners.remove(listener)
  }

  private fun notifyChanged() {
    listeners.forEach { listener ->
      runCatching { listener.onCarStateChanged() }
    }
  }

  @Synchronized
  fun updateNavigation(
    destination: String,
    maneuverText: String,
    road: String,
    remainingM: Double,
    remainingSec: Long,
    stepM: Double,
    completionPercent: Int = 0,
  ): Boolean {
    if (remainingM < 0 || remainingSec < 0 || stepM < 0) return false
    // W2-4: additive/optional progress; out-of-range values are rejected
    // exactly like the other car-safe constraints (never render garbage).
    if (completionPercent < 0 || completionPercent > MAX_COMPLETION_PERCENT) {
      return false
    }
    val dest = destination.take(MAX_TITLE_CHARS).trim()
    if (dest.isEmpty()) return false
    destinationName = dest
    nextManeuverText = maneuverText.take(MAX_TEXT_CHARS).trim()
    roadName = road.take(MAX_TITLE_CHARS).trim()
    distanceM = remainingM.coerceAtMost(9_999_999.0)
    durationSec = remainingSec.coerceAtMost(99_999L)
    stepDistanceM = stepM.coerceAtMost(9_999_999.0)
    this.completionPercent = completionPercent.coerceIn(0, MAX_COMPLETION_PERCENT)
    navigating = true
    notifyChanged()
    return true
  }

  @Synchronized
  fun clearNavigation() {
    navigating = false
    destinationName = ""
    roadName = ""
    nextManeuverText = ""
    distanceM = 0.0
    durationSec = 0L
    stepDistanceM = 0.0
    completionPercent = 0
    notifyChanged()
  }

  @Synchronized
  fun setTrips(titles: List<String>) {
    tripTitles = titles
      .map { it.trim().take(MAX_TITLE_CHARS) }
      .filter { it.isNotEmpty() }
      .distinct()
      .take(MAX_TRIPS)
    notifyChanged()
  }

  @Synchronized
  fun setMutedState(m: Boolean) {
    muted = m
    notifyChanged()
  }

  /** Marks a car search as in flight (submit): rows clear until Dart answers. */
  @Synchronized
  fun beginSearch(query: String) {
    searchQuery = query.trim().take(80)
    searchResults = emptyList()
    searchFailed = false
    searchCompleted = false
    notifyChanged()
  }

  /** Dart's answer to a car search: car-safe rows + an honest failure flag. */
  @Synchronized
  fun setSearchResults(
    query: String,
    results: List<CarSearchResult>,
    failed: Boolean,
  ) {
    searchQuery = query.trim().take(80)
    searchResults = results.take(MAX_SEARCH_RESULTS)
    searchFailed = failed
    searchCompleted = true
    notifyChanged()
  }

  @Synchronized
  fun clearSearchResults() {
    searchQuery = ""
    searchResults = emptyList()
    searchFailed = false
    searchCompleted = false
    notifyChanged()
  }

  /**
   * Queues a car command for Dart. Also keeps the legacy last-command fields
   * (getState/introspection) in sync. Bounded FIFO: oldest dropped when full.
   */
  @Synchronized
  fun postCarCommand(command: String, arg: String = "") {
    if (command.isBlank()) return
    val at = System.currentTimeMillis()
    val name = command.take(32)
    lastCarCommand = name
    lastCarCommandArg = arg.take(MAX_TEXT_CHARS)
    lastCarCommandAtMs = at
    if (commandQueue.size >= MAX_QUEUED_COMMANDS) commandQueue.removeFirst()
    commandQueue.addLast(
      CarCommandEvent(name, arg.take(MAX_TEXT_CHARS), at, commandSequence++),
    )
  }

  /** Pops exactly one command (FIFO); null when the queue is empty. */
  @Synchronized
  fun pollCarCommand(): CarCommandEvent? = commandQueue.removeFirstOrNull()

  /** Drops stale commands (the Dart EventChannel listener is attaching). */
  @Synchronized
  fun clearCommandQueue() {
    commandQueue.clear()
  }

  @Synchronized
  fun queuedCommandCount(): Int = commandQueue.size

  /**
   * Notification title mirroring the phone guidance banner: the current
   * maneuver instruction, else the destination.
   */
  fun notificationTitle(): String =
    if (!navigating) {
      "Navora navigation"
    } else {
      nextManeuverText.ifBlank {
        "Navigating to " + destinationName.ifBlank { "destination" }
      }
    }

  /**
   * Notification body mirroring the banner fields: road, distance, ETA.
   * Pure (formatting only) so the JVM test can pin it.
   */
  fun notificationText(): String {
    if (!navigating) return "Ready"
    val road = roadName.ifBlank { destinationName.ifBlank { "Destination" } }
    val distance = if (distanceM < 1000.0) {
      Math.round(distanceM).toString() + " m"
    } else {
      String.format(Locale.US, "%.1f km", distanceM / 1000.0)
    }
    val minutes = durationSec / 60
    return road + " · " + distance + " · " + minutes + " min"
  }

  /** Demo fallback so DHU works before the Dart bridge streams live data. */
  @Synchronized
  fun startDemo() {
    updateNavigation(
      destination = "Wagholi, Pune",
      maneuverText = "Head north toward Nagar Road",
      road = "Nagar Road",
      remainingM = 8200.0,
      remainingSec = 720L,
      stepM = 350.0,
    )
    if (tripTitles.isEmpty()) {
      setTrips(listOf("Weekend Convoy", "Bhosari Demo", "Airport Run"))
    }
  }

  /** Keyword mapping from OSRM-style instructions to car Maneuver types. */
  fun maneuverTypeForCar(): Int {
    val t = nextManeuverText.lowercase()
    return when {
      "destination" in t || "arriv" in t -> Maneuver.TYPE_DESTINATION
      "roundabout" in t || "rotary" in t -> Maneuver.TYPE_ROUNDABOUT_ENTER_AND_EXIT_CW
      "u-turn" in t || "u turn" in t -> Maneuver.TYPE_U_TURN_RIGHT
      "sharp right" in t -> Maneuver.TYPE_TURN_SHARP_RIGHT
      "sharp left" in t -> Maneuver.TYPE_TURN_SHARP_LEFT
      "slight right" in t || "keep right" in t -> Maneuver.TYPE_TURN_SLIGHT_RIGHT
      "slight left" in t || "keep left" in t -> Maneuver.TYPE_TURN_SLIGHT_LEFT
      " right" in t -> Maneuver.TYPE_TURN_NORMAL_RIGHT
      " left" in t -> Maneuver.TYPE_TURN_NORMAL_LEFT
      "ramp" in t -> Maneuver.TYPE_ON_RAMP_NORMAL_RIGHT
      "fork" in t -> Maneuver.TYPE_FORK_RIGHT
      "merge" in t -> Maneuver.TYPE_MERGE_LEFT
      "ferry" in t -> Maneuver.TYPE_FERRY_BOAT
      "depart" in t || "head" in t || "start" in t -> Maneuver.TYPE_DEPART
      t.isBlank() -> Maneuver.TYPE_STRAIGHT
      else -> Maneuver.TYPE_STRAIGHT
    }
  }

  /** Value + Distance unit pair for car templates (meters below 1km, else km). */
  fun displayDistance(): Pair<Double, Int> =
    if (distanceM < 1000) distanceM to Distance.UNIT_METERS
    else (distanceM / 1000.0) to Distance.UNIT_KILOMETERS_P1

  fun displayStepDistance(): Pair<Double, Int> =
    if (stepDistanceM < 1000) stepDistanceM to Distance.UNIT_METERS
    else (stepDistanceM / 1000.0) to Distance.UNIT_KILOMETERS_P1
}
