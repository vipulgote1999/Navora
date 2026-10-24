# Navora × Organic Maps — Phased TDD Implementation Plan

- **Task:** `task-3` · **Owner:** `parity-architect` · **Date:** 2026-10-24 · **Branch:** `feat/navora-organicmaps-parity`
- **Companion matrix:** [03-parity-matrix.md](03-parity-matrix.md) — every task card cites the matrix row ids it closes or decides.
- **Task index for assignment:** `.rea/work/parity/plan.md` (id, wave, files, depends_on).
- **Baseline gate:** `flutter analyze` clean + 273 tests green (audit §0). Every task adds tests; none may reduce the gate.

## 1. Non-negotiable constraints

1. Zero cost / keyless only: every network dependency is a free, keyless OSM-ecosystem service (OpenFreeMap, OSRM demo/FOSSGIS, Valhalla, Photon, Nominatim, Overpass, Wikimedia REST, OSM web links) or on-device (TTS, GPS, local storage). No paid API, no keyed provider, no new account system.
2. No fabricated data: tolls stay null, traffic stays a state flag, speed limits only when an OSM maxspeed tag is actually returned, opening hours only when the tag parses. Empty states are labelled, never invented.
3. Graceful degradation: every fetch failure degrades to empty or cached state plus a retry affordance; offline is marked honestly; no throw reaches the widget tree.
4. Accessibility: 48 dp minimum tap targets, explicit Semantics labels on every new control, text scaling safe to 2x.
5. TDD: the failing test is committed first in each task; flutter analyze clean and the full suite green at every task end.
6. No regression of Navora differentiators: convoy/trip/Auto/demo tests stay green; regression risks 1-14 from the audit section 6 are named per task.
7. Source of truth: docs/parity/03-parity-matrix.md row ids are cited in task cards; a row moves to done only when its test exists and passes.
8. Convoy scope discipline: Navora's group features are demo/scaffolding today (audit 1.2). Parity integration uses the existing TripRepository/providers or stays UI-level; NO task may assume a live Firebase convoy backend, and no parity feature may block on backend work.

## 2. Wave overview

| Wave | Theme | Tasks | Exit gate |
|---|---|---|---|
| W0 | Wave 0 - defects and hygiene in existing differentiators | `W0-1`, `W0-4`, `W0-2` | baseline 273 tests stay green plus new tests; no new dependency except none; docs no longer contradict code |
| W1 | Wave 1 - P0 table stakes | `W1-5`, `W1-2`, `W1-4`, `W1-1`, `W1-3` | all P0 matrix rows closed or documented; 273+new tests green; analyze clean |
| W2 | Wave 2 - P1 depth | `W2-1`, `W2-2`, `W2-3`, `W2-4` | all P1 planned rows closed; analyze clean; text-scale tests on every new surface |
| W3 | Wave 3 - P2 and explicit deltas | `W3-1` | every P2 row either has a scoped follow-up or an explicit documented delta with rationale |

## 3. Execution order and parallel groups

Tasks are ordered by dependency, not by importance. A task may start only when every task in its **Depends on** field is merged. Files owned per task are listed in each card; two tasks in the same parallel group must not touch the same file.

| Order | Parallel group | Tasks | Why |
|---|---|---|---|
| 1 | A | `W0-1`, `W0-4` | Disjoint scopes: navigation internals vs trips UI. Both fix defects in existing differentiators. |
| 2 | B | `W0-2` | Needs `W0-1` (map shell/nav state) and `W0-4` (trip sheet) merged first. |
| 3 | C | `W1-2`, `W1-4`, `W1-5` | Disjoint files: search/places, voice, deep-link/offline. |
| 4 | D | `W1-1` | Place sheet consumes the search taxonomy (`W1-2`); owns its own files. |
| 5 | E | `W1-3` | Needs the place-sheet save hook (`W1-1`) and trip scope (`W0-4`). |
| 6 | F | `W2-1`, `W2-2` | Disjoint: tracks feature vs settings/appearance. |
| 7 | G | `W2-3`, `W2-4` | Both need the settings screen (`W2-2`); `W2-4` also needs `W1-1` + `W1-5`. |
| 8 | H | `W3-1` | Decision/delta sweep after all code waves. |

## 4. Task cards

### W0-1 — Navigation correctness, route framing, and dead-stack removal

