# Navora - Pre-Parity Capability Audit (Baseline)

**Deliverable:** `docs/parity/01-navora-audit.md` + machine-readable `.rea/work/navora/navora-capabilities.json`  
**Branch:** `feat/navora-organicmaps-parity` at `5cd5146` (tree clean apart from untracked `docs/parity/`)  
**Date:** 2026-10-24  
**Auditor:** `navora-auditor` (Team task `task-1`)  
**Consumer:** `parity-architect` - every row below is a parity-matrix input; nothing is inferred from plans.

> **Rule used:** a capability is only `implemented` if the current source actually performs the job from the app UI.
> Specs, plans and prior SDD ledgers are *intent evidence*, never proof that a capability exists. A model with
> serialization but no caller, a screen that says "coming soon", or a provider nothing writes is `stub`/`missing`.

## 0. Baseline gates (reproduced on this HEAD)

| Gate | Command | Result |
|---|---|---|
| Static analysis | `flutter analyze` | **No issues found!** (2.9 s) |
| Test suite | `flutter test` | **273 passed, 0 failed** (40 `*_test.dart` files, 5.6k test lines) |
| Source size | `wc -l` | `lib/` 7,932 lines / 49 files; `test/` 5,601 lines / 41 files; Android Kotlin 725 lines / 9 files |
| Lints | `analysis_options.yaml:10` | `package:flutter_lints/flutter.yaml` v6 |

Baseline capability counts: **132 total** - 75 implemented, 13 partial, 16 stub, 28 missing.

The JSON file is the authoritative list (ids, areas, evidence arrays, notes). This document adds the narrative:
architecture map, free-service limits, test-coverage analysis and the regression risks a parity wave must respect.

---

## 1. Product intent & differentiators

### 1.1 Stated intent (quoted, not paraphrased)

The P0 design sets the thesis: *"Google Maps gets you there. TripMesh makes sure everyone gets there together.
No Maps clone. Convoy-awareness layer only."* (`docs/superpowers/specs/2026-10-04-tripmesh-p0-design.md:7`).

Later specs shape it into a Maps-style shell with a convoy layer on top:

- **Maps-home shell** - floating search over a live map, assist chips, location/directions FABs, `Trip vibe` bottom
  sheet, Explore/You/Contribute nav, drawer with Create/Join/Recent
  (`docs/superpowers/specs/2026-10-04-tripmesh-maps-home-redesign-design.md:9-15`).
- **MapLibre drive mode** - vector tiles, tilted course-up camera, chevron, lane strip, shields, speed badge, right-side
  control stack, ETA/Exit footer, no API keys (`docs/superpowers/specs/2026-10-08-maplibre-drive-mode-design.md:9-30`).
- **Demo convoy** - one tap stages Abhi + Bapu pacing along the same route while *Me* navigates for real
  (`docs/superpowers/specs/2026-10-08-demo-convoy-design.md`).
- **Android Auto** - Dart is the brain, Kotlin is the car face, no Flutter projection (`docs/ANDROID_AUTO.md:6-30`).
- **Zero cost / keyless** - free OSM services only; no paid API, no keyed provider (charter constraint 1).

### 1.2 Differentiators vs Organic Maps - what is actually built

| Differentiator | Claimed in plans | Actual state on HEAD | Evidence |
|---|---|---|---|
| Convoy / group trips | Create/join by code, members, capacity | **Model + in-memory repository are real; both user flows are placeholder screens.** Create/join cannot be completed from the UI. | `lib/shared/models/trip.dart:5-63`, `lib/features/trips/data/mock_trip_datasource.dart:62-142`, `lib/features/home/home_screen.dart:16-44` |
| Live member positions | Firestore `live/{uid}` stream with stale styling | **Demo-only.** Mock `watchLive` yields `[]` forever; only the scripted demo repository emits fixes. No upload path; Firestore rules deny live reads. | `lib/features/trips/data/mock_trip_datasource.dart:149-152`, `lib/features/trips/data/demo_convoy_repository.dart:146-167`, `firestore.rules:41-47` |
| Quick messages | 7 one-tap templates, 4 h expiry | **Model only** (5 of 7 templates). No repository, no send/receive UI, no message list. | `lib/shared/models/quick_message.dart:1-55` |
| Trip vibe | Maps-style sheet with liveness | **Real sheet** (summary, liveness chip, trip list, actions) but the chip falls back to `trip.createdAt` - explicitly not GPS age (the code carries a TODO for this). | `lib/features/home/widgets/trip_vibe_sheet.dart:24-33,121-124,285-300` |
| Android Auto face | Trips / search / guidance templates + nav mirroring | **Native shell is real and manifest-declared; the Dart bridge that feeds it is never instantiated and no Dart listener consumes car commands.** Head unit shows demo/echo data only. | `android/.../car/NavoraCarAppService.kt:11-20`, `lib/features/car/car_channel.dart:9-59`, `android/.../MainActivity.kt:45-122` |
| Zero-cost keyless services | Tiles, routing, search, POI all keyless | **Genuinely implemented end-to-end.** No key anywhere; Firebase deps are unused. | `lib/features/home/map/map_tiles.dart:10-22`, `lib/features/navigation/routing_repository.dart:331-399`, `lib/features/home/places/places_repository.dart:17-18` |
| Driver-safe UI | 48 dp, dark-first, bounded location, lifecycle gating | **Implemented and partly test-enforced.** | `lib/app.dart:10-24`, `lib/features/home/widgets/map_fabs.dart:41-44`, `lib/features/home/map_shell.dart:94-117` |
| Demo mode (stage-safe) | Scripted convoy + simulator + offline fallback | **Implemented; the most convincing differentiator today.** | `lib/features/navigation/drive_simulator.dart:16-95`, `lib/features/trips/data/demo_convoy_repository.dart:22-167`, `lib/features/trips/data/demo_bhosari_route.dart:5-47` |

**Honest read:** two of seven differentiators are fully real (keyless free navigation stack; demo convoy + simulator),
two are half-real (trip vibe sheet; driver-safe UI), and three are scaffolding or unreachable (group trips end-to-end,
live positions, quick messages; Android Auto data path). A parity matrix that scores Navora on "group trips" must
treat that row as in-progress, not shipped.

### 1.3 What Navora already does better than Organic Maps (protect these)

1. **In-app turn-by-turn with Maps-like chrome and zero keys** - banner + Then-strip + lane strip + shields + speed pill +
   re-center + ETA footer + itinerary + reroute copy (`CHROME-001..006`, `ROUTE-013..020`). Organic Maps has its own offline
   engine, but Navora already reproduces the *flow* with a keyless online stack.
2. **Live drive demonstration** - simulator + scripted convoy make the product demonstrable on a desk, offline, in one tap
   (`DEMO-001..004`). No OM equivalent.
3. **Honesty by construction** - toll chip null-gated, traffic a pure flag, avoid-options labelled "Filtered locally -
   coming soon"; every fetch failure degrades to empty + retry (`lib/features/navigation/route_models.dart:294-301`,
   `lib/features/home/providers/map_ui_providers.dart:181-185`). This is a product asset worth protecting.
4. **Android Auto native foundation** - the hardest-to-fake piece (Car App Library service, NAVIGATION category, three
   templates, JVM tests) already exists; only the Dart plumbing is missing.
5. **Group-ready data model** - Firestore-shaped Trip/Member/LivePosition/QuickMessage models with tolerant parsing and
   join-code reservation parity, so the convoy layer can be switched on without a model migration.

---

## 2. Capability inventory

Status legend - **implemented:** works from the app UI (or is a complete, reachable subsystem); **partial:** works with a
material limitation; **stub:** a model/UI/placeholder exists but the job cannot be done; **missing:** no code at all.
Evidence is `path:line` in this repository. The same rows, machine-readable, live in
`.rea/work/navora/navora-capabilities.json` (`schema: navora-capabilities/v1`).

Area totals: map 22, chrome 14, search 11, poi 4, routing 23, demo 4, trip 17, auth 3, tracking 8, android_auto 10,
offline 3, platform 5, testing 6, a11y 2.

### 2.1 Base map & map canvas (22 capabilities)

