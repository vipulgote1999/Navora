package com.navora.navora

import android.content.Intent
import android.os.Handler
import android.view.Surface
import android.os.Looper
import com.navora.navora.car.CarBridge
import com.navora.navora.car.CarNavState
import com.navora.navora.service.NavoraNavigationService
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/**
 * Phone Activity + Dart<->Auto bridge.
 *
 * Dart (source of truth) pushes navigation/trips/search here; we mirror into
 * [CarNavState] for the car host and drive the navigation foreground service.
 * Car actions flow back to Dart over the EventChannel: FIFO queue polled at
 * [COMMAND_POLL_INTERVAL_MS], at most one command per poll so a burst of car
 * taps is delivered in order instead of overwriting the previous one.
 */
class MainActivity : FlutterActivity() {
  private var commandSink: EventChannel.EventSink? = null
  private val commandHandler = Handler(Looper.getMainLooper())

  private val commandPoll = object : Runnable {
    override fun run() {
      val sink = commandSink
      if (sink != null) {
        // Exactly one command per poll keeps ordering deterministic.
        val command = CarNavState.pollCarCommand()
        if (command != null) {
          sink.success(
            mapOf(
              CarBridge.KEY_COMMAND to command.command,
              CarBridge.KEY_ARG to command.arg,
              CarBridge.KEY_AT_MS to command.atMs,
            ),
          )
        }
      }
      commandHandler.postDelayed(this, COMMAND_POLL_INTERVAL_MS)
    }
  }

