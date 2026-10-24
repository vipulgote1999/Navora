package com.navora.navora.car

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/**
 * W0-2 JVM proof for the native side of the car bridge:
 *
 * - production host policy rejects signature-less / unknown car hosts and the
 *   ALLOW_ALL validator is only reachable through the debug-build override;
 * - the car command queue is FIFO and emits at most one command per poll;
 * - the navigation contract keeps its car-safe limits, the notification
 *   mirrors the phone banner fields, and Photon search rows are sanitized.
 *
 * These are the pure seams NavoraCarAppService / MainActivity wire to, so the
 * policy and queue logic is proven without an Android emulator. No Android
 * context is required (see CarNavStateTest for the template-state contract).
 */
class CarBridgeTest {
  private val gearheadSignature =
    "fdb00c43dbde8b51cb312aa81d3b5fa17713adb94b28f598d77f8eb89daceedf"
  private val gearheadPackage = "com.google.android.projection.gearhead"
  private val allowlist = CarHostPolicy.parseAllowlist(
    listOf("$gearheadSignature, $gearheadPackage"),
  )

  @Before
  fun reset() {
    CarNavState.clearNavigation()
    CarNavState.clearCommandQueue()
    CarNavState.setTrips(emptyList())
    CarNavState.clearSearchResults()
  }

  // --- Host validator policy (Play allowlist, debug override) ---

  @Test
  fun hostPolicy_productionRejectsSignaturelessHost() {
    assertFalse(CarHostPolicy.isHostAllowed(false, "", gearheadPackage, allowlist))
    assertFalse(CarHostPolicy.isHostAllowed(false, null, gearheadPackage, allowlist))
    assertFalse(CarHostPolicy.isHostAllowed(false, "   ", gearheadPackage, allowlist))
  }

  @Test
  fun hostPolicy_productionAcceptsOnlyKnownSignatureAndPackage() {
    assertTrue(
      CarHostPolicy.isHostAllowed(false, gearheadSignature, gearheadPackage, allowlist),
    )
    // Known signature presented under a different package is an impostor.
    assertFalse(
      CarHostPolicy.isHostAllowed(false, gearheadSignature, "com.example.evil", allowlist),
    )
    // Unknown signature with the right package name is rejected too.
    assertFalse(CarHostPolicy.isHostAllowed(false, "deadbeef", gearheadPackage, allowlist))
  }

  @Test
  fun hostPolicy_debugBuildIsTheOnlyAllowAllOverride() {
    assertEquals(
      CarHostPolicy.Mode.ALLOW_ALL,
      CarHostPolicy.modeFor(CarHostPolicy.FLAG_DEBUGGABLE),
    )
    assertEquals(CarHostPolicy.Mode.ALLOWLIST, CarHostPolicy.modeFor(0))
    assertTrue("debug override must let the DHU attach",
      CarHostPolicy.isHostAllowed(true, "", "", allowlist))
  }

  @Test
  fun hostPolicy_parsesAllowlistResourceEntries() {
    assertEquals(1, allowlist.size)
    assertEquals(gearheadPackage, allowlist.single().packageName)
    assertEquals(gearheadSignature, allowlist.single().signature)
    assertNull(CarHostPolicy.HostIdentity.parse("no-comma"))
    assertNull(CarHostPolicy.HostIdentity.parse(", package"))
    assertNull(CarHostPolicy.HostIdentity.parse("signature, "))
    assertEquals(
      CarHostPolicy.HostIdentity("sig", "pkg"),
      CarHostPolicy.HostIdentity.parse("sig, pkg"),
    )
  }

  // --- Command queue: FIFO, at most one command per poll ---

  @Test
  fun commandQueue_emitsOneCommandPerPollInFifoOrder() {
    CarNavState.postCarCommand(CarBridge.CMD_SELECT_TRIP, "trip-1")
    CarNavState.postCarCommand(CarBridge.CMD_SEARCH, "MG Road")
    CarNavState.postCarCommand(CarBridge.CMD_END_NAVIGATION)

    val first = CarNavState.pollCarCommand()
    assertEquals(CarBridge.CMD_SELECT_TRIP, first?.command)
    assertEquals("trip-1", first?.arg)
    // One command per poll: a single poll must not drain the queue.
    assertEquals(2, CarNavState.queuedCommandCount())

    val second = CarNavState.pollCarCommand()
    assertEquals(CarBridge.CMD_SEARCH, second?.command)
    assertEquals("MG Road", second?.arg)

    val third = CarNavState.pollCarCommand()
    assertEquals(CarBridge.CMD_END_NAVIGATION, third?.command)
    assertNull(CarNavState.pollCarCommand())
    assertEquals(0, CarNavState.queuedCommandCount())
  }

  @Test
  fun commandQueue_isBoundedDroppingOldest() {
    repeat(CarNavState.MAX_QUEUED_COMMANDS + 2) { index ->
      CarNavState.postCarCommand(CarBridge.CMD_TOGGLE_MUTE, "arg-$index")
    }
    assertEquals(CarNavState.MAX_QUEUED_COMMANDS, CarNavState.queuedCommandCount())
    // The two oldest were dropped: the first surviving poll is arg-2.
    assertEquals("arg-2", CarNavState.pollCarCommand()?.arg)
  }