| ID | Capability | Status | Evidence (file:line) | Notes |
|---|---|---|---|---|
| MAP-001 | Keyless vector basemap (MapLibre + OpenFreeMap Liberty) | implemented | `lib/features/home/map/map_tiles.dart:10-15`<br>`lib/features/home/widgets/convoy_map.dart:1021-1046` | maplibre_gl 0.27.1 (pubspec.yaml:50); no API key. |
| MAP-002 | Dark map style | implemented | `lib/features/home/map/map_tiles.dart:12`<br>`lib/features/home/widgets/convoy_map.dart:983-1001` | Style switch clears annotation handles then setStyle; annotations resync on style load. |
| MAP-003 | Satellite hybrid style (Esri World Imagery overlay) | implemented | `lib/features/home/map/map_tiles.dart:14,20-22`<br>`lib/features/home/widgets/convoy_map.dart:315-332` | Liberty base + Esri raster. Esri free use is NON-COMMERCIAL only (TILE_PROVIDERS_RESEARCH.md:263-288) - parity risk. |
| MAP-004 | Style cycler with semantics labels + persistence | implemented | `lib/features/home/map_shell.dart:389-412`<br>`lib/features/home/providers/map_ui_providers.dart:83,87-109` | standard->dark->satellite; prefs key navora_map_style; unknown value falls back to standard. |
| MAP-005 | OSM attribution always visible | implemented | `lib/features/home/map/map_tiles.dart:24-26`<br>`lib/features/home/widgets/convoy_map.dart:1063-1075` | Custom overlay because native button sits behind the sheet. |
| MAP-006 | Style-load failure watchdog + retry card | implemented | `lib/features/home/widgets/convoy_map.dart:230-235,288-298,334-347,1076-1100` | 12s watchdog; retry re-sets style; never a blank map. |
| MAP-007 | Explore default center/zoom | implemented | `lib/features/home/providers/map_ui_providers.dart:111-114`<br>`lib/features/home/widgets/convoy_map.dart:25,1025-1028` | Hardcoded Wagholi/Pune 18.6545,73.9412 @ z14; no last-viewport persistence. |
| MAP-008 | Fit camera bounds to route / convoy | missing | `lib/features/home/widgets/convoy_map.dart:349-375` | Only animateCamera(newCameraPosition); no fitBounds after route load, so the preview never frames the whole route. |
| MAP-009 | 3D tilt + course-up drive camera | implemented | `lib/features/home/widgets/convoy_map.dart:34-35,349-392`<br>`lib/features/navigation/drive_camera.dart:14-90` | Tilt 60, heading low-pass alpha 0.3, zoom-by-speed 17.5->15.0, ahead-point lower third, 2m/3deg throttle. |
| MAP-010 | Own-position dot, accuracy halo, nav chevron | implemented | `lib/features/home/widgets/convoy_map.dart:74-123,592-650,817-834` | Dot+halo hidden while guiding; arrow PNG drawn at runtime and re-added per style load; sprite fallback. |
| MAP-011 | Driving avatar toggle (arrow vs red car) | implemented | `lib/features/home/providers/map_ui_providers.dart:187-194`<br>`lib/features/home/widgets/convoy_map.dart:125-206,826-833` | Two runtime PNG avatars; pure size/fallback helpers tested. |
| MAP-012 | Member convoy pins with initial + name/remaining caption | implemented | `lib/features/home/widgets/convoy_map.dart:44-48,528-587` | Circle + white initial + 'Name / X.X km left' from nearest-vertex remaining distance. |
| MAP-013 | Stale member styling (grey after 90s) | implemented | `lib/shared/models/live_position.dart:7-33`<br>`lib/features/home/widgets/convoy_map.dart:51-61,537` | Only applies when a LivePosition exists; mock offset pins are never stale. |
| MAP-014 | Destination + search pins | implemented | `lib/features/home/widgets/convoy_map.dart:512-524,670-686,964-969` | Search selection flies z15; destination is search focus or canned Bhosari in demo, else static center. |
| MAP-015 | Nearby POI pins (Overpass) | partial | `lib/features/home/widgets/convoy_map.dart:423-453,652-669`<br>`lib/features/home/places/places_repository.dart:26-70` | z>=14, 700ms debounce, 250m/0.5z gate, 60 named POIs, fixed +-0.01deg box regardless of zoom. Pin tap = SnackBar only (convoy_map.dart:885-889). |
| MAP-016 | Route polyline (white casing + blue main, grey alternates) | implemented | `lib/features/home/widgets/convoy_map.dart:746-811` | Rebuild keyed on signature; alternates grey width 4 under casing+blue. |
| MAP-017 | On-map route pills + tap pill/line to select alternate | implemented | `lib/features/home/widgets/convoy_map.dart:687-717,869-900`<br>`lib/features/navigation/route_models.dart:366-380` | Pill, line and sheet ChoiceChip share selectedRouteIndexProvider; index clamped everywhere. |
| MAP-018 | Manual pan breaks follow; follow-me camera | implemented | `lib/features/home/widgets/convoy_map.dart:377-417,926-963` | _progMove distinguishes programmatic moves; first fix auto-centers only in explore. |
| MAP-019 | Follow-convoy camera mode | stub | `lib/features/home/providers/map_ui_providers.dart:11,23-25`<br>`lib/features/home/widgets/convoy_map.dart:377-392` | FollowMode.convoy is declared but never set; non-me modes jump to a static convoyMapCenter. Differentiator not built. |
| MAP-020 | Test placeholder canvas when native map disabled | implemented | `lib/features/home/providers/map_ui_providers.dart:61-66`<br>`lib/features/home/widgets/convoy_map.dart:1003-1056,1135-1159` | mapNativeProvider=false keeps destination-tap semantics for widget tests. |
| MAP-021 | POI category filter / layer toggles | stub | `lib/features/home/widgets/assist_chips.dart:59-61,85-91` | 'Stops / Food / Fuel' chip shows 'Coming in P1' SnackBar. |
| MAP-022 | Long-press / arbitrary pin drop | missing | `lib/features/home/widgets/convoy_map.dart:288-298` | Only symbol/line tap callbacks are wired. |

### 2.2 Guidance chrome & overlays (14 capabilities)

| ID | Capability | Status | Evidence (file:line) | Notes |
|---|---|---|---|---|
| CHROME-001 | Maneuver banner (icon, distance, instruction, road shields) | implemented | `lib/features/home/widgets/nav_banner.dart:19-130,309-353` | Maps-style green card; distance is straight-line to maneuver location. |
| CHROME-002 | 'Then <next>' strip + expandable 2-step preview | implemented | `lib/features/home/widgets/nav_banner.dart:206-296` | Tap toggles preview; icon column sits outside tap detectors (gesture isolation). |
| CHROME-003 | Lane guidance strip + highway shields from OSRM | implemented | `lib/features/home/widgets/nav_banner.dart:201-205,312-406`<br>`lib/features/navigation/route_models.dart:303-326` | Hidden when dataset lacks lanes/ref (common around Pune); 'none' lane renders nothing. |
| CHROME-004 | Step progress dots | implemented | `lib/features/home/widgets/nav_banner.dart:276-296` | Max 20 dots; current highlighted; no per-step remaining distance. |
| CHROME-005 | Full turn-by-turn itinerary sheet | implemented | `lib/features/home/widgets/route_itinerary_sheet.dart:13-65` | Modal list of all steps with current-step highlight; opened from banner list icon and ops menu. |
| CHROME-006 | Speed pill (0 km/h fallback, guiding only) | implemented | `lib/features/home/widgets/map_fabs.dart:349-392`<br>`lib/features/home/map_shell.dart:199-205` | Always-on while navigating; GPS speed or 0. |
| CHROME-007 | Re-center pill when panning away while guiding | implemented | `lib/features/home/map_shell.dart:26-28,206-215,343-382` | Self-hiding; magic bottom offset 384 - visual device check still deferred (ledger). |
| CHROME-008 | Compass / reset-north | partial | `lib/features/home/widgets/map_fabs.dart:263-269`<br>`lib/features/home/widgets/convoy_map.dart:970-982,1033` | Button resets bearing; compassEnabled=false and no compass rose, so bearing is invisible. |
| CHROME-009 | Voice mute toggle | stub | `lib/features/home/widgets/map_fabs.dart:255-261`<br>`lib/features/home/providers/map_ui_providers.dart:74-76` | State flag only; no voice engine exists. |
| CHROME-010 | Road-report sheet (crash/hazard/traffic) | stub | `lib/features/home/widgets/map_fabs.dart:282-347` | debugPrint + 'Report noted - coming soon'; no storage or display. |
| CHROME-011 | Media, search-along-route, traffic rows (ops menu) | stub | `lib/features/home/widgets/trip_vibe_sheet.dart:1196-1272`<br>`lib/features/home/providers/map_ui_providers.dart:181-185,196-199` | Each shows a coming-soon SnackBar; traffic is a pure flag (no fabricated congestion). |
| CHROME-012 | Voice guidance / TTS | missing | `lib/features/home/widgets/nav_banner.dart:139-149`<br>`lib/features/home/widgets/map_fabs.dart:232-238` | Mic is a parked control; no TTS dependency. |
| CHROME-013 | Speed-limit sign / overspeed warning | missing | `docs/superpowers/specs/2026-10-08-maplibre-drive-mode-design.md:30` | Explicit design non-goal (needs maxspeed lookup); absent. |
| CHROME-014 | Trip progress bar | missing | `docs/superpowers/specs/2026-10-08-maplibre-drive-mode-design.md:129` | Listed as phase-1 non-goal; absent from chrome files. |

### 2.3 Search, geocoding & places (11 capabilities)

| ID | Capability | Status | Evidence (file:line) | Notes |
|---|---|---|---|---|
| SEARCH-001 | Autocomplete via Photon (keyless) | implemented | `lib/features/home/places/photon_repository.dart:12-52`<br>`lib/features/home/widgets/maps_search_bar.dart:17-48` | photon.komoot.io/api, limit 5, 8s timeout, lat/lon bias, UA, failures -> []. |
| SEARCH-002 | Nominatim fallback when Photon is empty | implemented | `lib/features/home/widgets/maps_search_bar.dart:36-43`<br>`lib/features/home/places/places_repository.dart:76-123` | Nominatim bias is fixed +-0.3deg (places_repository.dart:90-93), not zoom/viewport derived. |
| SEARCH-003 | Debounce, min length, stale-response guard | implemented | `lib/features/home/widgets/maps_search_bar.dart:82-107` | 600ms debounce, >=3 chars, monotonic token drops late responses. |
| SEARCH-004 | TTL search cache that never caches empties | implemented | `lib/features/home/places/photon_repository.dart:97-126`<br>`lib/features/home/widgets/maps_search_bar.dart:44-46` | 10 min TTL, key = lowercased query + 3dp coords; protects fair-use quota. |
| SEARCH-005 | Suggestion dropdown with spinner + selection | implemented | `lib/features/home/map_shell.dart:236-302` | 240px max, dismisses keyboard, clears list on select. |
| SEARCH-006 | Select result -> pin, camera fly, Navigate/Share card | implemented | `lib/features/home/map_shell.dart:288-295`<br>`lib/features/home/widgets/convoy_map.dart:964-969,670-686`<br>`lib/features/home/widgets/trip_vibe_sheet.dart:183-272` | Destination locked while guiding. |
| SEARCH-007 | Local trip filtering by name/origin/destination | implemented | `lib/features/home/providers/map_ui_providers.dart:166-179`<br>`lib/features/home/widgets/trip_drawer.dart:25` | Same query string drives suggestions and trip list filtering. |
| SEARCH-008 | Search history / recents | missing | `lib/features/home/widgets/maps_search_bar.dart:109-178` | No provider, prefs key or UI for recent searches. |
| SEARCH-009 | Voice search | stub | `lib/features/home/widgets/maps_search_bar.dart:155-169` | 'Voice search coming in P1' SnackBar; no speech dependency. |
| SEARCH-010 | Viewport-aware search bias | partial | `lib/features/home/widgets/maps_search_bar.dart:95-101` | Bias uses own position or the hardcoded Pune center; map camera center/zoom never read. |
| SEARCH-011 | Share place link | implemented | `lib/features/home/widgets/trip_vibe_sheet.dart:247-268` | openstreetmap.org mlat/mlon link via share_plus; no Navora place deep link. |