  override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)

    // W3 sensor parity: display rotation for the compass azimuth correction
    // (device-frame heading -> screen-frame heading, OM/OsmAnd parity).
    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, DISPLAY_CHANNEL)
      .setMethodCallHandler { call, result ->
        when (call.method) {
          "getRotation" -> result.success(displayRotationQuarterTurns())
          else -> result.notImplemented()
        }
      }

    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CarBridge.METHOD_CHANNEL)
      .setMethodCallHandler { call, result ->
        when (call.method) {
          CarBridge.METHOD_UPDATE_NAVIGATION -> {
            @Suppress("UNCHECKED_CAST")
            val args = call.arguments as? Map<*, *>
            if (!CarBridge.isValidNavigationPayload(args)) {
              result.error("BAD_ARGS", "invalid navigation payload", null)
              return@setMethodCallHandler
            }
            val dest = (args!![CarBridge.KEY_DESTINATION] as? String) ?: ""
            val maneuver = (args[CarBridge.KEY_MANEUVER_TEXT] as? String) ?: ""
            val road = (args[CarBridge.KEY_ROAD] as? String) ?: ""
            val dist = (args[CarBridge.KEY_DISTANCE_M] as? Number)?.toDouble() ?: 0.0
            val dur = (args[CarBridge.KEY_DURATION_S] as? Number)?.toLong() ?: 0L
            val step = (args[CarBridge.KEY_STEP_M] as? Number)?.toDouble() ?: 0.0
            // W2-4 trip progress (optional; absent means 0).
            val completion =
              (args[CarBridge.KEY_COMPLETION_PERCENT] as? Number)?.toInt() ?: 0
            val ok = CarNavState.updateNavigation(
              dest, maneuver, road, dist, dur, step, completion,
            )
            if (ok) {
              // Refresh the ongoing notification with the new banner fields.
              startNavigationService()
              result.success(true)
            } else {
              result.error("REJECTED", "payload failed car constraints", null)
            }
          }
          CarBridge.METHOD_CLEAR_NAVIGATION -> {
            CarNavState.clearNavigation()
            stopNavigationService()
            result.success(true)
          }
          CarBridge.METHOD_UPDATE_TRIPS -> {
            @Suppress("UNCHECKED_CAST")
            val args = call.arguments as? Map<*, *>
            @Suppress("UNCHECKED_CAST")
            val raw = args?.get(CarBridge.KEY_TITLES) as? List<*>
            CarNavState.setTrips(CarBridge.sanitizeTitles(raw))
            result.success(true)
          }
          CarBridge.METHOD_UPDATE_SEARCH_RESULTS -> {
            @Suppress("UNCHECKED_CAST")
            val args = call.arguments as? Map<*, *>
            val query = (args?.get(CarBridge.KEY_QUERY) as? String) ?: ""
            @Suppress("UNCHECKED_CAST")
            val raw = args?.get(CarBridge.KEY_RESULTS) as? List<*>
            val failed = (args?.get(CarBridge.KEY_FAILED) as? Boolean) ?: false
            CarNavState.setSearchResults(
              query = query,
              results = CarBridge.sanitizeSearchResults(raw),
              failed = failed,
            )
            result.success(true)
          }
          CarBridge.METHOD_START_NAVIGATION_SERVICE -> {
            startNavigationService()
            result.success(true)
          }
          CarBridge.METHOD_STOP_NAVIGATION_SERVICE -> {
            stopNavigationService()
            result.success(true)
          }
          CarBridge.METHOD_GET_STATE -> {
            result.success(
              mapOf(
                "navigating" to CarNavState.navigating,
                CarBridge.KEY_DESTINATION to CarNavState.destinationName,
                CarBridge.KEY_MANEUVER_TEXT to CarNavState.nextManeuverText,
                CarBridge.KEY_ROAD to CarNavState.roadName,
                CarBridge.KEY_DISTANCE_M to CarNavState.distanceM,
                CarBridge.KEY_DURATION_S to CarNavState.durationSec,
                CarBridge.KEY_STEP_M to CarNavState.stepDistanceM,
                CarBridge.KEY_COMPLETION_PERCENT to CarNavState.completionPercent,
                CarBridge.KEY_TITLES to CarNavState.tripTitles,
                "muted" to CarNavState.muted,
                "lastCommand" to CarNavState.lastCarCommand,
                "lastCommandArg" to CarNavState.lastCarCommandArg,
              ),
            )
          }
          else -> result.notImplemented()
        }
      }

    EventChannel(flutterEngine.dartExecutor.binaryMessenger, CarBridge.EVENT_CHANNEL)
      .setStreamHandler(object : EventChannel.StreamHandler {
        override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
          commandSink = events
          // Drop commands posted before Dart attached: they were aimed at a
          // session that never saw them, and replaying a stale End would be
          // worse than dropping it.
          CarNavState.clearCommandQueue()
          commandHandler.post(commandPoll)
        }

        override fun onCancel(arguments: Any?) {
          commandSink = null
          commandHandler.removeCallbacks(commandPoll)
        }
      })
  }

  /**
   * Display rotation in quarter turns (0=0°, 1=90°, 2=180°, 3=270°) for the
   * sensor compass correction. Deprecated getDefaultDisplay is the only API
   * that works across minSdk 24 without a window-insets callback.
   */
  @Suppress("DEPRECATION")
  private fun displayRotationQuarterTurns(): Int =
    when (windowManager.defaultDisplay.rotation) {
      Surface.ROTATION_90 -> 1
      Surface.ROTATION_180 -> 2
      Surface.ROTATION_270 -> 3
      else -> 0
    }

  private fun startNavigationService() {
    runCatching {
      startService(
        Intent(this, NavoraNavigationService::class.java).apply {
          action = NavoraNavigationService.ACTION_START
        },
      )
    }
  }

  private fun stopNavigationService() {
    runCatching {
      startService(
        Intent(this, NavoraNavigationService::class.java).apply {
          action = NavoraNavigationService.ACTION_STOP
        },
      )
    }
  }

  override fun onDestroy() {
    commandHandler.removeCallbacks(commandPoll)
    commandSink = null
    super.onDestroy()
  }

  companion object {
    /** How often a queued car command is handed to Dart (one per poll). */
    const val COMMAND_POLL_INTERVAL_MS = 1000L

    /** Display-rotation channel for the compass correction. */
    const val DISPLAY_CHANNEL = "navora/display"
  }
}