  @Test
  fun commandQueue_blankCommandsAreIgnored() {
    CarNavState.postCarCommand("  ")
    assertEquals(0, CarNavState.queuedCommandCount())
  }

  // --- Notification mirrors the banner ---

  @Test
  fun notification_mirrorsManeuverRoadAndDistance() {
    CarNavState.updateNavigation(
      destination = "Wagholi, Pune",
      maneuverText = "Turn right onto MG Road",
      road = "MG Road",
      remainingM = 8200.0,
      remainingSec = 720L,
      stepM = 350.0,
    )
    assertEquals("Turn right onto MG Road", CarNavState.notificationTitle())
    val text = CarNavState.notificationText()
    assertTrue(text, text.contains("MG Road"))
    assertTrue(text, text.contains("8.2 km"))
    assertTrue(text, text.contains("12 min"))

    CarNavState.clearNavigation()
    assertEquals("Navora navigation", CarNavState.notificationTitle())
    assertEquals("Ready", CarNavState.notificationText())
  }

  @Test
  fun notification_subKilometreUsesMetres() {
    CarNavState.updateNavigation("Alandi", "", "", 850.0, 120L, 30.0)
    val text = CarNavState.notificationText()
    assertTrue(text, text.contains("850 m"))
    assertEquals("Navigating to Alandi", CarNavState.notificationTitle())
  }

  // --- Search rows resolved on the phone ---

  @Test
  fun searchResults_sanitizeAndCap() {
    val raw = (1..8).map {
      mapOf(
        CarBridge.KEY_SEARCH_TITLE to "Place $it",
        CarBridge.KEY_SEARCH_SUBTITLE to "Street $it, Pune",
        CarBridge.KEY_SEARCH_LAT to 18.5 + it / 100.0,
        CarBridge.KEY_SEARCH_LNG to 73.9,
      )
    }
    val results = CarBridge.sanitizeSearchResults(raw)
    assertEquals(CarNavState.MAX_SEARCH_RESULTS, results.size)
    assertEquals("Place 1", results.first().title)

    // Invalid rows are dropped instead of rendered half-built.
    assertNull(
      CarBridge.parseSearchResult(
        mapOf(
          CarBridge.KEY_SEARCH_TITLE to " ",
          CarBridge.KEY_SEARCH_LAT to 18.5,
          CarBridge.KEY_SEARCH_LNG to 73.9,
        ),
      ),
    )
    assertNull(
      CarBridge.parseSearchResult(
        mapOf(
          CarBridge.KEY_SEARCH_TITLE to "Out of range",
          CarBridge.KEY_SEARCH_LAT to 200.0,
          CarBridge.KEY_SEARCH_LNG to 73.9,
        ),
      ),
    )
    assertNull(
      CarBridge.parseSearchResult(mapOf(CarBridge.KEY_SEARCH_TITLE to "No coords")),
    )
    assertNull(CarBridge.parseSearchResult("not a row"))

    val truncated = CarBridge.parseSearchResult(
      mapOf(
        CarBridge.KEY_SEARCH_TITLE to "A".repeat(120),
        CarBridge.KEY_SEARCH_SUBTITLE to "B".repeat(400),
        CarBridge.KEY_SEARCH_LAT to 18.5,
        CarBridge.KEY_SEARCH_LNG to 73.9,
      ),
    )
    assertNotNull(truncated)
    assertEquals(CarNavState.MAX_TITLE_CHARS, truncated!!.title.length)
    assertEquals(CarNavState.MAX_TEXT_CHARS, truncated.subtitle.length)
  }

  @Test
  fun searchState_marksInFlightThenCompleted() {
    CarNavState.beginSearch("MG Road")
    assertEquals("MG Road", CarNavState.searchQuery)
    assertFalse(CarNavState.searchCompleted)

    CarNavState.setSearchResults(
      query = "MG Road",
      results = listOf(CarSearchResult("MG Road", "Pune", 18.5, 73.8)),
      failed = false,
    )
    assertTrue(CarNavState.searchCompleted)
    assertFalse(CarNavState.searchFailed)
    assertEquals(1, CarNavState.searchResults.size)

    CarNavState.setSearchResults(query = "Nowhere", results = emptyList(), failed = true)
    assertTrue(CarNavState.searchFailed)
    assertTrue(CarNavState.searchResults.isEmpty())
  }

  // --- Live screen refresh hook ---

  @Test
  fun listeners_areNotifiedOnNavigationPushAndClear() {
    var notifications = 0
    val listener = CarNavListener { notifications++ }
    CarNavState.addListener(listener)
    try {
      CarNavState.updateNavigation("D", "go", "", 10.0, 5L, 1.0)
      assertTrue(notifications >= 1)
      val beforeClear = notifications
      CarNavState.clearNavigation()
      assertTrue(notifications > beforeClear)
    } finally {
      CarNavState.removeListener(listener)
    }
    val afterRemove = notifications
    CarNavState.updateNavigation("D", "go", "", 10.0, 5L, 1.0)
    assertEquals(afterRemove, notifications)
  }
}