### 2.4 POI / nearby places (4 capabilities)

| ID | Capability | Status | Evidence (file:line) | Notes |
|---|---|---|---|---|
| POI-001 | Overpass POI fetch + OSM tag->kind mapping | implemented | `lib/features/home/places/places_repository.dart:11-70`<br>`lib/features/home/places/place_poi.dart:22-83` | amenity/shop/tourism subset, unnamed dropped, cap 60, 10s timeout, [] on failure. |
| POI-002 | POI place-details sheet (hours, phone, photos, wiki) | missing | `lib/features/home/widgets/convoy_map.dart:885-889` | Pin tap shows 'name / kind' SnackBar only. |
| POI-003 | Wikipedia / article enrichment | missing | `lib/features/home/places/place_poi.dart:6-20` | Model carries name/lat/lng/kind only; wikidata/wikipedia tags never parsed. |
| POI-004 | Per-category POI icons/colors | partial | `lib/features/home/widgets/convoy_map.dart:652-669`<br>`lib/features/home/places/place_poi.dart:23-55` | All POIs share the dot_11 sprite; kind only appears in the tap SnackBar. |

### 2.5 Routing & route preview (23 capabilities)

| ID | Capability | Status | Evidence (file:line) | Notes |
|---|---|---|---|---|
| ROUTE-001 | Drive routing via OSRM demo server | implemented | `lib/features/navigation/routing_repository.dart:331-356` | router.project-osrm.org; alternatives=true, geojson, steps=true; 10s timeout; ~1 req/s fair use. |
| ROUTE-002 | Bike + foot routing via FOSSGIS OSRM profiles | implemented | `lib/features/navigation/routing_repository.dart:18-32,358-399` | routing.openstreetmap.de /routed-bike / routed-foot; drive stays on project-osrm host. |
| ROUTE-003 | Transit routing | missing | `lib/features/navigation/routing_repository.dart:18-24`<br>`docs/superpowers/plans/2026-10-10-navora-maps-navigation-parity.md:250` | RouteMode = drive/bike/foot only; no GTFS/OTP (documented out of scope). |
| ROUTE-004 | Alternate routes (best-first, max 3) | implemented | `lib/features/navigation/route_models.dart:113-131`<br>`lib/features/navigation/routing_repository.dart:340-352` | Malformed entries skipped; empty list = no route. |
| ROUTE-005 | Intermediate stops (max 3) in routing query | implemented | `lib/features/navigation/routing_repository.dart:34-39`<br>`lib/features/navigation/route_providers.dart:62-93` | origin;wp1..3;dest; extras dropped; UI add/remove chips (trip_vibe_sheet.dart:1102-1156). |
| ROUTE-006 | Avoid tolls / avoid highways honored | stub | `lib/features/navigation/route_providers.dart:55-60`<br>`lib/features/home/widgets/trip_vibe_sheet.dart:1052-1100` | Toggles show 'Filtered locally - coming soon'; no exclude= param sent. Honest stub, not functionality. |
| ROUTE-007 | Multi-mode ETA tabs (Drive/Bike/Walk) | partial | `lib/features/navigation/route_providers.dart:115-163`<br>`lib/features/home/widgets/trip_vibe_sheet.dart:999-1050` | Known bug (ledger progress.md:51): with bike/foot active, the Drive tab shows that mode's ETA because drive reuses routesProvider.first. |
| ROUTE-008 | Valhalla-primary + OSRM-fallback legacy stack | stub | `lib/features/navigation/routing_repository.dart:229-309`<br>`lib/features/navigation/route_providers.dart:220-259` | Dead code: getRoute/fetchRoute/activeRouteProvider have no production caller; NavBanner reading activeRouteProvider is always empty. Superseded by fetchRoutesForMode. |
| ROUTE-009 | Toll cost metadata | missing | `lib/features/navigation/route_models.dart:294-301` | tollTextFor always null (OSRM has no toll data); chip hidden by design. |
| ROUTE-010 | Turn instructions + maneuver icons | implemented | `lib/features/navigation/route_models.dart:60-93`<br>`lib/features/navigation/route_icons.dart:7-29` | Local wording for turn/roundabout/ramp/merge/continue/arrive, with icon mapping. |
| ROUTE-011 | Polyline decoding (OSRM p5 / Valhalla p6) | implemented | `lib/features/navigation/routing_repository.dart:73-109` | Pure decoder; reference-vector unit test routing_test.dart:348-359. |
| ROUTE-012 | Network failure degrades to empty, never throws | implemented | `lib/features/navigation/routing_repository.dart:401-437`<br>`lib/features/navigation/route_providers.dart:95-113` | Non-200/malformed/timeout -> [] -> no-route card; route_fetch telemetry. |
| ROUTE-013 | Route preview sheet | implemented | `lib/features/home/widgets/trip_vibe_sheet.dart:436-997` | Green duration, reason line, distance/arrival, via, mode tabs, prefs, stops, alternates, Start/Add stop/Share/Save. |
| ROUTE-014 | Start/stop guidance from preview | implemented | `lib/features/home/widgets/trip_vibe_sheet.dart:818-833`<br>`lib/features/navigation/route_providers.dart:195-201` | Start sets navigating + follow-me; clearRoute resets endpoints/waypoints. |
| ROUTE-015 | Swap origin/destination | implemented | `lib/features/home/widgets/trip_vibe_sheet.dart:635-646`<br>`lib/features/navigation/route_providers.dart:188-193` | Refetch resets selection/waypoints/notice. |
| ROUTE-016 | Share route | partial | `lib/features/home/widgets/trip_vibe_sheet.dart:876-906` | Shares only an OSM destination link; route geometry/stops are not shared. |
| ROUTE-017 | Save route / bookmark from preview | partial | `lib/features/home/widgets/trip_vibe_sheet.dart:907-925`<br>`lib/features/home/providers/map_ui_providers.dart:116-156` | Bookmarks the selected TRIP id only; no route bookmark and no saved-list surface. |
| ROUTE-018 | Offline route cache / reuse | missing | `lib/features/navigation/routing_repository.dart:316-356` | No persistent route cache (research suggested 24h/5min caches). |
| ROUTE-019 | Deviation auto-reroute (50m, 10s throttle) | implemented | `lib/features/home/widgets/trip_vibe_sheet.dart:467-552` | Also re-anchors a fallback origin to the first fix within 50m. |
| ROUTE-020 | Reroute reason banner (road-aware) | implemented | `lib/features/home/widgets/trip_vibe_sheet.dart:554-565`<br>`lib/features/navigation/route_models.dart:277-292` | Base copy then upgraded with new route's via-road; cleared if refetch empty. |
| ROUTE-021 | Arrival detection + confirm dialog (25m) | implemented | `lib/features/home/widgets/trip_vibe_sheet.dart:472-524`<br>`lib/features/navigation/route_models.dart:382-404` | Pin OR route end triggers; Keep going vs End; repeated prompts guarded. |
| ROUTE-022 | Navigation exit hygiene (sim/demo/route/follow) | implemented | `lib/features/navigation/route_providers.dart:203-218` | Single choke point used by every End/X control. |
| ROUTE-023 | ETA duration + arrival-clock formatting | implemented | `lib/features/navigation/route_models.dart:202-235`<br>`lib/features/home/widgets/trip_vibe_sheet.dart:693-783` | ETA refreshes from route data on position updates, no timer. |

### 2.6 Drive simulation & demo convoy (4 capabilities)

| ID | Capability | Status | Evidence (file:line) | Notes |
|---|---|---|---|---|
| DEMO-001 | On-device drive simulator | implemented | `lib/features/navigation/drive_simulator.dart:16-95`<br>`lib/features/navigation/route_providers.dart:11-18` | Synthetic fixes along route at 60 m/s / 800ms tick; stops on arrival or nav end. |
| DEMO-002 | Demo convoy pacers (Abhi, Bapu) | implemented | `lib/features/trips/data/demo_convoy_repository.dart:11-167`<br>`lib/features/home/widgets/trip_vibe_sheet.dart:61-104` | Scripted LivePositions with speed variance/arrival; entry from Vibe sheet 'Demo convoy'. |
| DEMO-003 | Canned Bhosari route fallback | implemented | `lib/features/trips/data/demo_bhosari_route.dart:5-47`<br>`lib/features/home/widgets/trip_vibe_sheet.dart:78-90` | Demo survives offline; SnackBar marks '(offline route)'. |
| DEMO-004 | Per-rider remaining chips in nav sheet | implemented | `lib/features/home/widgets/trip_vibe_sheet.dart:1325-1387`<br>`lib/features/navigation/drive_camera.dart:92-116` | Hidden when live data empty/stale; minutes from pacer speed. |

### 2.7 Trips, convoy & vibes (17 capabilities)