| Field | Value |
|---|---|
| Wave | W0 (defect + hygiene) |
| Depends on | none |
| Parity rows closed/decided | `ROUTE-007` `MAP-008` `CHROME-007` `ROUTE-008` `ROUTE-011` `aa.store_gate` |
| Test files (proof) | `test/navigation/mode_eta_test.dart`<br>`test/home/camera_fit_test.dart`<br>`test/home/convoy_map_test.dart (modify)` |
| Parallel safety | Owns lib/features/navigation/**, lib/features/home/map/camera_fit.dart, convoy_map.dart, map_fabs.dart, map_shell.dart, nav_banner.dart, pubspec.yaml, root docs. Runs in parallel with W0-4 (disjoint: W0-4 owns trips UI + home_screen + trip_drawer). W0-2 starts only after W0-1 and W0-4 finish. |

**Goal.** Fix the three user-visible defects in the existing navigation feel (mode-blind Drive ETA, route never framed, magic recenter inset), then delete the dead legacy routing/banner stack and unused map dependency so later parity surfaces cannot accidentally revive them.

**Files to create**

- `lib/features/home/map/camera_fit.dart`
- `lib/features/navigation/valhalla_models.dart`
- `test/navigation/valhalla_parser_test.dart`
- `test/navigation/mode_eta_test.dart`
- `test/home/camera_fit_test.dart`

**Files to modify**

- `lib/features/navigation/route_providers.dart`
- `lib/features/navigation/routing_repository.dart`
- `lib/features/home/providers/map_ui_providers.dart`
- `lib/features/home/widgets/convoy_map.dart`
- `lib/features/home/widgets/map_fabs.dart`
- `lib/features/home/map_shell.dart`
- `lib/features/home/widgets/nav_banner.dart`
- `pubspec.yaml`
- `test/navigation/route_providers_test.dart`
- `test/home/convoy_map_test.dart`
- `.env.example`
- `README.md`
- `docs/ANDROID_AUTO.md`

**New interfaces / providers**

- camera_fit.dart: LatLngBounds? fitBoundsFor(List<LatLng> points, {required Size viewport, required EdgeInsets padding}) plus double recenterBottomInset(double sheetPeekFraction, double viewportHeight) - pure, unit-testable.
- route_providers.dart: modeEtasProvider returns Map<RouteMode, RouteEta> where drive/bike/foot come from independent requests; routesProvider remains the single source for map + guidance.
- Delete: activeRouteProvider, routeLoadingProvider, routeErrorProvider, fetchRoute(Ref), legacy NavBanner widget, _RouteErrorLine and the _fetchValhalla orchestration. RETAIN and retest parseValhallaRoute + decodePolyline(precision:6) in a new lib/features/navigation/valhalla_models.dart, because W2-3 revives Valhalla for the avoid-option path (OSRM cannot express exclude).

**Dependencies (pub)**

| Package | Version | Why it is allowed |
|---|---|---|
| remove flutter_map ^6.1.0 | - | unused; MapLibre is the only map stack (prevents a second illegal map widget) |
| remove latlong2 if no remaining import | - | only used by flutter_map |
| keep go_router ^18.0.2 | 18.0.2 | adopted by W1-5 for deep-link route table; do not remove |
| keep qr_flutter ^4.1.0 | 4.1.0 | adopted by W0-4 for the join QR code |
| keep url_launcher ^6.3.3 | 6.3.3 | used by W1-1 place links |

**TDD steps (failing tests first)**

1. `test/navigation/mode_eta_test.dart` — write these assertions and see them fail:
   - with a fake RoutingRepository returning drive=10 min, bike=20 min, foot=60 min, and routeModeController set to bike, modeEtasProvider[RouteMode.drive] is 10 min (not bike's 20)
   - routesProvider carries the bike route (not the drive route) while bike is active
   - switching the mode to drive emits a drive ETA without refetching an already cached mode request
   - unknown modes never throw and emit an empty map
2. `test/home/camera_fit_test.dart` — write these assertions and see them fail:
   - fitBoundsFor(route points in two clusters, viewport 400x800, padding EdgeInsets.fromLTRB(24,120,24,360)) returns a LatLngBounds containing every point
   - fitBoundsFor([]) returns null; fitBoundsFor([one point]) returns a non-degenerate bounds around it
   - recenterBottomInset(0.32, 800) is between 48 and 400 and increases with the sheet fraction (no magic 384)
   - fitBoundsFor honours the padding: the south-west/north-east corners are not equal to the raw data extremes when padding > 0
3. `test/home/convoy_map_test.dart (modify)` — write these assertions and see them fail:
   - after a route load on the placeholder canvas the fit request is recorded once with all route points
   - changing the style does not re-fit; changing the route does
   - deleted legacy widgets/providers are no longer referenced (no activeRouteProvider, no legacy NavBanner)

**Implementation steps**

1. Write the failing tests above; keep them focused on pure math plus provider state.
2. Implement camera_fit.dart (bounds, padding, inset math) and wire it into convoy_map after routesProvider emits a non-empty route; debounce per route signature.
3. Fix modeEtasProvider: drive ETA always comes from an independent drive request; routesProvider follows the selected RouteMode; selectedRouteIndex is clamped on every emission.
4. Remove the dead legacy stack end to end and update/delete tests that referenced it; remove flutter_map (and latlong2 if unused) from pubspec.
5. Replace the 384 recenter offset with recenterBottomInset(...) in map_shell.dart.
6. Hygiene: rewrite README, remove GOOGLE_MAPS_KEY_* placeholders and stale MOCK_DIRECTIONS/CAR_ENABLED text from .env.example, and add the F-Droid/Play Android Auto distribution note to docs/ANDROID_AUTO.md.

**Verify**

- `flutter analyze`
- `flutter test`

**Accessibility**

- No new controls; keep existing semantics on FABs. The fit change must not move the bottom sheet over tap targets.

**Regression guards (audit §6)**

- 1 route-index desync: clamp selectedRouteIndex whenever routes change
- 4 two ETA implementations: reuse route_models formatters, never add new duration math
- 7 per-frame rebuild cost: fit only on route signature change, not every position tick
- 9 exit choke point: do not change exitNavigation semantics while deleting legacy code
- 10 no fabricated data: no toll/traffic changes here

**Acceptance checks**

- Mode tabs show independent Drive/Bike/Walk ETAs (regression test proves the old bug is fixed).
- Loading a route frames the whole route; panning away and tapping recenter returns to a correctly offset camera.
- grep proves activeRouteProvider/legacy NavBanner/Valhalla deck are gone; no unused flutter_map import remains.
- flutter analyze clean, full test suite green including the 273 baseline tests.

### W0-4 — Make group trips reachable: create/join screens, join preview, saved-trips list, QR

| Field | Value |
|---|---|
| Wave | W0 (defect in differentiator) |
| Depends on | none |
| Parity rows closed/decided | `TRIP-002` `TRIP-003` `TRIP-016` `TRIP-005` `TRIP-008` `IMP-007` |
| Test files (proof) | `test/trips/create_trip_flow_test.dart`<br>`test/trips/join_trip_flow_test.dart`<br>`test/trips/saved_trips_screen_test.dart` |
| Parallel safety | Owns lib/features/trips/ui/**, lib/features/home/home_screen.dart, trip_drawer.dart, trip_providers/data as needed, shared TripRepository interface. Parallel with W0-1. W0-2 waits for both. |

**Goal.** Turn the three unreachable convoy flows into shipped UI: create a trip, join by code (with preview/leave/privacy), list saved trips. This is a defect in Navora's own differentiator, not OM parity, and it unlocks the trip-scoped bookmark work.

**Files to create**

- `lib/features/trips/ui/create_trip_screen.dart`
- `lib/features/trips/ui/join_trip_screen.dart`
- `lib/features/trips/ui/saved_trips_screen.dart`
- `lib/features/trips/ui/trip_share_card.dart`
- `test/trips/create_trip_flow_test.dart`
- `test/trips/join_trip_flow_test.dart`
- `test/trips/saved_trips_screen_test.dart`

**Files to modify**

- `lib/features/home/home_screen.dart`
- `lib/features/home/widgets/trip_drawer.dart`
- `lib/features/home/providers/map_ui_providers.dart`
- `lib/shared/repositories/trip_repository.dart`
- `lib/features/trips/data/mock_trip_datasource.dart`
- `test/home/vibe_drawer_test.dart`
- `test/home/saved_trips_test.dart`

**New interfaces / providers**

- TripRepository gains Future<void> leaveTrip(String tripId) and Future<Trip?> findTripByCode(String code) (mock implementation; Firebase-ready).
- CreateTripScreen writes through tripRepositoryProvider.createTrip and pops with the new trip id.
- JoinTripScreen validates TRIP-XXXX, shows a join preview (host, destination, capacity), then joins or shows a typed error.
- SavedTripsScreen lists savedTripIdsProvider titles with remove + open actions; TripShareCard renders the code + navora://join/<code> + QR (qr_flutter).

**Dependencies (pub)**

_None. Free/keyless only; existing dependencies reused._

**TDD steps (failing tests first)**

1. `test/trips/create_trip_flow_test.dart` — write these assertions and see them fail:
   - tapping Create trip opens the form, submitting a name + destination creates a trip and navigates to it
   - empty name is rejected with a validation message and no repository call
   - capacity defaults to 5 and the creator appears as host member
   - a repository failure surfaces an inline retry, never an unhandled exception
2. `test/trips/join_trip_flow_test.dart` — write these assertions and see them fail:
   - invalid code TRIP-123 shows the format error without calling joinTrip
   - unknown code shows a not-found state; full trip shows a capacity error
   - valid code shows the join preview then joins; code text is normalised to uppercase
   - after joining, the trip appears in watchTrips
3. `test/trips/saved_trips_screen_test.dart` — write these assertions and see them fail:
   - saved trip ids render as cards ordered by saved time with 48 dp remove/open targets and semantics labels
   - removing a saved trip updates the list and persists
   - shared join text contains navora://join/<CODE> and a QR payload equal to the code

**Implementation steps**

1. Write the failing tests; use fake repositories and the existing mock datasource.
2. Add leaveTrip/findTripByCode to the interface and mock implementation with tests.
3. Build the three screens; replace both placeholder screens in home_screen.dart.
4. Add join preview + leave + privacy pause to the trip detail drawer.
5. Add TripShareCard (share_plus + qr_flutter) to the vibe/drawer share action.
6. Keep all writes behind TripRepository so the Firebase swap stays a one-file change.

**Verify**

- `flutter analyze`
- `flutter test`

**Accessibility**

- 48 dp on every row action; Semantics labels on QR/share buttons; form fields have labels and error text; join-code field uses numeric-friendly keyboard.

**Regression guards (audit §6)**

- 9 exit choke point: joining/leaving must not touch navigation state
- 13 tracking discipline: do not start a second position listener for trip screens
- 12 Auto contract mirror: trip list changes must keep the car 6-row cap and titles short

**Acceptance checks**

- A new user can create, share and re-open a trip from the UI; a second user can join by code (mock backend).
- Join preview, leave and privacy pause exist and are tested.
- No placeholder screens remain for create/join.
- Full suite green.

### W0-2 — Wire the Android Auto bridge and navigation foreground service for real

| Field | Value |
|---|---|
| Wave | W0 (defect in differentiator) |
| Depends on | `W0-1`, `W0-4` |
| Parity rows closed/decided | `AUTO-006` `TEST-003` `nav.foreground_service` `TRACK-007` `IMP-008` `nav.lanes` `aa.screens` `aa.nav_templates` `aa.permissions_flow` |
| Test files (proof) | `test/car/car_sync_test.dart`<br>`test/car/car_command_dispatch_test.dart`<br>`android/.../CarBridgeTest.kt` |
| Parallel safety | Starts after W0-1 and W0-4 (it owns app.dart, map_shell.dart and trip_vibe_sheet.dart, which those tasks edit). No other task may run in wave 0 at that point. |

**Goal.** Connect the existing native car face to real app state: instantiate CarChannel in production, push navigation/trip snapshots, listen to the EventChannel car commands, and start the navigation foreground service while guiding. Also replace the ALLOW_ALL car host validator with the known-host policy.

**Files to create**

- `lib/features/car/car_sync_controller.dart`
- `lib/features/car/car_command_dispatcher.dart`
- `test/car/car_sync_test.dart`
- `test/car/car_command_dispatch_test.dart`
- `android/app/src/test/java/com/navora/navora/car/CarBridgeTest.kt`

**Files to modify**

- `lib/features/car/car_channel.dart`
- `lib/app.dart`
- `lib/features/home/map_shell.dart`
- `lib/features/home/widgets/trip_vibe_sheet.dart`
- `lib/features/navigation/route_providers.dart`
- `android/app/src/main/kotlin/com/navora/navora/MainActivity.kt`
- `android/app/src/main/kotlin/com/navora/navora/car/NavoraCarAppService.kt`
- `android/app/src/main/kotlin/com/navora/navora/car/screens/NavoraSearchScreen.kt`
- `android/app/src/main/kotlin/com/navora/navora/service/NavoraNavigationService.kt`
- `test/car/car_channel_contract_test.dart`

**New interfaces / providers**

- CarSyncController watches navigatingProvider + routesProvider + myPositionProvider and calls CarChannel.updateNavigation on a throttled cadence (>= 2 s, distance delta >= 20 m or step change); clears on exitNavigation.
- CarCommandDispatcher maps navora/car/commands {selectTrip, search, startDemo, endNavigation, toggleMute} to providers; unknown commands are ignored and counted in telemetry.
- CarChannel is instantiated once from app.dart (ProviderScope override not needed); missing host/plugin returns false and never throws.
- NavoraNavigationService is started/stopped from the same controller; notification fields mirror the banner (maneuver, road, distance).

**Dependencies (pub)**

_None. Free/keyless only; existing dependencies reused._

**TDD steps (failing tests first)**

1. `test/car/car_sync_test.dart` — write these assertions and see them fail:
   - when navigatingProvider becomes true with a route, exactly one updateNavigation call is made with destination/maneuver/distance keys valid for CarNavigationSnapshot
   - throttle: two provider ticks inside 2 s produce one platform call; a 20 m move or a step change produces another
   - clearing navigation calls clearNavigation and stops the foreground service intent
   - platform exceptions are swallowed and telemetry-logged; UI state is unaffected
2. `test/car/car_command_dispatch_test.dart` — write these assertions and see them fail:
   - selectTrip sets selectedTripIdProvider; endNavigation calls exitNavigation; toggleMute flips mapMutedProvider
   - startDemo triggers the same demo entry path as the sheet button (single source of truth)
   - search command sets searchQuery and opens search focus; unknown command is ignored
3. `android/.../CarBridgeTest.kt` — write these assertions and see them fail:
   - host validator rejects signature-less hosts when config is production
   - command queue emits at most one command per poll and preserves FIFO order

**Implementation steps**

1. Write the Dart tests with a mock MethodChannel/EventChannel; write the JVM test for validator/bridge behaviour.
2. Instantiate CarSyncController from a small host widget in app.dart; publish snapshots through the existing CarChannel + snapshot validation (40/120/6 limits preserved).
3. Listen to EventChannel navora/car/commands via a StreamProvider; dispatch to providers in car_command_dispatcher.dart.
4. Start/stop NavoraNavigationService from the sync controller; fill the notification from the current banner state.
5. Replace ALLOW_ALL_HOSTS_VALIDATOR with the Play allowlist pattern (keep a debug override) and mirror the F-Droid caveat in docs.
6. Feed real Photon results to the car search screen (or an honest empty state with a retry action).

**Verify**

- `flutter analyze`
- `flutter test`
- `./gradlew :app:testDebugUnitTest`

**Accessibility**

- Car templates keep >= 48 dp rows via Car App Library; car command actions must not alter phone touch targets. In-car permission screen uses plain text + action.

**Regression guards (audit §6)**

- 3 navigation-only chrome leaking into explore: car sync only reads; it must not set navigating
- 12 contract mirror: every new key must be added on both sides and pinned by the contract test
- 13 tracking discipline: the foreground service must not create a second position listener; it reports the existing stream
- 9 exit choke point: car End must call exitNavigation
- 8 guidance logic in a widget: do not move reroute/arrival listeners while wiring

**Acceptance checks**

- With a car host (or DHU) the head unit shows live maneuver/ETA from the phone and car buttons act on the app.
- Navigation foreground notification appears while guiding and disappears on exit.
- Host validator no longer ALLOW_ALL; JVM test proves rejection.
- Full suite + JVM tests green.

### W1-5 — Deep links (navora://join, geo:, web) and honest offline state

| Field | Value |
|---|---|
| Wave | W1 (P0) |
| Depends on | `W0-4` |
| Parity rows closed/decided | `dl.geo_scheme` `dl.web_links` `shell.single_activity` `search.empty_state_offline` `share.place` |
| Test files (proof) | `test/core/link_parser_test.dart`<br>`test/home/deep_link_router_test.dart`<br>`test/home/offline_banner_test.dart` |
| Parallel safety | Owns lib/core/links/**, app.dart, AndroidManifest, offline_banner.dart, map_shell.dart. Runs in parallel with W1-2 and W1-4 (disjoint files). W1-1 uses the PlaceLink helper from its own file and does not edit lib/core/links/link_parser.dart. |

**Goal.** Make shared links round-trip and stop silent failures when offline: register intent filters, parse links in pure Dart, route them into join/place/search flows, and add a truthful offline banner that never blanks the UI.

**Files to create**

- `lib/core/links/link_parser.dart`
- `lib/core/links/deep_link_router.dart`
- `lib/features/home/widgets/offline_banner.dart`
- `test/core/link_parser_test.dart`
- `test/home/deep_link_router_test.dart`
- `test/home/offline_banner_test.dart`

**Files to modify**

- `android/app/src/main/AndroidManifest.xml`
- `lib/app.dart`
- `lib/features/home/map_shell.dart`
- `pubspec.yaml`

**New interfaces / providers**

- link_parser.dart: sealed AppLink { JoinLink(code), PlaceLink(lat,lng,name?), RouteLink(origin,dest,waypoints,mode), GeoLink(lat,lng,label?) }, parseAppLink(Uri) -> AppLink? with strict validation and no throwing.
- deep_link_router.dart: routes AppLink into providers/screens (join preview, camera move + place card, route preview); cold-start and warm links both handled.
- offline_banner.dart: watches connectivityProvider; shows 'Offline - showing cached data' plus Retry; hides automatically on reconnect.

**Dependencies (pub)**

| Package | Version | Why it is allowed |
|---|---|---|
| app_links | ^6.4.0 | free, keyless plugin for cold/warm Android deep links (no account) |
| connectivity_plus | ^6.1.0 | free, keyless network-type stream used for the honest offline state |

**TDD steps (failing tests first)**

1. `test/core/link_parser_test.dart` — write these assertions and see them fail:
   - navora://join/TRIP-ABCD parses to JoinLink with normalised uppercase code; bad codes return null
   - geo:18.65,73.94?q=18.65,73.94 parses to GeoLink; malformed geo: returns null
   - https://navora.app/place?lat=..&lng=.. parses to PlaceLink; https://navora.app/route?... parses to RouteLink with max 3 waypoints
   - unknown scheme/host returns null and never throws
2. `test/home/deep_link_router_test.dart` — write these assertions and see them fail:
   - a JoinLink opens the join preview with the code prefilled and fetches the trip
   - a PlaceLink moves the camera and opens the place card
   - a RouteLink populates endpoints/waypoints and triggers one route fetch
   - no duplicate navigation when the same link arrives twice in 1 s
3. `test/home/offline_banner_test.dart` — write these assertions and see them fail:
   - offline state shows the banner with a 48 dp Retry action and Semantics
   - reconnect hides it; repeated failures do not stack banners
   - the map shell still renders the map canvas while offline (no blank screen)

**Implementation steps**

1. Write the failing parser/router/banner tests first (pure Dart + widget tests with fake connectivity).
2. Add app_links + connectivity_plus; implement parser with strict validators.
3. Register intent filters: navora scheme + https navora.app + geo; handle cold start in main/app.
4. Wire router into app.dart/map_shell without a second Navigator; use go_router only if the route table stays testable (decision: yes).
5. Add the offline banner over the map, reusing the style-retry card placement rules.

**Verify**

- `flutter analyze`
- `flutter test`

**Accessibility**

- Banner Retry is >= 48 dp with a Semantics live region; link-driven camera changes do not steal focus; join form is keyboard accessible.

**Regression guards (audit §6)**

- 1/2 route selection: a RouteLink must set endpoints through providers, never local state
- 5 sheet gesture traps: the banner must not add a nested scrollable
- 7 rebuild cost: connectivity changes must not force a style reload
- 13 tracking discipline: offline/online transitions must not restart location

**Acceptance checks**

- adb shell am start -a android.intent.action.VIEW -d 'navora://join/TRIP-ABCD' opens the join preview.
- geo: link opens the place card; https place/route links route correctly.
- Aircraft mode shows the offline banner, keeps cached map, and recovers on reconnect.
- Full suite green.

### W1-2 — Category and viewport search, search history, POI categories

| Field | Value |
|---|---|
| Wave | W1 (P0) |
| Depends on | `W0-1` |
| Parity rows closed/decided | `MAP-015` `POI-004` `search.category_browse` `search.history` `search.viewport_bias` `data.osm_taxonomy` `set.privacy` |
| Test files (proof) | `test/places/category_taxonomy_test.dart`<br>`test/places/category_search_test.dart`<br>`test/home/search_viewport_bias_test.dart`<br>`test/home/search_history_test.dart` |
| Parallel safety | Owns places/**, search_ui files, search history provider, assets/categories/**, pubspec assets registration, map_ui search providers. Runs parallel with W1-5 (different files) and W1-4. W1-1 may run in parallel because it owns place_poi.dart and convoy_map.dart layout; it consumes this taxonomy only by id if needed. |

**Goal.** Reach OM's category-browse and history parity with the probed keyless Photon/Nominatim path: an authored category taxonomy asset, category chips that actually filter POI pins, viewport-aware bias and a persistent recent-searches list.

**Files to create**

- `assets/categories/categories.json`
- `lib/features/home/places/category_taxonomy.dart`
- `lib/features/home/providers/search_history_provider.dart`
- `test/places/category_taxonomy_test.dart`
- `test/places/category_search_test.dart`
- `test/home/search_history_test.dart`
- `test/home/search_viewport_bias_test.dart`

**Files to modify**

- `pubspec.yaml (assets registration)`
- `lib/features/home/places/places_repository.dart`
- `lib/features/home/providers/map_ui_providers.dart`
- `lib/features/home/widgets/maps_search_bar.dart`
- `lib/features/home/widgets/assist_chips.dart`
- `lib/features/home/widgets/convoy_map.dart (read-only consumption through providers; no layout edits)`
- `test/home/maps_search_test.dart`
- `test/home/assist_chips_test.dart (create)`

**New interfaces / providers**

- category_taxonomy.dart: Category {id, label, osmTags (amenity/shop/tourism keys+values), icon, group} loaded from assets/categories/categories.json; ~40 categories grouped like OM's 23 groups, authored from OSM wiki tag conventions (not copied from OM assets).
- PhotonRepository.searchCategory(Category, LatLng bias, double zoom) -> List<PlacePoi>: GET photon.komoot.io/api with q=<category label>, osm_tag=<key:value> (one primary tag per category; up to 2 secondary tags for the top groups), lat/lon, location_bias_scale=0.8, limit=50. PROBED working (HTTP 200, ~0.8 s); q must be non-empty (400 otherwise); results are NOT distance-sorted, so filter to the viewport box and sort by distance client-side; cache by category+3dp viewport.
- searchHistoryProvider: MRU <= 10 {query, lat, lng, at}; clear-all; persists in shared_preferences key navora_search_history.
- Viewport bias: maps_search_bar reads a camera-center provider (fed from the map's onCameraIdle) and passes it to Photon/Nominatim; cache key includes 3dp coords.

**Dependencies (pub)**

_None. Free/keyless only; existing dependencies reused._

**TDD steps (failing tests first)**

1. `test/places/category_taxonomy_test.dart` — write these assertions and see them fail:
   - the asset loads and every category has non-empty OSM tags and a unique id
   - lookup by id is stable; unknown id returns null
   - the asset contains at least the 12 core groups (eat, fuel, parking, shopping, hotel, tourism, atm, bank, transport, health, pharmacy, charging)
2. `test/places/category_search_test.dart` — write these assertions and see them fail:
   - searchCategory builds a Photon URL with a non-empty q, the category osm_tag, lat/lon bias and limit<=50
   - results outside the viewport box are dropped and the remainder is distance-sorted
   - an empty/500 Photon response returns [] and keeps previous pins; no Overpass request is made by default
   - the Overpass fallback is flag-gated and bounded by a <=6 s timeout (documented as unreliable on this host)
3. `test/home/search_viewport_bias_test.dart` — write these assertions and see them fail:
   - after camera idle at (18.5,73.9) z15, Photon is called with lat/lon bias from the camera (not the hardcoded Pune centre)
   - cache key changes when the camera moves > 0.01 deg; identical viewport reuses cache
4. `test/home/search_history_test.dart` — write these assertions and see them fail:
   - a selected suggestion is added to history and persisted; duplicates move to the top
   - history caps at 10; clear-all empties storage; corrupted JSON degrades to empty

**Implementation steps**

1. Author assets/categories/categories.json and register it under flutter assets.
2. Write the failing tests; then implement taxonomy, Photon category query, camera-centre provider, history.
3. Wire category chips (Map assist chips) to the filter provider and re-query POIs; keep the z>=14 gate and 60 cap; sort client-side by distance within the viewport.
4. Add history dropdown section (recent queries) with clear action; keep the 600 ms debounce and stale-token guard.
5. Give POI pins per-kind Material icon/color via the taxonomy icon field (no new sprite assets).

**Verify**

- `flutter analyze`
- `flutter test`

**Accessibility**

- Category chips >= 48 dp with selected semantics; history rows have labels; colour is never the only cue (icon + label).

**Regression guards (audit §6)**

- 1/2 route selection untouched
- 6 annotation lifecycle: new POI icon/layers must resync after style load
- 7 per-frame rebuild cost: category filter changes must be gated, not recomputed per frame
- 13 tracking discipline: viewport bias must read camera state, not start a listener loop

**Acceptance checks**

- Selecting Food/Fuel/Parking actually filters/re-queries pins in the current viewport.
- Typing shows recent searches after the first selection; clear-all works after restart.
- Search near a different city is biased to the visible map.
- Overpass/Nominatim calls stay within fair use (debounce + TTL + UA) and degrade to [].

### W1-4 — Voice guidance (TTS) with mute honoured

| Field | Value |
|---|---|
| Wave | W1 (P0) |
| Depends on | `W0-1` |
| Parity rows closed/decided | `nav.tts_guidance` `data.tts_phrases` `set.voice_screen` |
| Test files (proof) | `test/navigation/voice_announcement_policy_test.dart`<br>`test/navigation/voice_guidance_controller_test.dart` |
| Parallel safety | Owns lib/features/navigation/voice/**, pubspec (flutter_tts), nav_banner.dart, map_fabs.dart, map_shell.dart. Runs parallel with W1-2 and W1-5. |

**Goal.** Turn the parked mute/mic stubs into real turn-by-turn voice guidance using the on-device Android TTS engine (offline-capable, keyless), with a tested announcement policy, mute toggle honoured, and car/Auto notification reuse.

**Files to create**

- `lib/features/navigation/voice/announcement_policy.dart`
- `lib/features/navigation/voice/voice_guidance_controller.dart`
- `lib/features/navigation/voice/voice_guidance_host.dart`
- `test/navigation/voice_announcement_policy_test.dart`
- `test/navigation/voice_guidance_controller_test.dart`

**Files to modify**

- `pubspec.yaml`
- `lib/features/home/map_shell.dart`
- `lib/features/home/widgets/nav_banner.dart`
- `lib/features/home/widgets/map_fabs.dart`
- `lib/features/home/providers/map_ui_providers.dart`

**New interfaces / providers**

- announcement_policy.dart: pure Announcement? nextAnnouncement(previous, current step index, distanceToTurnM, speedMps, muted, lastSpokenAt) with thresholds (e.g. 300/100/30 m scaled by speed) and step-change announcement; returns null when muted or already spoken.
- voice_guidance_controller.dart: wraps flutter_tts (setLanguage, setSpeechRate, speak/flush); exposes Future<bool> isAvailable(); never throws on a device without a TTS engine.
- voice_guidance_host.dart: a headless widget in the map shell stack listening to routes + position; calls controller when policy emits.

**Dependencies (pub)**

| Package | Version | Why it is allowed |
|---|---|---|
| flutter_tts | ^4.2.5 | PROBED latest 4.2.5 (2026-01-05): free OSS, keyless wrapper over the on-device Android TTS engine (offline voices; no network service) |

**TDD steps (failing tests first)**

1. `test/navigation/voice_announcement_policy_test.dart` — write these assertions and see them fail:
   - a step change announces the maneuver immediately
   - approaching a turn announces at the 300 m and 30 m thresholds only once each
   - muted mode returns null for every input
   - the final step never announces 'continue' loops; arrival announces once
   - announcements do not repeat within 4 s
2. `test/navigation/voice_guidance_controller_test.dart` — write these assertions and see them fail:
   - controller calls the TTS adapter with the instruction text and language
   - flush is called before a new maneuver to avoid queue build-up
   - missing TTS engine yields available=false and no throw; the mute toggle stops active speech

**Implementation steps**

1. Write the failing policy/controller tests using a fake TtsAdapter and fake clock.
2. Add flutter_tts; implement the adapter + controller with engine-availability detection.
3. Mount voice_guidance_host in map_shell (inside the existing navigation gate); pass the mute state from mapMutedProvider.
4. Wire the mute button to actually silence/flush and expose Semantics toggled state.
5. Announce street names from the existing instruction text (no phrase packs; local phrasing in Dart).

**Verify**

- `flutter analyze`
- `flutter test`

**Accessibility**

- Mute toggle >= 48 dp with toggled Semantics; announcements are additive, never the only cue (visual banner stays). Respect system TTS language availability honestly.

**Regression guards (audit §6)**

- 3 navigation-only chrome gating: host only announces while navigating
- 7 rebuild cost: policy runs on position updates, must not rebuild map widgets
- 8 guidance logic in widget: keep policy pure and hosted, do not bury in build()
- 10 no fabricated data: announce only what the route says

**Acceptance checks**

- During simulated navigation, the phone speaks maneuver prompts at the expected thresholds; mute silences immediately.
- A device without a TTS engine shows an honest unavailable state, no crash.
- Car/Auto guidance still receives the same maneuver data (no duplicate logic).
- Full suite green.

### W1-1 — Place details sheet, long-press pin, and share place

| Field | Value |
|---|---|
| Wave | W1 (P0) |
| Depends on | `W1-2`, `W1-5` |
| Parity rows closed/decided | `POI-004` `MAP-022` `pp.bottomsheet` `pp.details` `pp.opening_hours` `pp.social_links` `pp.buttons` `search.open_now` `share.place` |
| Test files (proof) | `test/places/place_details_test.dart`<br>`test/places/opening_hours_test.dart`<br>`test/home/long_press_pin_test.dart`<br>`test/core/place_link_test.dart` |
| Parallel safety | Owns place_poi.dart, places_repository.dart detail methods, place_details files, place_link.dart, convoy_map.dart, place-sheet tests. Runs after W1-2 for taxonomy but files are disjoint; W1-3 depends on this task for the Save action. |

**Goal.** Close the biggest P0 gap: tapping a POI/long-pressing the map opens a place sheet with real OSM details (address, opening hours, phone, website, social, category), navigation/bookmark/add-to-trip actions, and a shareable navora place link.

**Files to create**

- `lib/features/home/places/place_details.dart`
- `lib/features/home/places/nominatim_lookup.dart`
- `lib/features/home/places/opening_hours.dart`
- `lib/features/home/widgets/place_details_sheet.dart`
- `lib/core/links/place_link.dart`
- `test/places/place_details_test.dart`
- `test/places/nominatim_lookup_test.dart`
- `test/places/opening_hours_test.dart`
- `test/home/long_press_pin_test.dart`
- `test/core/place_link_test.dart`

**Files to modify**

- `lib/features/home/places/place_poi.dart`
- `lib/features/home/places/places_repository.dart`
- `lib/features/home/widgets/convoy_map.dart`
- `lib/features/home/widgets/trip_vibe_sheet.dart (share util call only; coordinate with W1-3)`
- `lib/features/home/map_shell.dart? no`
- `test/home/place_poi_test.dart`

**New interfaces / providers**

- place_poi.dart: PlacePoi gains optional osmType/osmId, tags map (opening_hours, phone, website, contact:*, cuisine, wheelchair), address, wikipedia/wikidata; parser ignores missing tags.
- nominatim_lookup.dart: fetchPlaceDetails(PlacePoi with osmType/osmId from Photon) -> Future<PlaceDetails?> using https://nominatim.openstreetmap.org/lookup?osm_ids=<N|W><id>&format=jsonv2&extratags=1&addressdetails=1&namedetails=1 (PROBED: HTTP 200, ~1.3 s, 1 req/s policy); on-demand per tap only, cached by osm id; 8 s timeout; null on failure; never throws.
- opening_hours.dart: pure parser for a documented subset (days, ranges, 24/7, off) -> OpeningStatus {openNow, nextChange, weekRows}; unknown syntax -> unknown, never a guess.
- place_details_sheet.dart: DraggableScrollableSheet (reuse vibe-sheet pattern) with rows + action bar [Navigate][Save][Add to trip][Share].
- place_link.dart: buildPlaceLink(PlaceDetails) -> Uri (navora://place/... and OSM fallback).

**Dependencies (pub)**

_None. Free/keyless only; existing dependencies reused._

**TDD steps (failing tests first)**

1. `test/places/place_details_test.dart` — write these assertions and see them fail:
   - fetchPlaceDetails builds a Nominatim /lookup URL with osm_ids, extratags=1, addressdetails=1 and a descriptive UA
   - extratags opening_hours/phone/website/contact:instagram/cuisine/wheelchair map into PlaceDetails; absent tags render nothing
   - a second tap on the same POI inside 10 min reuses the cache (no extra request); only taps trigger lookups, never pin rendering
   - a network failure returns null and the sheet shows an honest 'details unavailable' retry row
2. `test/places/opening_hours_test.dart` — write these assertions and see them fail:
   - 'Mo-Fr 09:00-18:00' computes open/closed at a fixed fake clock and returns nextChange
   - '24/7' is always open; 'Mo-Fr 09:00-18:00; Sa off' honours off
   - unparseable strings return unknown status (never a fabricated open/closed)
   - week rows are ordered Monday-first and stable
3. `test/home/long_press_pin_test.dart` — write these assertions and see them fail:
   - long-press at a coordinate drops a pin and opens the place sheet with a reverse-geocoded label (Nominatim), or an honest 'dropped pin' label if offline
   - tap on an existing POI opens the sheet for that OSM element (no SnackBar only)
   - the sheet closes on map pan and does not leak a marker
4. `test/core/place_link_test.dart` — write these assertions and see them fail:
   - buildPlaceLink encodes lat/lng/name/osm id into navora://place and a stable OSM fallback
   - round-trip parse of the produced link equals the input coordinates (3dp tolerance)

**Implementation steps**

1. Extend the POI model (osmType/osmId already returned by Photon) + Nominatim lookup; write the failing tests first.
2. Implement the opening-hours subset parser with a fixed-clock API.
3. Build PlaceDetailsSheet with sections + 48 dp action bar; wire tap/long-press from convoy_map.
4. Wire actions: Navigate (existing endpoints), Save (bookmark store from W1-3; until then hide behind a feature flag? decision: W1-3 lands after - use a BookmarkSaver interface injected later), Add to trip (trip providers), Share (share_plus + place link).
5. Keep the OSM link fallback for older share targets; never fabricate fields.

**Verify**

- `flutter analyze`
- `flutter test`

**Accessibility**

- Sheet rows readable by TalkBack with heading semantics; every action >= 48 dp; opening status conveyed by text + icon, not colour only; long-press has an equivalent explicit action (search select).

**Regression guards (audit §6)**

- 5 sheet gesture traps: one scrollable only inside the DraggableScrollableSheet
- 6 annotation lifecycle: pin and marker resync after style load
- 7 rebuild cost: sheet opens on tap, not per frame
- 10 no fabricated data: hours/phone/website only from tags; unknown renders nothing
- 1/2 route selection: Navigate writes through existing endpoint providers

**Acceptance checks**

- Tapping any POI pin opens a details sheet with whatever OSM knows and honest blanks otherwise.
- Long-press drops a pin with an address or an honest fallback label.
- Share produces a navora://place link + OSM fallback and survives the round trip.
- Full suite green.

### W1-3 — Bookmarks/favorites screen with trip-scoped collections and saved routes

| Field | Value |
|---|---|
| Wave | W1 (P0) |
| Depends on | `W1-1`, `W0-4` |
| Parity rows closed/decided | `bm.lists` `bm.crud` `bm.colors_icons` `bm.visibility` `bm.sorting` `bm.share` `routing.saved_routes` `IMP-007` `pp.bookmark_edit` |
| Test files (proof) | `test/bookmarks/bookmark_model_test.dart`<br>`test/bookmarks/bookmark_store_test.dart`<br>`test/bookmarks/bookmarks_screen_test.dart`<br>`test/bookmarks/trip_scope_test.dart` |
| Parallel safety | Owns lib/features/bookmarks/**, shared/models/bookmark.dart, trip_drawer.dart, bookmark-related edits to place_details_sheet.dart and trip_vibe_sheet.dart, convoy_map bookmark pins. Starts after W1-1; runs parallel with W2 tasks only if wave 2 has not started. |

**Goal.** Close the bookmarks P0 gap with a local, offline-first store and screen: collections, CRUD, colors/icons, visibility, sorting, saved routes, and a trip-scoped favorites collection as the convoy differentiator.

**Files to create**

- `lib/shared/models/bookmark.dart`
- `lib/features/bookmarks/data/bookmark_store.dart`
- `lib/features/bookmarks/providers/bookmark_providers.dart`
- `lib/features/bookmarks/ui/bookmarks_screen.dart`
- `lib/features/bookmarks/ui/bookmark_edit_sheet.dart`
- `lib/features/bookmarks/ui/saved_routes_section.dart`
- `test/bookmarks/bookmark_model_test.dart`
- `test/bookmarks/bookmark_store_test.dart`
- `test/bookmarks/bookmarks_screen_test.dart`
- `test/bookmarks/trip_scope_test.dart`

**Files to modify**

- `lib/features/home/widgets/trip_drawer.dart`
- `lib/features/home/widgets/place_details_sheet.dart`
- `lib/features/home/widgets/trip_vibe_sheet.dart`
- `lib/features/home/providers/map_ui_providers.dart (delegate savedTripIds or keep)`
- `lib/features/home/widgets/convoy_map.dart (render saved bookmark pins)`
- `test/home/vibe_drawer_test.dart`

**New interfaces / providers**

- Bookmark {id, name, lat, lng, osmType/osmId?, color, icon, collectionId, note, tripId?, createdAt}; SavedRoute {id, name, origin, destination, waypoints, mode, createdAt}.
- BookmarkStore: load/save JSON in shared_preferences (schema versioned), collections CRUD, bookmark CRUD, route CRUD, sort/filter; corrupt data -> empty store + telemetry.
- bookmarkProviders: AsyncNotifier<BookmarkState>; derived bookmarkPinsProvider for the map; tripBookmarksProvider(tripId).
- BookmarksScreen: All / collections / trip tab; sort menu (name, distance, created); share collection as text/GPX placeholder.

**Dependencies (pub)**

_None. Free/keyless only; existing dependencies reused._

**TDD steps (failing tests first)**

1. `test/bookmarks/bookmark_model_test.dart` — write these assertions and see them fail:
   - Bookmark and SavedRoute JSON round-trip incl. null osmId/tripId and schema version
   - unknown fields are ignored; malformed entries are dropped, not thrown
2. `test/bookmarks/bookmark_store_test.dart` — write these assertions and see them fail:
   - add/edit/delete/move persists across a store reload (SharedPreferences mock)
   - collections CRUD maintains stable order; deleting a collection moves or deletes children by explicit choice
   - corrupt JSON loads as empty state and reports a telemetry event once
   - store caps and trims oversized payloads safely
3. `test/bookmarks/bookmarks_screen_test.dart` — write these assertions and see them fail:
   - bookmarks render with name/distance icons, 48 dp row actions, semantics labels
   - sort menu reorders deterministically; empty state has CTA
   - saved route opens the route preview with the stored endpoints/waypoints/mode
   - share action builds the expected text payload
4. `test/bookmarks/trip_scope_test.dart` — write these assertions and see them fail:
   - a bookmark saved from an active trip carries tripId and appears in the trip tab only
   - removing the trip scope keeps the all-bookmarks view intact
   - two trips never leak bookmarks into each other

**Implementation steps**

1. Write the failing model/store tests first (pure Dart with a fake prefs).
2. Implement the versioned JSON store and providers; register a drawer entry to the screen.
3. Add save/edit sheet reachable from the place sheet and route preview; wire map pin rendering through the existing annotation reconciliation.
4. Add saved routes section + open-in-preview action; add trip-scoped collection created from the active trip.
5. Keep 'saved trips' (W0-4) separate from 'bookmarks' but link both in the drawer.

**Verify**

- `flutter analyze`
- `flutter test`

**Accessibility**

- List semantics per row; edit sheet fields labelled; color picker has text labels; every row action >= 48 dp.

**Regression guards (audit §6)**

- 1/2 route selection: opening a saved route uses the same providers + clamp
- 5 sheet traps: edit sheet is a separate modal, not nested in the vibe sheet
- 6 annotation lifecycle: bookmark pins must resync after style load
- 7 rebuild cost: pins rebuilt only on bookmark list change
- 10 honest data: no fabricated opening data on bookmarks

**Acceptance checks**

- Bookmarks can be created from a place sheet and from the map, edited, sorted, shared and deleted; they survive restart.
- Trip-scoped favorites exist and are isolated per trip.
- Saved routes reopen the preview exactly.
- Full suite green.

### W2-1 — Tracks: recording, stats, GPX export/import, and trip memory

| Field | Value |
|---|---|
| Wave | W2 (P1) |
| Depends on | `W1-3`, `W0-4` |
| Parity rows closed/decided | `trk.recording` `trk.stats_elevation` `trk.empty_guard` `bm.import_export` `bm.export_geojson` `bm.share` `dl.file_import` `share.file_provider` `IMP-006` |
| Test files (proof) | `test/tracks/gpx_codec_test.dart`<br>`test/tracks/track_recorder_test.dart`<br>`test/tracks/track_store_test.dart`<br>`test/tracks/tracks_screen_test.dart` |
| Parallel safety | Owns lib/features/tracks/**, pubspec (xml/file_picker), track overlay edits, record chip in map_shell, trip-sheet record toggle. Runs parallel with W2-2, W2-3, W2-4 (disjoint files; coordinate map_shell with W2-2 by keeping edits in separate regions only if both must land in the same wave - prefer W2-2 avoids map_shell). |

**Goal.** Add OM-class track recording and file interop: record the driven route, show distance/time/speed stats, export/import GPX (and GeoJSON), share files, and auto-record per trip (Navora improvement).

**Files to create**

- `lib/features/tracks/data/track_recorder.dart`
- `lib/features/tracks/data/track_store.dart`
- `lib/features/tracks/data/gpx_codec.dart`
- `lib/features/tracks/providers/track_providers.dart`
- `lib/features/tracks/ui/tracks_screen.dart`
- `test/tracks/gpx_codec_test.dart`
- `test/tracks/track_recorder_test.dart`
- `test/tracks/track_store_test.dart`
- `test/tracks/tracks_screen_test.dart`

**Files to modify**

- `pubspec.yaml`
- `lib/features/home/widgets/trip_vibe_sheet.dart (record toggle)`
- `lib/features/home/widgets/convoy_map.dart (track polyline overlay)`
- `lib/features/home/map_shell.dart (record chip)`
- `lib/features/home/places/... no`

**New interfaces / providers**

- TrackRecorder: start/stop/pause, records LatLng+timestamp+speed points from the existing geolocator stream (never a second listener), emits TrackStats {distanceM, durationS, avgSpeed, maxSpeed}; guards empty (<2 points).
- gpx_codec.dart: encodeGpx(track|bookmarks) -> String; decodeGpx(String) -> List<GeoPoint> with tags; pure Dart via package:xml; round-trip stable.
- TrackStore: JSON persistence (versioned) separate from bookmarks, with tripId; TracksScreen list/export/import/delete.
- Trip memory: while a trip is active and recording is enabled, the saved track is tagged with tripId and offered in the trip sheet.

**Dependencies (pub)**

| Package | Version | Why it is allowed |
|---|---|---|
| xml | ^6.5.0 | free MIT XML parser/encoder for GPX and KML |
| file_picker | ^8.1.7 | free, keyless local file picker for GPX import |
| share_plus | (existing 10.0.0) | already used; file share handles FileProvider |

**TDD steps (failing tests first)**

1. `test/tracks/gpx_codec_test.dart` — write these assertions and see them fail:
   - encodeGpx of a 3-point track emits valid trkpt lat/lon/ele/time XML and parses back to equal points
   - decodeGpx tolerates missing ele/time and rejects malformed XML with a typed error
   - waypoints/bookmarks export as GPX wpt with names
   - GeoJSON export contains valid FeatureCollection with LineString coordinates in [lng,lat] order
2. `test/tracks/track_recorder_test.dart` — write these assertions and see them fail:
   - recorder appends throttled points from the existing stream and computes distance/time/avg/max
   - stop with <2 points refuses to save and reports empty
   - pause/resume does not count paused time; tripId tag is preserved
   - starting recording while navigating does not create a second geolocator subscription
3. `test/tracks/track_store_test.dart` — write these assertions and see them fail:
   - tracks persist across reload; corrupt data degrades to empty
   - delete removes only the target track; export input string matches the stored track
4. `test/tracks/tracks_screen_test.dart` — write these assertions and see them fail:
   - list shows distance/duration/date with 48 dp actions; empty state offers Record
   - import opens file picker (mocked) and adds the decoded track; invalid file shows an inline error

**Implementation steps**

1. Write failing codec/recorder/store tests first (pure Dart).
2. Add xml + file_picker; implement codec and recorder; reuse geolocator stream via a callback rather than a second subscription.
3. Build Tracks screen + record toggle in the nav sheet; draw the active track as a map polyline through the existing annotation reconciliation.
4. GPX export/share and import via file_picker; service handles share-intent imports when available.
5. Tag tracks with active tripId and surface them in the trip sheet (trip memory).

**Verify**

- `flutter analyze`
- `flutter test`

**Accessibility**

- Record toggle >= 48 dp with toggled semantics; stats readable as text; import errors announced.

**Regression guards (audit §6)**

- 6 annotation lifecycle: track polyline resync after style switch
- 7 rebuild cost: append points to a single line, not one annotation per point
- 9 exit choke point: stopping navigation must not silently stop recording without user feedback
- 13 tracking discipline: reuse the existing stream/throttle; background recording only if the FGS is running
- 10 no fabricated data: elevation absent unless verified in W3-1

**Acceptance checks**

- Record a simulated drive, stop, see stats, export/share a GPX that parses in an external tool.
- Import a GPX and see it in the list/map.
- A track recorded during a trip is visible as trip memory.
- Full suite green.

### W2-2 — Settings screen, appearance/auto-night, units, i18n scaffold

| Field | Value |
|---|---|
| Wave | W2 (P1) |
| Depends on | `W1-4`, `W1-5` |
| Parity rows closed/decided | `set.general` `set.app_locale` `set.privacy` `set.voice_screen` `shell.help` `routing.units` `nav.night_auto` `nav.keep_screen_on` `nav.tts_languages` `nav.tts_street_names` `nav.tts_volume_test` `map.styles` `map.day_night` `CHROME-008` `map.label_font_size` |
| Test files (proof) | `test/settings/units_format_test.dart`<br>`test/settings/appearance_auto_night_test.dart`<br>`test/home/map_style_expansion_test.dart`<br>`test/settings/settings_screen_test.dart` |
| Parallel safety | Owns lib/features/settings/**, lib/l10n/**, app.dart, map_tiles.dart, units/appearance files, drawer entry, compass edits. Avoids map_shell.dart to stay disjoint from W2-1 (W2-1 owns the record chip there). |

**Goal.** Give Navora an honest settings surface and OM-class appearance control: units, theme/appearance (follow system, light, dark, dawn-dusk), expanded OpenFreeMap styles, compass, keep-screen-on, voice settings, privacy/help, and an i18n scaffold.

**Files to create**

- `lib/features/settings/settings_screen.dart`
- `lib/features/settings/settings_providers.dart`
- `lib/features/settings/appearance.dart`
- `lib/features/settings/units.dart`
- `lib/l10n/app_en.arb`
- `test/settings/settings_screen_test.dart`
- `test/settings/appearance_auto_night_test.dart`
- `test/settings/units_format_test.dart`
- `test/home/map_style_expansion_test.dart`

**Files to modify**

- `pubspec.yaml`
- `lib/app.dart`
- `lib/features/home/map/map_tiles.dart`
- `lib/features/home/providers/map_ui_providers.dart`
- `lib/features/home/widgets/map_fabs.dart (compass)`
- `lib/features/home/widgets/trip_drawer.dart (settings entry)`
- `lib/core/utils/eta_label.dart? reuse route_models formatters`
- `test/home/map_style_test.dart`
- `test/home/map_tiles_test.dart`

**New interfaces / providers**

- SettingsState {units, appearanceMode, autoNight, keepScreenOn, voiceEnabled, streetNames, voiceLanguage, mobileDataPolicy, mapStyleId}; persisted in shared_preferences with typed defaults.
- appearance.dart: resolveAppearance(now, sunrise, sunset, systemBrightness) -> ThemeMode; pure for tests; dawn-dusk uses local sun math (no API) with a documented approximation for the user latitude.
- units.dart: DistanceFormatter(unitSystem) used by route/ETA formats; single source (regression risk 4).
- map_tiles.dart: style catalogue gains bright and positron URLs from OpenFreeMap (keyless); style ids persist with fallback.
- i18n scaffold: MaterialApp localizationsDelegates + supportedLocales en; settings strings extracted; no behaviour change to existing hardcoded strings yet (documented incremental plan).

**Dependencies (pub)**

| Package | Version | Why it is allowed |
|---|---|---|
| flutter_localizations | sdk | free Flutter SDK localisation delegates |
| intl | ^0.20.2 | free DateTime/number/unit formatting; version pinned by the Flutter SDK |
| wakelock_plus | ^1.2.10 | free plugin for keep-screen-on during guidance |

**TDD steps (failing tests first)**

1. `test/settings/units_format_test.dart` — write these assertions and see them fail:
   - metric vs imperial distance and speed formatting at boundary values
   - route sheet and ETA labels use the same formatter (no duplicate math)
2. `test/settings/appearance_auto_night_test.dart` — write these assertions and see them fail:
   - follow-system returns ThemeMode.system; light/dark return fixed modes
   - dawn-dusk returns dark before sunrise/after sunset and light between (fixed clock + fake sun times)
   - an unknown persisted value falls back to system
3. `test/home/map_style_expansion_test.dart` — write these assertions and see them fail:
   - style catalogue contains liberty, bright, positron, dark with valid https URLs and no key
   - unknown style id falls back to liberty; persistence round-trips
4. `test/settings/settings_screen_test.dart` — write these assertions and see them fail:
   - every row is >= 48 dp with a Semantics label and current value announced
   - changing units/appearance persists across rebuild and is reflected in the map style callback
   - voice section reports TTS unavailability honestly; privacy clear actions require confirmation
   - help/about shows OSM + MapLibre + OpenFreeMap attribution

**Implementation steps**

1. Write the failing pure tests first (units, appearance, style catalogue).
2. Add flutter_localizations/intl/wakelock_plus; implement SettingsState + screen; register the drawer entry.
3. Add bright/positron styles + auto-night style switching; enable compass; keep-screen-on during guidance.
4. Wire the voice section to W1-4 controller (availability, language, volume/test); wire mobile-data policy to the connectivity provider.
5. Extract settings strings to app_en.arb as the i18n scaffold; document that full extraction is incremental.

**Verify**

- `flutter analyze`
- `flutter test`

**Accessibility**

- Semantics for every settings row incl. current value; 48 dp; text-scale test at 2x; switch rows use toggled semantics.

**Regression guards (audit §6)**

- 4 two ETA implementations: units must go through the existing formatters
- 6 annotation lifecycle: style change still clears/resyncs annotations
- 7 rebuild cost: settings changes are rare, but style change must remain debounced
- 11 zero-cost: new styles are OpenFreeMap keyless; no keyed provider
- 3 navigation-only chrome: keep-screen-on only while guiding

**Acceptance checks**

- Settings persist and visibly change units/appearance/voice; auto-night switches style at the right local times.
- Map style cycler includes bright/positron; compass visible and resets bearing.
- i18n scaffold compiles and en locale is default.
- Full suite green.

### W2-3 — Routing options honored: Valhalla avoid params and stop editing

| Field | Value |
|---|---|
| Wave | W2 (P1) |
| Depends on | `W2-2` |
| Parity rows closed/decided | `set.driving_options` `routing.avoid_road_types` `routing.route_points` `routing.max_stops` |
| Test files (proof) | `test/navigation/avoid_options_test.dart`<br>`test/navigation/stop_editing_test.dart` |
| Parallel safety | Owns routing_repository.dart, valhalla_models.dart, route_providers.dart, avoid_options.dart, trip_vibe_sheet.dart, route badge rendering and the settings routing section. Depends on W2-2 for the settings screen (append-only section). Runs parallel with W2-1 and W2-4 (disjoint files). |

**Goal.** Make the existing avoid/stop UI real using the path the probes proved: OSRM for default routes, Valhalla with costing_options when avoid options are set; support stop replace/remove/reorder and a 5-stop cap. Speed-limit display is a documented delta (no verified free source), not a task.

**Files to create**

- `lib/features/navigation/avoid_options.dart`
- `test/navigation/avoid_options_test.dart`
- `test/navigation/stop_editing_test.dart`

**Files to modify**

- `lib/features/navigation/routing_repository.dart`
- `lib/features/navigation/valhalla_models.dart`
- `lib/features/navigation/route_providers.dart`
- `lib/features/home/widgets/trip_vibe_sheet.dart`
- `lib/features/navigation/route_models.dart (has_toll/has_highway badges only; no toll cost)`
- `lib/features/settings/settings_screen.dart (routing section)`
- `test/navigation/routing_test.dart`
- `test/navigation/nav_sheet_test.dart`

**New interfaces / providers**

- avoid_options.dart: AvoidOptions {toll, motorway, ferry}; toValhallaCosting(AvoidOptions) -> Map of costing_options for auto (use_tolls/use_highways/use_ferry 0|1); supported only for drive - bike/foot toggles stay disabled with an honest reason (OSRM rejects exclude).
- routing_repository: fetchRoutesForMode gains avoidOptions. Empty options -> the existing OSRM path (fair-use behaviour unchanged). Non-empty options -> POST https://valhalla1.openstreetmap.de/route with costing=auto, alternates, costing_options and turn-by-turn; parse via valhalla_models.dart; expose summary has_toll/has_highway/has_ferry and use them as truthful route badges (toll cost stays null).
- route_providers: waypoints support replace(index)/remove(index)/move; cap constant raised to 5 with a fair-use note; every edit refetches once; selection clamps after refetch.
- No speed-limit implementation: nav.speed_limit / CHROME-013 / set.speed_limit_display are INTENTIONAL DELTAS (probe: Valhalla trace_attributes edge.speed_limit -> HTTP 400).

**Dependencies (pub)**

_None. Free/keyless only; existing dependencies reused._

**TDD steps (failing tests first)**

1. `test/navigation/avoid_options_test.dart` — write these assertions and see them fail:
   - drive + avoid toll/motorway sends a Valhalla POST whose costing_options.auto.use_tolls=0 and use_highways=0; no OSRM request is made for an avoid route
   - with no avoid options the request stays OSRM (no Valhalla call)
   - bike/foot avoid toggles are disabled and explain 'not available for this mode'; no invalid parameter reaches any server
   - changing a toggle refetches exactly once and clamps the selected alternative
2. `test/navigation/stop_editing_test.dart` — write these assertions and see them fail:
   - replace stop updates only that waypoint and refetches; remove drops it; reorder changes order
   - cap of 5 is enforced with an honest message; malformed waypoint input never reaches the URL
   - empty waypoint list returns to origin/destination routing
   - Valhalla summary has_toll/has_highway true/false maps to truthful badges; toll price stays null in every case

**Implementation steps**

1. Write failing request-builder tests first (OSRM vs Valhalla selection + exact costing_options).
2. Implement avoid options through routing_repository + providers (Valhalla only when an avoid option is set); relabel toggles and remove the 'coming soon' copy.
3. Add stop replace/remove/reorder UI in the route sheet; raise the cap behind a constant.
4. Surface has_toll/has_highway badges truthfully; keep every toll cost null (no fabricated data).
5. Add the driving-options section to settings; keep reroute-on-option-change inside the provider, not the widget (risk 8).

**Verify**

- `flutter analyze`
- `flutter test`

**Accessibility**

- Toggles have toggled semantics + explanatory text; disabled options explain why; Valhalla route badges are text + icon, never colour-only.

**Regression guards (audit §6)**

- 1/2 route selection: preserve/clamp selection after refetch
- 3 nav-only chrome: speed sign only while navigating
- 7 rebuild cost: cache lookups and throttle
- 8 guidance logic in widget: reroute on option change must be provider-level
- 10 no fabricated data: unknown maxspeed renders nothing
- 11 fair use: OSRM/Nominatim/Overpass throttles preserved

**Acceptance checks**

- Avoid toggles actually change the returned route via Valhalla; unsupported modes are disabled with reasons.
- Stops can be replaced/removed/reordered; 5-stop cap works.
- No speed-limit sign is ever shown (documented delta); toll prices stay null while has_toll/has_highway badges are truthful.
- Full suite green.

### W2-4 — Place enrichment, route sharing, progress indicator, and accessibility sweep

| Field | Value |
|---|---|
| Wave | W2 (P1) |
| Depends on | `W1-1`, `W1-5`, `W2-2` |
| Parity rows closed/decided | `pp.wikipedia` `pp.photos` `ROUTE-016` `nav.route_progress` `map.a11y_explore_by_touch` `TEST-005` |
| Test files (proof) | `test/places/wiki_repository_test.dart`<br>`test/navigation/route_share_test.dart`<br>`test/navigation/route_progress_test.dart`<br>`test/a11y/text_scale_test.dart`<br>`test/home/golden/place_sheet_golden_test.dart` |
| Parallel safety | Owns lib/features/home/places/wiki_repository.dart, place_details_sheet.dart, progress files, car snapshot progress field (coordinate with W0-2 contract test), link_parser route extension (wave 1 done), trip sheet share action. Runs parallel with W2-1/W2-2/W2-3. |

**Goal.** Deepen places and guidance: Wikipedia teaser for tagged POIs, shareable route links, a real progress indicator (phone + car), and a project-wide accessibility/golden pass for every new surface.

**Files to create**

- `lib/features/home/places/wiki_repository.dart`
- `lib/features/navigation/route_progress.dart`
- `test/places/wiki_repository_test.dart`
- `test/navigation/route_share_test.dart`
- `test/navigation/route_progress_test.dart`
- `test/a11y/text_scale_test.dart`
- `test/home/golden/place_sheet_golden_test.dart`

**Files to modify**

- `lib/features/home/widgets/place_details_sheet.dart`
- `lib/features/navigation/route_models.dart? no (progress pure new file)`
- `lib/features/home/widgets/nav_banner.dart (progress bar)`
- `lib/core/links/place_link.dart? no`
- `lib/core/links/link_parser.dart (route links; owned by W1-5 but W2 starts after wave 1)`
- `lib/features/navigation/route_providers.dart? no`
- `lib/features/car/car_navigation_snapshot.dart (progress field)`
- `lib/displays? no`
- `android/app/src/main/kotlin/com/navora/navora/car/CarNavState.kt (progress field)`
- `lib/features/home/widgets/trip_vibe_sheet.dart (share route action)`

**New interfaces / providers**

- wiki_repository.dart: fetchWikiSummary(tags) -> WikiSummary? using https://<lang>.wikipedia.org/api/rest_v1/page/summary/<title>; resolves wikipedia= and wikidata= tags; 8 s timeout, cached, [] on failure, attribution + link.
- route_progress.dart: tripProgress(route, position) -> double 0..1 from nearest-vertex remaining distance; pure and tested.
- nav_banner progress bar (thin, non-blocking) + car snapshot completionPercent (validated 0..100).
- Link parser extended with RouteLink encode/decode for share route (navora://route?...) - files owned by W1-5 are edited in wave 2 only, no parallel conflict.
- Text-scale tests render every new sheet at 2x and assert no overflow; goldens stored for the place sheet.

**Dependencies (pub)**

_None. Free/keyless only; existing dependencies reused._

**TDD steps (failing tests first)**

1. `test/places/wiki_repository_test.dart` — write these assertions and see them fail:
   - wikipedia=en:Title tag resolves to the summary endpoint and returns title/extract/thumbnail/url
   - wikidata tag resolves via the wikidata sitelinks (bounded one hop); missing tags return null
   - network failure returns null and the UI hides the section; cache avoids a second request
2. `test/navigation/route_share_test.dart` — write these assertions and see them fail:
   - share route builds navora://route with origin, destination, <=3 waypoints and mode
   - round-trip parse recreates the same route request and triggers one fetch
   - oversized/unsupported params are rejected safely
3. `test/navigation/route_progress_test.dart` — write these assertions and see them fail:
   - progress is 0 at the start vertex, 1 at the destination, monotonic along the polyline; off-route snaps to nearest segment
   - progress clamps to 0..1 and never NaN
   - car snapshot completionPercent mirrors the value in 0..100 integer form
4. `test/a11y/text_scale_test.dart` — write these assertions and see them fail:
   - place details / bookmarks / settings / tracks screens render at 2x text scale with no overflow errors
   - every interactive target >= 48 dp (semantics rect sweep)
   - all icon-only buttons have Semantics labels
5. `test/home/golden/place_sheet_golden_test.dart` — write these assertions and see them fail:
   - golden matches the checked-in place sheet rendering at 1x and 2x (fonts disabled in CI as documented)

**Implementation steps**

1. Write the failing pure tests (wiki parse with mocked HTTP, progress, route link).
2. Implement wiki repository + section in the place sheet with attribution and a link-out.
3. Implement route progress + bar + car snapshot field (both sides validation).
4. Add share route using the W1-5 link infrastructure; ensure the receiving device opens the preview.
5. Run the accessibility/golden sweep across all new screens, fix overflows and missing semantics.

**Verify**

- `flutter analyze`
- `flutter test`

**Accessibility**

- This task owns the project-wide a11y sweep: 2x text scale, 48 dp, semantics labels, no colour-only status.

**Regression guards (audit §6)**

- 3 nav-only chrome: progress bar only while navigating
- 4 ETA formatters reused
- 10 no fabricated data: wiki teaser only when a tag exists; attributable source
- 12 car contract mirror: new completionPercent validated both sides
- 11 fair use: wiki requests cached, bounded, UA

**Acceptance checks**

- POIs with wikipedia/wikidata show a real article teaser and link; others show nothing.
- Route share round-trips on the same device (deep link test).
- Progress bar moves during simulated navigation and is mirrored on the car snapshot.
- All new surfaces pass the 2x text-scale and 48 dp sweeps; goldens checked in.
- Full suite green.

### W3-1 — P2 decisions: offline packs, transit/MOTIS, advanced layers, editor deltas

| Field | Value |
|---|---|
| Wave | W3 (P2 / decisions) |
| Depends on | none |
| Parity rows closed/decided | `offline.country_tree` `offline.country_sizes` `offline.download_queue` `routing.transit` `routing.elevation_profile` `routing.ascent_descent` `routing.stop_optimization` `routing.pedestrian_cycling_options` `map.layer_isolines` `map.layer_subway` `map.layer_traffic` `map.layers_outdoor` `map.downloaded_regions` `nav.speed_cameras` `nav.road_warnings` `nav.wear_publish` `osm.add_place` `osm.editable_fields` `osm.opening_hours_editor` `osm.login` `osm.upload_work` `osm.notes` `osm.edit_limits` `osm.charging_sockets` `osm.vacant_business` `set.left_button` `shell.first_run` `shell.tips` `shell.predictive_back` `search.ranking` `search.voice_search` `search.transliteration` `bm.text_on_map` `bm.notifications` `bm.backup_local` `data.mwm` `data.kmb` `pp.notes` `pp.elevation_track` `pp.reviews` `pp.editor_entry` `dl.geo_action` `dl.navigation_provider` `share.my_location` `AUTO-007` `AUTO-010` `ROUTE-018` `MAP-007` `CHROME-010` `map.label_font_size` `TRIP-017` `no.home_widgets` `no.cloud_sync` |
| Test files (proof) | `test/parity/no_fabricated_data_test.dart` |
| Parallel safety | Independent of code tasks; runs after all waves. Owns .rea/work/parity/** and docs/parity delta sections only. |

**Goal.** Convert every remaining P2 matrix row into either a scoped follow-up task or an explicit documented delta with alternatives evaluated. The Lead probes (2026-10-24) already settled Photon, Nominatim, Overpass, OSRM/Valhalla, speed limits, OpenFreeMap styles, flutter_tts and maplibre_gl offline packs; this task records those decisions, runs only the remaining bounded probes (Transitous/MOTIS, DEM/height, overlay policies, OSM API fallback), and implements only micro-sized wins that need no backend.

**Files to create**

- `.rea/work/parity/w3-decisions.md`
- `.rea/work/parity/probes/ (raw probe transcripts)`
- `test/parity/no_fabricated_data_test.dart (guard that deleted/absent features stay absent)`

**Files to modify**

- `.rea/work/parity/parity-matrix.json (wave/decision updates)`
- `docs/parity/03-parity-matrix.md (delta table updates)`
- `docs/ANDROID_AUTO.md (distribution caveat)`

**New interfaces / providers**

- No production interfaces unless a micro-win is adopted; each adopted item gets its own scoped task card before code.
- Decision memo format per row: current evidence, probe command/result, options (free source / equivalent / delta), recommendation, effort, risk, follow-up task id.
- Remaining probes: (a) Transitous/MOTIS public endpoint availability + fair-use terms; (b) FOSSGIS Valhalla /height (or another keyless DEM) for elevation; (c) Waymarked Trails/OpenTopoMap tile usage policy and a non-empty-tile check; (d) OSM API bbox fallback cost (discouraged for apps). Overpass-dependent ideas (subway, bulk POI) are recorded as delta because all tested mirrors time out.

**Dependencies (pub)**

_None. Free/keyless only; existing dependencies reused._

**TDD steps (failing tests first)**

1. `test/parity/no_fabricated_data_test.dart` — write these assertions and see them fail:
   - toll text remains null-only and the toll chip stays hidden (no fabricated cost)
   - traffic remains a state flag with no data source claim
   - speed-limit sign is hidden when the lookup returns null (covered by W2-3 test, re-asserted project-wide)

**Implementation steps**

1. Record the Lead probe results verbatim as the evidence baseline, then run only the remaining bounded probes and save transcripts under .rea/work/parity/probes/.
2. Write one decision memo per P2 area; for each matrix row state adopted/delta with rationale and a follow-up task id when adopted.
3. Update matrix rows with the decision and keep the JSON and md in sync (regenerate).
4. Only implement micro-wins that need no backend and <1 day: e.g. label-size string catalogue entry or subway overlay parse spike behind a flag.
5. Add the no-fabricated-data guard test project-wide.

**Verify**

- `flutter analyze`
- `flutter test`

**Accessibility**

- Any adopted micro-win must meet the same 48 dp/semantics rule before merge.

**Regression guards (audit §6)**

- 10 no fabricated data is the primary guard of this task
- 11 zero-cost: probes must not introduce keyed services; record terms/limits
- 14 test gate stays green

**Acceptance checks**

- Every P2 matrix row has an explicit decision (adopted follow-up task id or delta with reason + substitute), citing the Lead probe file where applicable.
- Probe transcripts exist with dates, endpoints and HTTP results.
- Matrix JSON and md regenerated and consistent.
- No fabricated-data regression; full suite green.

## 5. Gate checklist at every task end

1. `flutter analyze` → 0 issues.
2. `flutter test` → all green, including the 273-test baseline; the new tests named in the task card are present.
3. `git diff --stat` stays inside the task's owned file scope (no drive-by edits to other features).
4. Any new endpoint is free/keyless and named in the task card; no key or paid provider appears in the diff.
5. No fabricated-data path added (toll/traffic/speed-limit/opening-hours rules, audit risk 10).
6. Differentiator tests (convoy/trips/car/demo) still green.
7. Row status updated in `03-parity-matrix.md` + `.rea/work/parity/parity-matrix.json` (wave → done, test path added).

## 6. Definition of done for a parity row

- The behaviour is reachable from the app UI (not a model/provider without a caller).
- A test in the task card's test file fails before the implementation and passes after; the test asserts the user-visible contract, not only the parser.
- Failure/degradation is tested (network error, empty response, offline where relevant).
- Accessibility: 48 dp target + Semantics + text-scale safe wherever UI is added.
- The row is updated to `done` in the matrix with the test path as trace.

## 7. Zero-cost dependency ledger and decisions

| Package | Version | Task | Free/keyless why |
|---|---|---|---|
| remove flutter_map ^6.1.0 | - | W0-1 | unused; MapLibre is the only map stack (prevents a second illegal map widget) |
| remove latlong2 if no remaining import | - | W0-1 | only used by flutter_map |
| keep go_router ^18.0.2 | 18.0.2 | W0-1 | adopted by W1-5 for deep-link route table; do not remove |
| keep qr_flutter ^4.1.0 | 4.1.0 | W0-1 | adopted by W0-4 for the join QR code |
| keep url_launcher ^6.3.3 | 6.3.3 | W0-1 | used by W1-1 place links |
| app_links | ^6.4.0 | W1-5 | free, keyless plugin for cold/warm Android deep links (no account) |
| connectivity_plus | ^6.1.0 | W1-5 | free, keyless network-type stream used for the honest offline state |
| flutter_tts | ^4.2.5 | W1-4 | PROBED latest 4.2.5 (2026-01-05): free OSS, keyless wrapper over the on-device Android TTS engine (offline voices; no network service) |
| xml | ^6.5.0 | W2-1 | free MIT XML parser/encoder for GPX and KML |
| file_picker | ^8.1.7 | W2-1 | free, keyless local file picker for GPX import |
| share_plus | (existing 10.0.0) | W2-1 | already used; file share handles FileProvider |
| flutter_localizations | sdk | W2-2 | free Flutter SDK localisation delegates |
| intl | ^0.20.2 | W2-2 | free DateTime/number/unit formatting; version pinned by the Flutter SDK |
| wakelock_plus | ^1.2.10 | W2-2 | free plugin for keep-screen-on during guidance |

**Removed:** `flutter_map` (unused; MapLibre-only policy) in `W0-1`. **Retained with a purpose:** `go_router` (deep-link route table, `W1-5`), `qr_flutter` (join QR, `W0-4`), `url_launcher` (place links, `W1-1`), `share_plus`/`shared_preferences` (existing, reused).

**Evidence for the free services used:** `.rea/work/lead/probes.md` (2026-10-24). Overpass is never a primary dependency; Photon/Nominatim/OpenFreeMap/Valhalla/Wikipedia are the probed sources; flutter_tts is on-device.

## 8. How this plan handles deltas and unknowns

- Deliberate non-builds are not left out: `W3-1` writes one decision per P2 row into the matrix delta table, citing `.rea/work/lead/probes.md` where probed.
- Unprobed services (Transitous/MOTIS, DEM, overlay policies) stay deltas until a probe passes; no speculative implementation.
- Overpass is never a primary dependency (all tested mirrors time out); Photon and Nominatim are the probed primary sources.
- Speed limits, live traffic, toll prices and offline vector packs are documented deltas, not backlog promises.
- Convoy scope: no task assumes a live backend; trip-scoped work uses the existing mock repository and provider interfaces only.

## 9. Cross-references

| Deliverable | Path |
|---|---|
| Matrix (human) | `docs/parity/03-parity-matrix.md` |
| Matrix (machine) | `.rea/work/parity/parity-matrix.json` |
| Plan (human) | `docs/parity/04-implementation-plan.md` |
| Plan index (assigner) | `.rea/work/parity/plan.md` |
| Curated decision data | `.rea/work/parity/matrix-data.mjs` |
| Curated plan data | `.rea/work/parity/plan-data.mjs` |
| Probe evidence | `.rea/work/lead/probes.md` |