| ID | Capability | Status | Evidence (file:line) | Notes |
|---|---|---|---|---|
| TRIP-001 | Trip model + TRIP-XXXX join-code format | implemented | `lib/shared/models/trip.dart:5-63`<br>`lib/core/utils/join_code.dart:6-26` | Firestore-ready toMap/fromMap with tolerant date parse; join code single-sourced. |
| TRIP-002 | Create trip (repository + UI) | stub | `lib/features/trips/data/mock_trip_datasource.dart:62-106`<br>`lib/features/home/home_screen.dart:16-29` | Repository create works in-memory (code reservation, 3 retries, host member) but UI is CreateTripPlaceholderScreen. |
| TRIP-003 | Join trip by code (repository + UI) | stub | `lib/features/trips/data/mock_trip_datasource.dart:108-142`<br>`lib/features/home/home_screen.dart:31-44` | Repository validates format/demo-uid/capacity; UI is JoinTripPlaceholderScreen only. |
| TRIP-004 | Capacity cap (maxParticipants, default 5) | implemented | `lib/features/trips/data/mock_trip_datasource.dart:124-130,147-149`<br>`lib/shared/models/trip.dart:22` | Host counts toward cap; enforced only in mock repo. |
| TRIP-005 | Trip list from live mock stream + trip cards | implemented | `lib/features/trips/providers/trip_providers.dart:22-30`<br>`lib/features/trips/data/mock_trip_datasource.dart:42-54`<br>`lib/shared/widgets/trip_card.dart:8-84` | Non-mock repos fall back to an empty stream (Firestore swap TODO). |
| TRIP-006 | Share join code + navora:// text | implemented | `lib/features/home/providers/map_ui_providers.dart:123-126`<br>`lib/features/home/widgets/trip_vibe_sheet.dart:319-333` | Exact spec text with navora://join/<code>. |
| TRIP-007 | Deep-link handling for navora://join/<code> | missing | `android/app/src/main/AndroidManifest.xml:22-38`<br>`lib/core/utils/join_code.dart:8`<br>`docs/tripmesh-review-2026-10-08.md:35` | Text is generated but no intent-filter/parser/app_links dep exists; shared links cannot round-trip. |
| TRIP-008 | QR code for join code | missing | `pubspec.yaml:42` | qr_flutter dependency has zero imports in lib/ or test/. |
| TRIP-009 | Saved trips | partial | `lib/features/home/providers/map_ui_providers.dart:116-156`<br>`lib/features/home/widgets/trip_vibe_sheet.dart:139-140,334-348` | Persists a Set of trip ids + Save/Saved toggle; no saved list screen, sort or removal surface beyond the toggle. |
| TRIP-010 | Vibe sheet (trip summary, liveness chip, trip list) | implemented | `lib/features/home/widgets/trip_vibe_sheet.dart:24-398` | Peek 0.22 (nav 0.32), max 0.75. Liveness chip uses max(live.updatedAt, trip.createdAt) and greys >90s; createdAt fallback documented as NOT GPS age (TODO 121-124). |
| TRIP-011 | Live member positions (real pipeline) | stub | `lib/features/trips/data/mock_trip_datasource.dart:149-152`<br>`lib/features/trips/providers/trip_providers.dart:78-85`<br>`firestore.rules:41-47` | Mock watchLive yields [] forever; only DemoConvoyRepository streams. No Firestore live repo, no upload path, rules deny live reads. |
| TRIP-012 | Quick messages (model + send/display) | stub | `lib/shared/models/quick_message.dart:1-55` | Model/expiry/serialization only, 5 of 7 spec templates (TODO line 4); no repository, UI or message list. |
| TRIP-013 | Member vehicle type/label | implemented | `lib/shared/models/member.dart:5-34`<br>`lib/features/trips/data/mock_trip_datasource.dart:93-99` | Model + serialization + default 'Car'; no user-editable vehicle UI. |
| TRIP-014 | Host/leader semantics | partial | `lib/shared/models/member.dart:2`<br>`lib/features/trips/data/demo_convoy_repository.dart:43-62` | Role enum + host membership; no leader-follow camera, host-only actions, or leader election. |
| TRIP-015 | Trip lifecycle transitions (planning->active->completed) | stub | `lib/shared/models/trip.dart:5`<br>`lib/features/trips/data/mock_trip_datasource.dart:80-89` | Enum + default planning only; no start/end API or UI writes status. |
| TRIP-016 | Join preview, leave trip, privacy pause/unshare | missing | `lib/features/home/home_screen.dart:31-44`<br>`lib/shared/repositories/trip_repository.dart:5-19` | Repository interface has no leave/delete; P0 privacy banner + delete-on-unshare absent. |
| TRIP-017 | Trip vibe weather/AQI content | missing | `lib/features/home/widgets/trip_vibe_sheet.dart:24-33,285-300` | Sheet named after Maps' 'Local vibe' but contains convoy/trip data only. |

### 2.8 Auth & profile (3 capabilities)

| ID | Capability | Status | Evidence (file:line) | Notes |
|---|---|---|---|---|
| AUTH-001 | Mock auth (Google/Apple/email) + state stream | implemented | `lib/features/auth/data/mock_auth_datasource.dart:8-68`<br>`lib/features/auth/providers/auth_providers.dart:6-16` | All methods return 'mock-uid'; no network; drives drawer/avatar/You tab. |
| AUTH-002 | Firebase auth / Firestore integration | missing | `pubspec.yaml:38-40`<br>`lib/features/auth/providers/auth_providers.dart:6-11` | Deps present but zero imports in lib/, no google-services.json, AppConfig.mockMode read only by smoke test. |
| AUTH-003 | Sign-in / sign-out / profile UI | missing | `lib/features/home/widgets/trip_drawer.dart:20-36`<br>`lib/shared/repositories/auth_repository.dart:21` | No login screen; drawer prints 'Not signed in (mock mode)'; signOut never called. |

### 2.9 GPS tracking & permissions (8 capabilities)

| ID | Capability | Status | Evidence (file:line) | Notes |
|---|---|---|---|---|
| TRACK-001 | Once-per-install location permission prompt | implemented | `lib/features/home/tracking/startup_location_permission.dart:8,29-61`<br>`lib/features/home/tracking/location_permission.dart:12-77` | Flag written before prompting; legacy key migration; only soft 'denied' prompts. |
| TRACK-002 | Silent auto-start vs interactive request | implemented | `lib/features/home/tracking/tracking_controller.dart:11-60` | checkPermission only unless interactive; returns false without prompting. |
| TRACK-003 | Lifecycle gating (Explore + resumed only) | implemented | `lib/features/home/map_shell.dart:94-117` | Stops stream on tab switch/background (battery discipline). |
| TRACK-004 | Fix throttle (accuracy veto, heartbeat, 15m/5s, jitter) | implemented | `lib/features/home/tracking/fix_throttle.dart:7-20`<br>`lib/features/home/tracking/tracking_controller.dart:62-104` | Pure predicate with 15 boundary tests; OS distanceFilter 15. |
| TRACK-005 | Heading/speed/accuracy publishing rules | implemented | `lib/features/home/tracking/tracking_controller.dart:87-103` | Heading only speed>1 else course-made-good; speed null stopped; accuracy null when <=0. |
| TRACK-006 | One-shot locate FAB with timeout + settings escape | implemented | `lib/features/home/widgets/map_fabs.dart:41-125` | 3s bounded; deniedForever adds Settings action. |
| TRACK-007 | Background location during guidance | missing | `android/app/src/main/AndroidManifest.xml:7-9`<br>`lib/features/home/map_shell.dart:112-116` | Permissions declared but never requested/used in Dart; tracking stops when backgrounded. |
| TRACK-008 | Ongoing navigation notification service | partial | `android/app/src/main/kotlin/com/navora/navora/service/NavoraNavigationService.kt:16-70`<br>`android/app/src/main/kotlin/com/navora/navora/MainActivity.kt:64-80` | Service implemented but only started from the car MethodChannel path, which no Dart code calls - unreachable today. |

### 2.10 Android Auto (car face) (10 capabilities)

| ID | Capability | Status | Evidence (file:line) | Notes |
|---|---|---|---|---|
| AUTO-001 | Car App Service + navigation manifest declaration | implemented | `android/app/src/main/AndroidManifest.xml:46-64`<br>`android/app/src/main/kotlin/com/navora/navora/car/NavoraCarAppService.kt:11-20`<br>`android/app/build.gradle.kts:48-52` | androidx.car.app:app:1.7.0; automotive_app_desc + minCarApiLevel 1. |
| AUTO-002 | Car root screen (trips list, 6-row cap) | implemented | `android/app/src/main/kotlin/com/navora/navora/car/screens/NavoraRootScreen.kt:18-77` | PlaceListMapTemplate, empty state, resume row, Search + Demo actions. |
| AUTO-003 | Car guidance template (maneuver + ETA, no map surface) | implemented | `android/app/src/main/kotlin/com/navora/navora/car/screens/NavoraGuidanceScreen.kt:21-91` | NavigationTemplate with RoutingInfo + TravelEstimate, Mute/End actions; no live map Surface. |
| AUTO-004 | Car search template | stub | `android/app/src/main/kotlin/com/navora/navora/car/screens/NavoraSearchScreen.kt:37-69` | Echoes the submitted string as one row; real Photon results deferred (comment 42-47). |
| AUTO-005 | Dart<->Kotlin car bridge in production | stub | `lib/features/car/car_channel.dart:9-59`<br>`android/app/src/main/kotlin/com/navora/navora/MainActivity.kt:45-122` | Contract + native handlers exist and are contract-tested, but CarChannel is never instantiated in lib/ - no nav/trip data reaches the head unit in the real app. |
| AUTO-006 | Car command handling in Dart | missing | `android/app/src/main/kotlin/com/navora/navora/car/CarBridge.kt:24-29`<br>`lib/features/car/car_channel.dart:1-59` | Native posts selectTrip/search/startDemo/endNavigation/toggleMute on EventChannel 'navora/car/commands'; no Dart listener, so car actions are inert. |
| AUTO-007 | Car live map surface | missing | `android/app/src/main/kotlin/com/navora/navora/car/screens/NavoraGuidanceScreen.kt:22-24` | Explicitly phase 2c (native MapLibre SurfaceCallback); absent. |
| AUTO-008 | Car snapshot limits/validation mirrored both sides | implemented | `lib/features/car/car_navigation_snapshot.dart:6-70`<br>`android/app/src/main/kotlin/com/navora/navora/car/CarNavState.kt:15-54`<br>`test/car/car_channel_contract_test.dart:9-67` | 40-char titles, 120-char text, 6 trips, non-negative distances; contract test pins parity. |
| AUTO-009 | Car host validation restricted to Play allowlist | partial | `android/app/src/main/kotlin/com/navora/navora/car/NavoraCarAppService.kt:12-17` | ALLOW_ALL_HOSTS_VALIDATOR with TODO before Play submission. |
| AUTO-010 | CarPlay (iOS) | missing | `docs/superpowers/specs/2026-10-04-tripmesh-p0-design.md:107-111` | P0 spec wanted a flag-off skeleton; no CarPlay scene/entitlement in ios/. |

### 2.11 Offline behaviour (3 capabilities)

| ID | Capability | Status | Evidence (file:line) | Notes |
|---|---|---|---|---|
| OFFLINE-001 | Offline map regions / downloaded packs | missing | `docs/superpowers/specs/2026-10-08-maplibre-drive-mode-design.md:100,129` | No OfflineRegion API use; no download UI. MapLibre default tile cache only. |
| OFFLINE-002 | Graceful offline degradation (style, search, route, POI) | implemented | `lib/features/home/widgets/convoy_map.dart:329-331,1076-1100`<br>`lib/features/navigation/routing_repository.dart:401-437`<br>`lib/features/home/places/places_repository.dart:64-69` | Style retry card, [] search/POI, no-route + Retry; never throws to UI. |
| OFFLINE-003 | Explicit offline mode indicator + queued writes | missing | `lib/features/home/widgets/trip_vibe_sheet.dart:285-300` | Only the 90s liveness chip greys; no offline banner, no write queue (charter improvement candidates). |

### 2.12 Platform, settings & i18n (5 capabilities)

| ID | Capability | Status | Evidence (file:line) | Notes |
|---|---|---|---|---|
| INFRA-001 | Telemetry sink (never-throw) | partial | `lib/shared/services/telemetry.dart:8-27`<br>`lib/features/navigation/routing_repository.dart:411-416`<br>`lib/features/home/places/places_repository.dart:96-102,144-150` | Only route_fetch + place_search events; sink is debugPrint, no persisting backend; no trip/convoy/nav events. |
| INFRA-002 | Local persistence surface | partial | `lib/features/home/providers/map_ui_providers.dart:83,117,128-156`<br>`lib/features/home/tracking/location_permission.dart:12` | Three prefs keys only (map style, saved ids, prompted flag). No settings/trip cache/search history. |
| INFRA-003 | Settings screen | missing | `lib/features/home/widgets/trip_drawer.dart:28-95` | Drawer has auth line, Create/Join, recent trips only; no units/theme/voice/privacy/offline settings. |
| INFRA-004 | App router / deep-link routing (go_router) | missing | `pubspec.yaml:41`<br>`lib/app.dart:10-24` | go_router dependency unused; MaterialApp home only, no named routes. |
| INFRA-005 | Internationalisation | missing | `pubspec.yaml:24-52` | No flutter_localizations/intl; all strings hardcoded English. |

### 2.13 Test & quality infrastructure (6 capabilities)

| ID | Capability | Status | Evidence (file:line) | Notes |
|---|---|---|---|---|
| TEST-001 | Unit/widget test suite | implemented | `test/` | 40 test files / 273 tests, all pass at HEAD. |
| TEST-002 | Static analysis gate | implemented | `analysis_options.yaml:10`<br>`pubspec.yaml:55-56` | flutter_lints 6; flutter analyze reports no issues. |
| TEST-003 | Test that navigation state is pushed to Android Auto | stub | `test/car/car_channel_contract_test.dart:69-129` | Contract/shape tests only; nothing verifies app->car wiring (which does not exist). |
| TEST-004 | Maestro black-box journeys | implemented | `maestro/README.md:1-60`<br>`maestro/config.yaml:1-2` | 6 journeys (smoke launch/create/join, regression search/navigate/demo); smoke create/join only open placeholders; search flow is wip-tagged. |
| TEST-005 | Integration tests / golden screenshots | missing | `.superpowers/sdd/2026-10-08-navora-gmaps-parity-remaining/progress.md:41` | Explicitly deferred; no integration_test/ directory. |
| TEST-006 | Android JVM tests for car templates | implemented | `android/app/src/test/java/com/navora/navora/car/CarNavStateTest.kt:8-69`<br>`android/app/build.gradle.kts:53` | Validation, trip cap, maneuver mapping, distance units. |

### 2.14 Accessibility (2 capabilities)

| ID | Capability | Status | Evidence (file:line) | Notes |
|---|---|---|---|---|
| A11Y-001 | 48dp targets + Semantics on interactive controls | implemented | `lib/features/home/widgets/nav_banner.dart:150-188`<br>`lib/features/home/widgets/map_fabs.dart:166-189`<br>`lib/features/home/widgets/trip_vibe_sheet.dart:1277-1323` | Broad and test-enforced in places (guidance_chrome_test, nav_ops_menu_test). |
| A11Y-002 | Text-scaling / large-font verification | missing | `lib/app.dart:10-24` | No textScaler tests or goldens; charter requires scaling safety for new surface. |

---

## 3. Architecture map

### 3.1 Directory -> responsibility (current file sizes)

| Path | Lines | Responsibility |
|---|---|---|
| `lib/main.dart` | 7 | `ProviderScope` + `NavoraApp` root. |
| `lib/app.dart` | 27 | `MaterialApp`, `ThemeMode.dark`, M3 teal seed, `home: HomeScreen`. No router. |
| `lib/core/config/app_config.dart` | 7 | `AppConfig.mockMode = true`. **Read only by `test/smoke_test.dart`** - production code never consults it. |
| `lib/core/utils/` | 67 | `join_code.dart` (TRIP-XXXX generator + regex), `firestore_date.dart` (tolerant date parse), `eta_label.dart` (straight-line label). |
| `lib/features/auth/` | 84 | `MockAuthDataSource` implementing `AuthRepository`; `authRepositoryProvider` / `authStateProvider`. No Firebase. |
| `lib/features/home/home_screen.dart` | 44 | Shell entry + `CreateTripPlaceholderScreen` / `JoinTripPlaceholderScreen` (16-44). |
| `lib/features/home/map_shell.dart` | 527 | The scaffold: drawer + bottom nav, stack composition (search, dropdown, banner, chips, FABs, speed/recenter, style FAB, vibe sheet), tracking lifecycle, startup permission, You/Contribute overlays, dead route-error line. |
| `lib/features/home/map/map_tiles.dart` | 38 | `MapStyle` enum, style URLs, Esri overlay template, attribution string, `esriTileUrl`. |
| `lib/features/home/places/` | 406 | `PhotonRepository` + `SearchCache`; `PlacesRepository` (Overpass + Nominatim); `place_poi.dart` tag->kind + parser; `geocode_repository.dart` Nominatim parser. |
| `lib/features/home/providers/map_ui_providers.dart` | 199 | 20 Riverpod providers (camera/follow, search, style, saved trips, avatar, traffic flag, focus nonce) + prefs helpers. |
| `lib/features/home/tracking/` | 279 | `location_permission.dart` (once-per-install prompt, auto-center), `startup_location_permission.dart`, `fix_throttle.dart` (pure gate), `tracking_controller.dart` (stream + publish). |
| `lib/features/home/widgets/convoy_map.dart` | 1,159 | MapLibre canvas: style lifecycle, satellite overlay, symbol/circle/line reconciliation, nav images, POI gating, tap routing, camera follow/drive, attribution, style retry card, test placeholder. |
| `lib/features/home/widgets/nav_banner.dart` | 467 | `NavHeaderBanner` (green guidance card, Then-strip, lanes, shields, dots) + legacy `NavBanner`. |
| `lib/features/home/widgets/map_fabs.dart` | 393 | Locate/directions FABs, drive control stack, `ReportSheet` stub, `NavSpeedPill`. |
| `lib/features/home/widgets/maps_search_bar.dart` | 179 | Search field, 600 ms debounce, Photon->Nominatim seam, voice stub, avatar. |
| `lib/features/home/widgets/trip_vibe_sheet.dart` | 1,387 | `TripVibeSheet` (explore mode) + `_RouteSection` preview/guidance + mode tabs + route prefs + waypoint chips + nav ops menu + pacer chips. |
| `lib/features/home/widgets/` (others) | 284 | `trip_drawer` (auth line, create/join, recent), `trip_nav_bar` (Explore/You/Contribute), `assist_chips` (stubs), `route_itinerary_sheet`. |
| `lib/features/navigation/route_models.dart` | 404 | Pure route/step/lane model, OSRM parser, instruction text, formatting, reroute copy, arrival predicate. |
| `lib/features/navigation/routing_repository.dart` | 438 | HTTP routing: OSRM drive + FOSSGIS bike/foot, alternates, waypoints, telemetry; dead Valhalla/OSRM legacy parsers. |
| `lib/features/navigation/route_providers.dart` | 269 | Route state machine: endpoints, mode, waypoints, `routesProvider`, `modeEtasProvider`, selection, reroute guard, `exitNavigation`, dead legacy providers. |
| `lib/features/navigation/drive_camera.dart` | 116 | Pure camera math (smoothing, zoom-by-speed, ahead point, throttle, bearings, remaining distance). |
| `lib/features/navigation/drive_simulator.dart` | 123 | Timer-driven synthetic GPS along the loaded route. |
| `lib/features/navigation/route_icons.dart` | 58 | Maneuver + lane indication -> Material icon mapping. |
| `lib/features/trips/data/` | 382 | `MockTripDataSource` (create/join/capacity/join-code reservation), `DemoConvoyRepository` (2 scripted pacers), `demo_bhosari_route.dart`. |
| `lib/features/trips/providers/trip_providers.dart` | 85 | Trip repository/streams, member counts, user trip ids, live positions. |
| `lib/features/car/` | 133 | `CarChannel` (MethodChannel `navora/car`) + `CarNavigationSnapshot` (car-safe payload). **Not instantiated by any provider or widget.** |
| `lib/shared/models/` | 216 | Trip, Member, LivePosition, QuickMessage (plain Dart, serializable). |
| `lib/shared/repositories/` | 43 | `AuthRepository`, `TripRepository` interfaces (Firebase-unaware). |
| `lib/shared/services/telemetry.dart` | 27 | Never-throw `Telemetry.event` sink (debugPrint default). |
| `lib/shared/widgets/trip_card.dart` | 84 | Trip summary card + date formatting. |
| `android/app/src/main/kotlin/.../MainActivity.kt` | 130 | Phone activity; MethodChannel + EventChannel bridge; starts foreground service. |
| `android/app/src/main/kotlin/.../car/` | 456 | Car App Service, session, root/search/guidance screens, `CarNavState` snapshot, `CarBridge` contract. |
| `android/app/src/main/kotlin/.../service/NavoraNavigationService.kt` | 70 | Ongoing navigation notification (foreground service, location type). |

### 3.2 State management (Riverpod, 49 providers)

| Group | Providers | Notes |
|---|---|---|
| Map/camera/UI (`map_ui_providers.dart`) | `navIndex`, `searchQuery`, `selectedTripId`, `mapFollowMode`, `myPosition`, `myAccuracyM`, `myHeadingDeg`, `nearbyPois`, `searchResults`, `searching`, `searchFocus`, `mapStyle`, `mapNative`, `mySpeedMps`, `mapMuted`, `compassResetNonce`, `savedTripIds`, `showTraffic`, `drivingAvatar`, `searchFieldFocusNonce` | Mostly `StateProvider` (legacy import `flutter_riverpod/legacy.dart`); `mapNative` is the test seam. |
| Navigation (`route_providers.dart`) | `driveSimulator`, `simulating`, `routingRepository`, `routeOrigin`, `routeDestination`, `navigating`, `selectedRouteIndex`, `lastRerouteAt`, `routeNotice`, `arrivalAskedFor`, `routeMode`, `avoidTolls`, `avoidHighways`, `waypoints`, `routes` (Future), `modeEtas` (Future), `routeProvider` (Future), `activeRoute`*, `routeLoading`*, `routeError`* | *legacy/dead (see 3.4). `routesProvider` is the single source for preview + map + guidance. |
| Trips (`trip_providers.dart`) | `demoRepository`, `tripRepository`, `watchTrips` (Stream), `tripMembers` (family), `tripMemberCounts`, `userTripIds` (family), `livePositions` (family Stream) | Downcasts to `MockTripDataSource` live in this one file by design. |
| Auth (`auth_providers.dart`) | `authRepository`, `authState` (Stream) | Mock only. |

### 3.3 Platform channels (Dart <-> Android)

| Channel | Dart side | Native side | Payload | Status |
|---|---|---|---|---|
| `MethodChannel('navora/car')` methods `updateNavigation`, `clearNavigation`, `updateTrips`, `getState` | `lib/features/car/car_channel.dart:9-59` | `MainActivity.kt:48-108` -> `CarNavState` + service intents | destination/maneuver/road/distanceM/durationS/stepM, titles | **Native complete; Dart caller absent.** |
| `EventChannel('navora/car/commands')` | none | `MainActivity.kt:110-122` polls `CarNavState.postCarCommand` every 1 s | `{command, arg, atMs}` | **No Dart listener** - car taps go nowhere. |
| `NavoraNavigationService` (no channel) | driven only by car method calls | `NavoraNavigationService.kt:16-70` | ongoing notification | Unreachable from phone guidance. |

Manifest facts: permissions `INTERNET`, `ACCESS_FINE/COARSE_LOCATION`, `ACCESS_BACKGROUND_LOCATION`, `FOREGROUND_SERVICE`,
`FOREGROUND_SERVICE_LOCATION`, `POST_NOTIFICATIONS`, `ACCESS_NETWORK_STATE`, `WAKE_LOCK`
(`android/app/src/main/AndroidManifest.xml:2-12`); car metadata + `NavoraCarAppService` with NAVIGATION category
(`:46-58`); `NavoraNavigationService` with `foregroundServiceType="location"` (`:60-64`). **No `navora://` intent-filter exists.**

### 3.4 Data flow (as wired today)

```
MapShell (lifecycle owner)
  |-- TrackingController --> myPosition/accuracy/heading/speed providers
  |-- DriveSimulator  --> same providers (synthetic, while demoing)
  |-- ConvoyMap (MapLibre) <-- map/follow/style/route/member/POI providers
  |-- MapsSearchBar --> PlacesRepository.searchPhoton / searchPlaces --> searchResults
  |-- TripVibeSheet --> _RouteSection --> routesProvider --> RoutingRepository.fetchRoutesForMode --> OSRM hosts
  |                        |--> navigation listeners: reroute (50 m / 10 s) + arrival (25 m) + notice refresh
  |-- NavHeaderBanner <-- routeProvider + myPosition + navigating
  |-- MapFabs / SpeedPill / Recenter <-- navigating, follow, speed

Car path (intended but broken):
_RouteSection --X--> CarChannel.updateNavigation --X--> MainActivity --X--> CarNavState --> Car screens
```

### 3.5 Dead / duplicate code the parity plan must not revive accidentally

| Item | Evidence | Why it matters |
|---|---|---|
| Legacy `NavBanner` + `_RouteErrorLine` + `activeRouteProvider`/`routeLoading`/`routeError` + `fetchRoute(Ref)` | `lib/features/home/widgets/nav_banner.dart:408-467`, `lib/features/home/map_shell.dart:183,304-341`, `lib/features/navigation/route_providers.dart:220-259` | Nothing writes `activeRouteProvider` in production, so both widgets always render `SizedBox.shrink`. `_RouteErrorLine` is therefore dead UI; do not extend it. |
| Valhalla primary + OSRM fallback (`getRoute`, `_fetchValhalla`, `_fetchOsrm`, `parseValhallaRoute`, `parseOsrmRouteResult`, `decodePolyline(precision:6)`) | `lib/features/navigation/routing_repository.dart:73-109,129-309` | Exercised only by tests; the app routes exclusively through `fetchRoutesForMode`. Two parser stacks = future drift risk. |
| `FollowMode.convoy` | `lib/features/home/providers/map_ui_providers.dart:11` | Declared, never set; any consumer assuming it works is wrong. |
| `AppConfig.mockMode` | `lib/core/config/app_config.dart:5-6` | Intent flag only; mock wiring is hardcoded in providers, so toggling it does nothing. |
| Unused deps: `flutter_map`, `go_router`, `qr_flutter`, `url_launcher` | `pubspec.yaml:41-45`; zero imports in `lib/` (url_launcher only in dead `openExternalDirections`, `map_fabs.dart:150-164`) | Parity work that adds map layers must use MapLibre, not `flutter_map`. |
| `MockTripDataSource.watchLive` returning `[]` | `lib/features/trips/data/mock_trip_datasource.dart:149-152` | Any consumer treating empty as stale is a bug; comments say empty = unknown. |

---

## 4. Free-service dependencies and their limits

All network access is keyless. Endpoints are centralised in three files: `map_tiles.dart`, `routing_repository.dart`,
`places_repository.dart`/`photon_repository.dart`. Published limits below come from the repo's own research documents
(quoted for traceability), not from taste.

| Service | Endpoint in code | Used by | Published limit / policy | In-code protection | Failure degradation |
|---|---|---|---|---|---|
| **OpenFreeMap** (vector tiles + styles) | `tiles.openfreemap.org/styles/liberty`, `/styles/dark` (`map_tiles.dart:11-14`) | All map rendering | Unlimited, commercial allowed, attribution required (`TILE_PROVIDERS_RESEARCH.md:192-199`) | Style cache inside MapLibre; attribution overlay always drawn (`convoy_map.dart:1063-1075`) | 12 s watchdog -> retry card; map keeps last style or labels-only (`convoy_map.dart:230-235,1076-1100`) |
| **Esri World Imagery** (satellite overlay) | `server.arcgisonline.com/.../World_Imagery/MapServer/tile/{z}/{y}/{x}` (`map_tiles.dart:20-22`) | Satellite style only | Free **non-commercial only**; commercial needs ArcGIS license (`TILE_PROVIDERS_RESEARCH.md:263-288`) | Behind explicit style switcher, never default (`map_tiles.dart:17-19`); overlay added per style load (`convoy_map.dart:315-332`) | Silently skipped -> labelled vector map still works (`convoy_map.dart:329-331`) |
| **OSRM demo** (drive) | `router.project-osrm.org/route/v1/driving/...` (`routing_repository.dart:294-298,342-351`) | Drive routes, alternates, waypoints, preview, guidance, ETA tabs | ~1 req/s fair use (`ROUTING_API_RESEARCH.md:31,49`) | 10 s timeout; alternates requested in one call; per-mode dedup of the drive fetch (`route_providers.dart:131-138`) | `[]` -> 'No route found - check connection' + Retry (`routing_repository.dart:405-437`, `trip_vibe_sheet.dart:952-970`) |
| **FOSSGIS OSRM** (bike/foot) | `routing.openstreetmap.de/routed-bike / routed-foot/route/v1/driving/...` (`routing_repository.dart:385-394`) | Bike/foot routes + their tab ETAs | ~1 req/sec per instance, 3 instances (`ROUTING_API_RESEARCH.md:49-57`) | Bike+foot fired in parallel once per endpoint change (`route_providers.dart:139-159`); mode switch resets selection, refetches | Per-mode null -> tab shows bare mode name (`trip_vibe_sheet.dart:1006-1011`) |
| **Valhalla** | `valhalla1.openstreetmap.de/route` (`routing_repository.dart:233`) | **Dead path only** (`getRoute`); no UI caller | Fair use; `X-Client-Id` advised (`ROUTING_API_RESEARCH.md:161-164`) | 12 s timeout; JSON parse guarded | Not reachable from UI; tests only |
| **Photon** | `photon.komoot.io/api` (`photon_repository.dart:13`) | Search autocomplete | Fair use, built for search-as-you-type (`geocoding-research-report.md:134-152`) | Min 3 chars, 600 ms debounce, 10 min TTL cache, stale-token drop, 8 s timeout, UA (`photon_repository.dart:20-52`, `maps_search_bar.dart:82-107`) | `[]`, then Nominatim fallback (`maps_search_bar.dart:36-43`) |
| **Nominatim** | `nominatim.openstreetmap.org/search` (`places_repository.dart:18`) | Fallback geocoder | **Absolute max 1 req/s** across all app users; UA required (`geocoding-research-report.md:62-83`) | Only reached when Photon empty; 8 s timeout; results cached by same SearchCache (`maps_search_bar.dart:44-46`) | `[]` -> empty dropdown, never an error |
| **Overpass API** | `overpass-api.de/api/interpreter` (`places_repository.dart:17`) | Nearby POI pins | Fair use, no hard cap (`geocoding-research-report.md:51`) | z>=14 gate, 700 ms debounce, 250 m + 0.5 z distance gate, 60-result cap, 10 s timeout, UA (`convoy_map.dart:423-453`, `places_repository.dart:26-70`) | `[]`; existing pins are kept if a later fetch is empty (`convoy_map.dart:448-450`) |
| **OSM website** (share links) | `openstreetmap.org/?mlat=...#map=` (`trip_vibe_sheet.dart:252-268,886-905`) | Share place/route | No API; plain URL | try/catch around `Share.share` | Silent no-op when no share target |
| **Google Maps deep link** | `google.com/maps/dir/?api=1&destination=...` (`map_fabs.dart:12-28`) | Legacy external fallback helper | Free link, no key | Not wired to UI (`map_fabs.dart:146-149`); in-app routing is primary | n/a (unreachable) |
| **Firebase Spark** (deps only) | none - no init/import | Not used | 50k reads/day, 20k writes/day, **no Cloud Functions** (`docs/free-backend-research.md:28-54`) | n/a | n/a. This is the ceiling once real live positions land: the P0 design already predicts read limits at 5 vehicles (`...p0-design.md:118`). |

### 4.1 Fair-use safety net present in code

- Search: 3-char minimum, 600 ms debounce, token guard, 10 min TTL cache, Photon-first (Nominatim only on empty).
- POI: zoom gate, debounce, movement gate, hard result cap.
- Routing: one request per endpoint change per mode, drive dedup across preview/ETA tabs, 10-12 s timeouts.
- All calls construct `User-Agent: Navora/1.0 (...)` (`routing_repository.dart:234`, `photon_repository.dart:42`,
  `places_repository.dart:57,107`).

### 4.2 Fair-use gaps (documented, not fixed)

- No global request scheduler or in-flight cancellation: rapid stop edits or mode flips can still exceed ~1 req/s.
  Prior review deferred it explicitly (`.superpowers/sdd/2026-10-08-navora-gmaps-parity-remaining/progress.md:50`).
- `modeEtasProvider` issues bike+foot in parallel (`route_providers.dart:139-159`); the 2026-10-10 ledger deferred
  staggering (`.../2026-10-10-navora-maps-parity/progress.md:42`).
- OSRM/Valhalla expose no live traffic, tolls or speed limits. Any parity feature needing them must either find another
  free source or render an honest empty state (charter constraint 2).
- Esri satellite is non-commercial: if Navora is ever distributed commercially, this row needs a different provider
  (`TILE_PROVIDERS_RESEARCH.md:284-288`).

---

## 5. Test coverage per area (baseline: 40 files, 273 tests, all green)

| Area | Test files | What is asserted | What is NOT asserted |
|---|---|---|---|
| Map / styles | `convoy_map_test`, `convoy_pins_test`, `map_style_test`, `map_tiles_test`, `map_shell_test`, `map_ui_providers_test` | Placeholder canvas + attribution + FABs pump; destination tap semantics; deterministic member offsets; pin color/caption/arrow PNG bytes; style persistence round-trip/default/unknown; style URL + Esri template; shell stacks search over map; ETA-label formatting | Native MapLibre rendering/tiles/style load (platform view cannot pump); satellite overlay actually added; gesture/tilt on device; **no fit-bounds test because the feature is absent**; no golden/composition tests |
| Search / places | `maps_search_test`, `photon_test`, `geocode_test`, `place_poi_test` | Cache-hit avoids HTTP; Photon wins and Nominatim untouched; empty Photon falls back and caches; empty results never cached; parser edge cases; debounce/semantics of bar; assist chips render | Live-server quality/rate-limit behaviour; viewport bias (absent); search history (absent); dropdown interaction against a real IME |
| Routing | `routing_test`, `route_models_test`, `route_option_meta_test`, `multimode_routes_test`, `route_endpoints_test`, `nav_sheet_test`, `route_providers_test` (legacy stack) | OSRM parse/geometry/steps; instruction wording; alternates cap 3; bike/foot path prefixes; waypoint insertion + cap 3; `[]` on failure; endpoint reset/swap; mode-tab labels; reason/toll/via copy; reroute throttle + notice; arrival confirm; start/stop; retry refetch | Live OSRM/FOSSGIS responses; transit (absent); avoid-prefs actually filtering (stub); **the known mode-blind Drive ETA bug is untested**; offline route cache (absent) |
| Guidance chrome | `nav_banner_test`, `itinerary_test`, `guidance_chrome_test`, `nav_ops_menu_test`, `reroute_reason_test` | Banner hidden without route; maneuver text; Then-strip present/hidden on final step/not navigating; expand preserves collapse on directions open; itinerary lists steps; speed pill 0/known/hidden; recenter visible +/-48dp; report sheet opens; ops rows order/48dp/toggled semantics; traffic/satellite/avatar rows | Voice (absent); traffic overlay (stub); per-device visual layout (recenter offset 384 explicitly unverified); banner typography at large text scale |
| Camera / simulation | `drive_camera_test`, `drive_simulation_test`, `demo_convoy_journey_test`, `nav_sheet_test` (sim), `demo_convoy_test` | Heading smoothing wrap; zoom curve monotonic/clamps; ahead-point metres; update throttle; bearing helpers; remaining distance; simulated drive moves banner/arrival; demo pacers advance/arrive/dispose; exit leaves no residue | Real GPS jitter on device; demo timing at real speed; visual camera quality (tilt/bearing) |
| Trips / convoy | `mock_trip_test`, `trip_model_test`, `join_code_test`, `trip_card_test`, `watch_trips_test`, `saved_trips_test` | Create reserves code/retries/capacity/full/demo-uid denial; join validation; model round-trips incl. Firestore timestamps; join-code regex/uniqueness; card rendering; stream emits after create; saved ids persist | Create/join **UI** (placeholder screens only); real backend; quick messages UI (absent); live positions (mock `[]`); leave/unshare (absent) |
| Auth | `mock_auth_test` | Google/Apple/email mock sign-in; sign-out clears; watchUser order; provider default | Firebase path (absent); any auth UI (absent) |
| Tracking | `fix_throttle_test`, `location_permission_test`, `startup_location_permission_test` | 15 throttle boundary cases; permission asked once/deniedForever/granted; prefs round-trip; auto-center only first fix | Background tracking (absent); device GPS stream; lifecycle on real devices |
| Android Auto | `car_channel_contract_test` (Dart), `CarNavStateTest.kt` (JVM) | Contract names/keys/limits parity; invalid payload rejection; title sanitization/dedupe/cap; method calls return false with no host; native validation/maneuver mapping/unit switch | **No test and no code for app->car wiring**; DHU/on-device template rendering; live map surface (absent); car command round-trip |
| Telemetry / boot | `telemetry_test`, `smoke_test` | route_fetch ok/fail events; place_search; throwing sink never breaks; Photon not logged as ok; app boots in mock mode | Event coverage beyond 3 types; any sink persistence |
| Offline | none dedicated | Degradation paths are exercised indirectly (routing failure, style retry, POI empty) | Offline packs/regions (absent); queued writes (absent); explicit offline indicator (absent) |
| A11y | `guidance_chrome_test`, `nav_ops_menu_test` (partial) | 48dp boxes for recenter/report/ops rows; semantics labels on major controls | Global audit, text scaling, contrast, TalkBack journeys |
| E2E | `maestro/` (6 journeys) | Journey definitions exist (smoke launch/create/join, regression search/navigate/demo) | **Not executed in this baseline** (needs a booted device); smoke create/join only open placeholder screens; the search flow is `wip`-tagged |

### 5.1 Deferred / accepted items inherited from prior waves (parity must plan around them)

From `.superpowers/sdd/2026-10-10-navora-maps-navigation-parity/progress.md` and `final-fix-report.md`:

- **Known bug, still open:** mode-blind drive ETA - with Bike/Foot selected, the Drive tab displays that mode's ETA because
  `modeEtasProvider` reuses `routesProvider.first` (`progress.md:51`, `lib/features/navigation/route_providers.dart:131-138`).
- Recenter pill uses a magic `bottom: 384` offset; visual device check owed (`final-fix-report.md:55-57`).
- No debounce/staggering beyond the drive dedup for OSRM request bursts (`progress.md:42`, `final-fix-report.md:65-67`).
- Then-strip hidden-when-expanded test skipped; satellite-off-restore-previous-style not done (`final-fix-report.md:63-67`).
- ReportSheet 48dp verified by test, but real-device density check owed (`progress.md:34`).

From `.superpowers/sdd/2026-10-08-navora-gmaps-parity-remaining/progress.md`:

- Goldens + `integration_test` deferred ('needs device/GPU fonts'); navigate flow pinned by widget tests only (`:41`).
- No shared last-request timestamp / request cancel for >1 rps bursts; late search responses (`:50`).
- POI 10px pin discoverability beyond the 48dp hit box (`:51`).
- `openExternalDirections` + `url_launcher` kept as harmless dead code; dark-tile-provider and satellite-attribution-scrim
  polish deferred (`:52-54`) - the dark provider question is now resolved by OpenFreeMap, the dead helper still exists.

From `docs/ANDROID_AUTO.md` §3 and `docs/superpowers/specs/2026-10-08-maplibre-drive-mode-design.md` §10:

- Car: no live map Surface, search echoes the query, `CarNavState` refresh action-driven, ALLOW_ALL host validator
  (`docs/ANDROID_AUTO.md:32-43`).
- Drive mode non-goals: posted speed limits, voice guidance, offline regions, satellite tilt, trip progress bar
  (`...maplibre-drive-mode-design.md:127-131`).

From `docs/tripmesh-review-2026-10-08.md` §3-4 (still true on HEAD unless a capability row says otherwise):

- ETA chip is fake straight-line 12.5 km (`lib/features/home/widgets/assist_chips.dart:51-52`); all assist chips are stubs.
- No deep-link handler; `GOOGLE_MAPS_KEY_*` placeholders in `.env.example` contradict the keyless reality; `go_router`/`qr_flutter`
  unused; README is the stock Flutter template.

---

## 6. Quality risks a parity wave must not regress

Derived from the parity plan Review Focus (`docs/superpowers/plans/2026-10-10-navora-maps-navigation-parity.md:22-28`)
**plus** code realities found while auditing. These are the regressions that would silently break working behaviour:

1. **Route-index desync.** Any new consumer of the selected route must clamp (`selectedRouteIndexProvider`),
   as every current reader does (`convoy_map.dart:488-491,751-753`; `trip_vibe_sheet.dart:456-460`). A refetch can return
   fewer alternates than the stored index.
2. **Split selection.** Alternates are selected in three places (map pill, map line, sheet ChoiceChip) that must all write
   `selectedRouteIndexProvider`; a fourth surface wired to local state would silently desynchronise.
3. **Navigation-only chrome leaking into explore mode.** Speed pill, Re-center, ops menu, media/report rows are gated on
   `navigatingProvider` (`map_shell.dart:199-215`, `map_fabs.dart:196-228`, `trip_vibe_sheet.dart:280-284`).
4. **Two ETA implementations.** Map pill, option card and footer must keep using the `route_models.dart` formatters
   (`routePillLabel`, `formatLongDuration`, `formatArrivalTime`, `routeReasonText`); separate math is how ETA drift started.
5. **Sheet gesture traps.** The vibe sheet is a `DraggableScrollableSheet` with one `SingleChildScrollView`
   (`trip_vibe_sheet.dart:148-164`); new rows must not add nested scrollables.
6. **Annotation lifecycle vs style resets.** `_syncSymbols` reconciles by stable key and reaps surplus; a style change wipes
   native annotations and runtime images, so handles are cleared and rebuilt on load (`convoy_map.dart:983-1001,817-834`).
   New layers (e.g. POI categories, traffic) must follow this pattern or they vanish after a style switch.
7. **Per-frame rebuild cost.** `ConvoyMap.build` schedules `_syncSymbols()` in a post-frame callback on every watched
   provider change (`convoy_map.dart:1003-1019`) and `_syncSymbols` re-upserts every annotation. Adding traffic/POI detail
   layers multiplies that work; keep polling/rebuild gates.
8. **Guidance logic lives in a widget.** Reroute + arrival listeners are inside `_RouteSection.build`
   (`trip_vibe_sheet.dart:467-565`); they only run while the route section is mounted. Refactors that hide the sheet while
   guiding would silently disable reroute/arrival - move the listeners to a provider/controller if that changes.
9. **Single navigation-exit choke point.** Every End/X path must call `exitNavigation`
   (`route_providers.dart:203-218`; used at `nav_banner.dart:178`, `trip_vibe_sheet.dart:509,660,743`). A new exit that only
   clears `navigatingProvider` leaves demo timers and route lines behind.
10. **No fabricated data.** Toll is always null, traffic is a pure flag, avoid-prefs are labelled non-functional
    (`route_models.dart:294-301`, `map_ui_providers.dart:181-185`, `trip_vibe_sheet.dart:1092-1096`). Introducing real tolls/traffic
    requires a real free source; otherwise keep the honest empty state.
11. **Zero-cost / keyless.** No API key may be added (charter §3.1). Esri satellite is non-commercial; making Navora a
    commercial build would require replacing it, not silently shipping it.
12. **Android Auto contract mirror.** Dart `CarNavigationSnapshot` and Kotlin `CarBridge`/`CarNavState` must stay in sync
    (40-char titles, 120-char text, 6 trips, non-negative distances); both sides have tests pinning it. Wiring the bridge
    must not bypass validation - and the nav-mode transitions must call it or the car face freezes.
13. **Tracking discipline.** Tracking only on Explore + resumed (`map_shell.dart:94-117`); throttle boundaries are strict
    (`fix_throttle.dart:7-20`). A parity feature that starts a second position listener or writes un-throttled positions
    breaks both battery behaviour and the documented write budget.
14. **Test gate.** 273 tests + clean analyze is the baseline; every parity task must keep it green (charter §7).

---

## 7. Reproduce this baseline

```bash
cd /home/vipul/Project/Navora
git checkout feat/navora-organicmaps-parity
export PATH=/home/vipul/flutter/bin:$PATH
flutter pub get
flutter analyze          # -> No issues found!
flutter test             # -> 273 passed, 0 failed
python3 -c "import json;d=json.load(open('.rea/work/navora/navora-capabilities.json'));print(d['counts'])"
```

---

## Appendix A - Method and negative searches

Method: read every file under `lib/` (49 files / 7,932 lines), every `test/` file list and test name, all 725 lines of
Android Kotlin, `pubspec.yaml`, `AndroidManifest.xml`, `firestore.rules`, `analysis_options.yaml`, and the plan/spec/SDD
ledgers listed below. For each capability row, evidence is the exact `path:line` where the behaviour is created, gated, or
proven absent. No capability was inferred from a plan.

Negative searches (bounded - what was looked for and not found):

| Searched for | Result | Evidence |
|---|---|---|
| `fitBounds` / visible-region framing | absent | grep over `lib/` - only `animateCamera(newCameraPosition)` in `convoy_map.dart:349-375` |
| `onMapLongPress` / long-press pin | absent | `convoy_map.dart:288-298` wires symbol+line taps only |
| `CarChannel(` instantiation outside tests | absent | grep: matches only `car_channel.dart` definition and `test/car/car_channel_contract_test.dart` |
| EventChannel `navora/car/commands` listener in Dart | absent | no `EventChannel` use in `lib/`; only Kotlin `MainActivity.kt:110-122` |
| `navora://` intent-filter / app_links / uni_links | absent | `AndroidManifest.xml:34-37` has only LAUNCHER filter; grep over `lib/` has no link package |
| TTS / speech package | absent | `pubspec.yaml:28-50`; mic buttons are stubs (`map_fabs.dart:232-238`) |
| `OfflineRegion` / tile-pack download | absent | grep over `lib/`; design doc lists as phase 2 (`maplibre-drive-mode-design.md:100`) |
| Firebase init / `Firebase.initializeApp` | absent | no `import 'package:firebase*'` in `lib/`; no `google-services.json` |
| `integration_test/`, `assets/` | absent | filesystem check at repo root |
| Settings page / preference screen | absent | only 3 prefs keys exist (`map_ui_providers.dart:83,117`, `location_permission.dart:12`) |
| Saved-trips list view | absent | `savedTripIdsProvider` is consumed only as a boolean in the vibe sheet (`trip_vibe_sheet.dart:139-140`) |
| Quick-message repository/UI | absent | only the model file exists (`lib/shared/models/quick_message.dart`) |
| `FollowMode.convoy` writer | absent | grep: the enum value appears only in its declaration |
| `AppConfig.mockMode` reader in app code | absent | grep: only `lib/core/config/app_config.dart` + `test/smoke_test.dart` |
| Traffic data source | absent | traffic is a state flag + coming-soon SnackBar (`map_ui_providers.dart:181-185`) |
| Speed-limit / maxspeed lookup | absent | design non-goal (`maplibre-drive-mode-design.md:30`) |

Evidence documents read (intent, not proof of implementation): `docs/superpowers/specs/*`,
`docs/superpowers/plans/2026-10-10-navora-maps-navigation-parity.md`, `docs/superpowers/plans/2026-10-08-navora-gmaps-parity.md`,
`.superpowers/sdd/2026-10-10-navora-maps-navigation-parity/*`, `.superpowers/sdd/2026-10-08-navora-gmaps-parity-remaining/*`,
`docs/ANDROID_AUTO.md`, `docs/tripmesh-review-2026-10-08.md`, `NAVORA_MAP_RESEARCH.md`, `NAVORA_COMPREHENSIVE_RESEARCH.md`,
`TILE_PROVIDERS_RESEARCH.md`, `ROUTING_API_RESEARCH.md`, `geocoding-research-report.md`, `docs/free-backend-research.md`,
`docs/parity/00-charter.md`.

## Appendix B - Notes for the parity matrix (not decisions)

1. Areas where Navora is genuinely behind Organic Maps at capability level (matrix will score these as gaps): POI/place
   details, bookmarks/favorites, search history, offline data story, per-category map styling, tracks/GPX, elevation, wiki
   enrichment, settings surface, voice guidance (OM has TTS), transit (OM has subway/PT), coordinate/ruler tools.
2. Areas where Navora can claim equivalent parity by another route: turn-by-turn guidance (online OSRM vs OM offline engine),
   map rendering (vector tiles vs MWM), search (Photon/Nominatim vs offline index), bookmarks (saved trip ids - shallow today).
3. Areas that are Navora-specific and must be preserved rather than matched: convoy demo, group trip model, Android Auto face,
   driver-safe chrome, keyless-only constraint.
4. Suggested ordering hint for the plan (evidence-based, Lead decides): fix the mode-blind ETA bug and wire the Android Auto
   bridge first (they are correctness/reachability defects in existing differentiators), then add the P0 map-app table stakes
   (place details, bookmarks list, search history, offline indicator/pack, settings), because those are additive and low-risk
   relative to reworking navigation internals.
5. Dead-code cleanup (legacy NavBanner stack, Valhalla path, unused deps) is a low-risk, high-clarity prerequisite: it removes
   two competing parser/route stacks before parity adds a third surface.

---

*Generated from source on HEAD `5cd5146`; 132 capability rows in `.rea/work/navora/navora-capabilities.json`.*
