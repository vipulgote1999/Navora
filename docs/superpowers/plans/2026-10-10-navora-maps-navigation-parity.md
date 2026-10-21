# Navora Maps Navigation-Flow Parity (Phase 2) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Bring Navora's route-preview → active-guidance → bottom-sheet flow to Google Maps parity on the evidence captured from the on-device Maps app (v26.40), reusing the existing OSRM/Riverpod/MapLibre stack.

**Architecture:** Keep `maplibre_gl` + Riverpod `StateProvider` structure. Add one pure route-metadata model, one itinerary sheet, and small provider/UI extensions in the existing `_RouteSection` / `NavHeaderBanner` / `TripVibeSheet` / `MapFabs` files. No new routing engine; multi-mode ETAs reuse the FOSSGIS OSRM profile prefixes already documented in `ROUTING_API_RESEARCH.md`.

**Tech Stack:** Flutter 3.12 / Dart 3.12, maplibre_gl ^0.27.1, latlong2, http, flutter_riverpod (+legacy StateProvider), share_plus, flutter_test.

**Spec:** This plan's spec is the device evidence in `/tmp/opencode/maps-re/` (13 screenshots, §Evidence ledger below) plus prior plan `docs/superpowers/plans/2026-10-08-navora-gmaps-parity.md` (Phase 1: tiles/search/base routing — do not re-implement).

## Global Constraints

- Zero-cost only: keyless OSRM/Valhalla/Nominatim endpoints only, `User-Agent: Navora/1.0 (routing)`, timeouts (routing 10s, search 8s).
- OSRM exposes NO toll prices and NO live traffic — any toll/eco/traffic UI renders only from explicitly populated metadata fields, never fabricated; empty metadata hides the chip (existing `routePillLabel` no-toll rule stays).
- Every network failure degrades to empty (`[]` / `null`), never throws to the UI.
- All tappable controls keep 48dp minimum hit boxes and `Semantics` labels (existing pattern).
- TDD per task: failing test first, observed fail, then pass; commit per task.
- MapLibre annotation handles: any new line/symbol layer follows the existing `_syncLines`/`_syncSymbols` rebuild-on-signature-change pattern in `lib/features/home/widgets/convoy_map.dart`.

## Review Focus

- Route-index desync: a refetch returning fewer alternates than `selectedRouteIndexProvider` must clamp, never index-out-of-range (existing clamp pattern must be reused in every new consumer).
- Tapping a gray alternate must select it everywhere (map line + pill + option card share one index state) — a new pill/card widget wired to a different state variable silently splits selection.
- Guidance-only UI (Then-strip, speed, Re-center, report) must hide when `navigatingProvider` is false — explore-mode screenshots with nav chrome are the classic regression.
- ETA text must stay consistent between map pill, option card, and footer (all three read one `formatRouteLabel`-family helper, never separate math).
- Sheet drag vs map pan: new bottom-sheet rows must live inside the existing `DraggableScrollableSheet` scroll controller, never a nested scrollable that traps gestures.

---

### Task 1: Route-option metadata + preview card parity

**Files:**
- Modify: `lib/features/navigation/route_models.dart`
- Modify: `lib/features/navigation/routing_repository.dart`
- Modify: `lib/features/home/widgets/trip_vibe_sheet.dart` (`_RouteSection` option cards + route header)
- Test: `test/navigation/route_option_meta_test.dart`

**Interfaces:**
- Consumes: `TripRoute(points, distanceM, durationS, steps)`, `routeViaName(route)`, `formatRouteLabel(route)`.
- Produces:
  - `String routeReasonText(TripRoute route, {required bool isFastest})` in `route_models.dart` — e.g. `isFastest ? 'Fastest route now' : 'Alternate via <road>'`; empty road → `'Alternate route'`.
  - `String? tollTextFor(TripRoute route)` — always `null` for OSRM (no toll data); Valhalla-sourced routes may return non-null later. Pure, documented.
  - `_RouteSection` header shows: green time (`formatLongDuration`), `'<dist> · <arrival>'`, reason line, `via` name, Start / Add stops (disabled stub w/ tooltip) / Share / Save row.

- [ ] **Step 1: Write the failing test** in `test/navigation/route_option_meta_test.dart`:

```dart
test('fastest reason reads Maps-style', () {
  expect(routeReasonText(kFastRoute, isFastest: true), 'Fastest route now');
});

test('OSRM toll text is null (no toll data)', () {
  expect(tollTextFor(kFastRoute), isNull);
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/navigation/route_option_meta_test.dart`
Expected: FAIL with "routeReasonText not defined"

- [ ] **Step 3: Implement `routeReasonText` + `tollTextFor` in `lib/features/navigation/route_models.dart`**

Pure functions only, no I/O. `routeReasonText` uses `routeViaName` for the road suffix.

- [ ] **Step 4: Restyle `_RouteSection` preview header in `trip_vibe_sheet.dart` to Maps order: green time → reason → meta line → action row**

Reuse `formatLongDuration`/`formatArrivalTime`; action row keeps existing Start/Share/Save callbacks, adds `Add stops` as disabled `Tooltip('Add stops coming soon')` (matches parked mic/search-button stub pattern in `map_fabs.dart`).

- [ ] **Step 5: Run tests to verify they pass**

Run: `flutter test test/navigation/route_option_meta_test.dart test/navigation/nav_sheet_test.dart`
Expected: PASS

- [ ] **Step 6: Commit**

```bash
git add test/navigation/route_option_meta_test.dart lib/features/navigation/route_models.dart lib/features/home/widgets/trip_vibe_sheet.dart
git commit -m "feat: maps-style route option header with reason line"
```

### Task 2: Then-next strip + full itinerary (Directions) view

**Files:**
- Modify: `lib/features/home/widgets/nav_banner.dart`
- Modify: `lib/features/home/widgets/trip_vibe_sheet.dart` (`_RouteSection` steps area)
- Test: `test/navigation/itinerary_test.dart`

**Interfaces:**
- Consumes: `nearestStepIndex(route, me)`, `maneuverIcon(type, modifier)`, `formatStepDistance(m)`.
- Produces:
  - `NavHeaderBanner` gains collapsed Then-strip: `Text('Then ${next.instruction}')` under the main row when a next step exists (evidence: Maps `maps-active3.png` top banner + `Then ←` sub-card).
  - `RouteItinerarySheet.show(context)` — static helper opening a `showModalBottomSheet` listing all steps (icon + instruction + distance), highlighting `currentStep`; pure list, no reroute logic.

- [ ] **Step 1: Write the failing test** in `test/navigation/itinerary_test.dart`:

```dart
testWidgets('banner shows Then strip with next maneuver', (t) async {
  await t.pumpWidget(kBannerHarness);
  expect(find.textContaining('Then'), findsOneWidget);
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/navigation/itinerary_test.dart`
Expected: FAIL (no 'Then' text found)

- [ ] **Step 3: Implement Then-strip in `nav_banner.dart` (collapsed default) + `RouteItinerarySheet` in `trip_vibe_sheet.dart`**

Then-strip reads `route.steps[current+1]`; tapping the banner toggles the existing `_expanded` preview (unchanged); tapping a new trailing `list` icon opens `RouteItinerarySheet` (the sheet's `Directions` row in Task 4 also calls it).

- [ ] **Step 4: Run tests to verify they pass**

Run: `flutter test test/navigation/itinerary_test.dart`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add lib/features/home/widgets/nav_banner.dart lib/features/home/widgets/trip_vibe_sheet.dart test/navigation/itinerary_test.dart
git commit -m "feat: then-next strip and full directions itinerary"
```

### Task 3: Guidance chrome — Re-center pill, always-on speed, right-rail report

**Files:**
- Modify: `lib/features/home/widgets/map_fabs.dart`
- Modify: `lib/features/home/map_shell.dart` (Re-center pill + speed pill placement)
- Test: `test/home/guidance_chrome_test.dart`

**Interfaces:**
- Consumes: `navigatingProvider`, `mapFollowModeProvider`, `FollowMode.me`, `mySpeedMpsProvider`.
- Produces:
  - `NavSpeedPill` shows `0 km/h` while navigating with null/slow speed (evidence `maps-active3.png` `0 km/h` circle); hides only when not navigating (existing explore behavior unchanged).
  - `GuidanceRecenterPill` in `map_shell.dart`: visible iff navigating + follow != me; tap sets `FollowMode.me` (evidence: Maps `Re-center` pill; Navora already breaks follow on manual pan in `_onCameraMove`).
  - Drive-stack `MapFabs` gains enabled `Report` button opening a `ReportSheet` stub (Crash/Hazard/Traffic rows writing a debug log + SnackBar `Report noted — coming soon`); sound toggle + compass reset unchanged.

- [ ] **Step 1: Write the failing test** in `test/home/guidance_chrome_test.dart`:

```dart
testWidgets('speed pill shows 0 km/h while guiding without fix', (t) async {
  await t.pumpWidget(kGuidingHarnessNoSpeed);
  expect(find.text('0 km/h'), findsOneWidget);
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/home/guidance_chrome_test.dart`
Expected: FAIL (pill hidden when speed is null)

- [ ] **Step 3: Implement speed fallback + recenter pill + report stub**

`NavSpeedPill`: `final kmh = speed == null ? 0 : (speed * 3.6).round()`. Keep semantics label. Recenter pill mirrors existing `_MapStyleButton` FAB pattern.

- [ ] **Step 4: Run tests to verify they pass**

Run: `flutter test test/home/guidance_chrome_test.dart`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add lib/features/home/widgets/map_fabs.dart lib/features/home/map_shell.dart test/home/guidance_chrome_test.dart
git commit -m "feat: guidance chrome parity (recenter, speed, report)"
```

### Task 4: Nav bottom-sheet ops menu (report/share/search/directions/toggles/avatar)

**Files:**
- Modify: `lib/features/home/widgets/trip_vibe_sheet.dart` (nav-mode sheet section)
- Modify: `lib/features/home/providers/map_ui_providers.dart` (append: `showTrafficProvider`, `drivingAvatarProvider`)
- Test: `test/navigation/nav_ops_menu_test.dart`

**Interfaces:**
- Consumes: `exitNavigation(ref)`, `RouteItinerarySheet.show` (Task 2), `mapStyleProvider`/`MapStyle.satellite`, `livePositionsProvider` (share row).
- Produces:
  - `final showTrafficProvider = StateProvider<bool>((ref) => false)` and `final drivingAvatarProvider = StateProvider<DrivingAvatar>((ref) => DrivingAvatar.arrow)` with `enum DrivingAvatar { arrow, car }`.
  - Nav sheet (only while navigating) lists rows in Maps order: media stub (`Music coming soon`), `Add a report` → ReportSheet, `Share trip progress` → existing `Share.share` of OSM link + live-trip id, `Search along route` → focuses search field w/ `searchQueryProvider` (stub tooltip until corridor search lands), `Directions` → itinerary (Task 2), `Show traffic on map` toggle, `Show satellite map` toggle (writes `mapStyleProvider`), `Driving avatar` row cycling arrow/car (car swaps `navArrowImageName` symbol for a red-car circle in `_syncSymbols`).

- [ ] **Step 1: Write the failing test** in `test/navigation/nav_ops_menu_test.dart`:

```dart
test('traffic toggle defaults off', () {
  expect(c.showTrafficProvider, isFalse);
});

testWidgets('nav sheet shows ops rows while guiding', (t) async {
  await t.pumpWidget(kNavSheetHarness);
  expect(find.text('Share trip progress'), findsOneWidget);
  expect(find.text('Search along route'), findsOneWidget);
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/navigation/nav_ops_menu_test.dart`
Expected: FAIL (providers/rows missing)

- [ ] **Step 3: Implement providers + rows in sheet order above**

Traffic toggle ON shows SnackBar `Traffic overlay coming soon` and stays a pure state flag (no fake congestion colors — Global Constraints). Satellite toggle writes the real style provider. Avatar car option reuses `memberColor`-style runtime image path (smallest change: tint arrow red + larger size; full 3D model out of scope).

- [ ] **Step 4: Run tests to verify they pass**

Run: `flutter test test/navigation/nav_ops_menu_test.dart test/navigation/nav_sheet_test.dart`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add lib/features/home/widgets/trip_vibe_sheet.dart lib/features/home/providers/map_ui_providers.dart test/navigation/nav_ops_menu_test.dart
git commit -m "feat: nav ops menu (report, share, search, toggles, avatar)"
```

### Task 5: Multi-mode ETAs + route prefs + add-stops waypoints

**Files:**
- Modify: `lib/features/navigation/routing_repository.dart`
- Modify: `lib/features/navigation/route_providers.dart`
- Modify: `lib/features/home/widgets/trip_vibe_sheet.dart` (mode tabs + prefs)
- Test: `test/navigation/multimode_routes_test.dart`

**Interfaces:**
- Consumes: `fetchRoutes(origin:, destination:, profile:)`.
- Produces:
  - `Future<List<TripRoute>> fetchRoutesForMode({required LatLng origin, required LatLng destination, required RouteMode mode})` mapping `RouteMode { drive, bike, foot }` → FOSSGIS paths `/routed-car|/routed-bike|/routed-foot/` (exact prefixes from `ROUTING_API_RESEARCH.md` §5); drive keeps `router.project-osrm.org` behavior.
  - `routeModeProvider = StateProvider<RouteMode>` + `avoidTollsProvider`/`avoidHighwaysProvider` (bool, default false; OSRM car profile cannot enforce — when true, append `exclude=motorway` is NOT sent; instead show `Filtered locally — coming soon` note; never silently claim filtered routing).
  - `waypointsProvider = StateProvider<List<LatLng>>` (max 3); `fetchRoutes` inserts them between origin/destination; UI `Add stops` row (Task 1 stub) becomes enabled: tapping drops current search-focus as a stop.

- [ ] **Step 1: Write the failing test** in `test/navigation/multimode_routes_test.dart`:

```dart
test('bike mode hits routed-bike prefix', () async {
  final uri = capturedRequestUriFor(mode: RouteMode.bike);
  expect(uri.path, contains('routed-bike'));
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/navigation/multimode_routes_test.dart`
Expected: FAIL (no mode mapping)

- [ ] **Step 3: Implement mode mapping + providers + tabs UI (car/bike/foot with per-mode ETA from parallel fetch)**

Transit/walk-1-day tab from evidence is out of scope (no free GTFS wiring in this plan — tabs show drive/bike/foot only, matching OSRM capability).

- [ ] **Step 4: Run tests to verify they pass**

Run: `flutter test test/navigation/multimode_routes_test.dart`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add lib/features/navigation/routing_repository.dart lib/features/navigation/route_providers.dart lib/features/home/widgets/trip_vibe_sheet.dart test/navigation/multimode_routes_test.dart
git commit -m "feat: multimode ETAs, route prefs, waypoint stops"
```

### Task 6: Reroute-reason banner + live ETA refresh copy

**Files:**
- Modify: `lib/features/home/widgets/trip_vibe_sheet.dart` (`_RouteSection` listener + footer)
- Test: `test/navigation/reroute_reason_test.dart`

**Interfaces:**
- Consumes: `routeNoticeProvider`, `lastRerouteAtProvider`, existing 50m/10s reroute listener.
- Produces:
  - On auto-reroute, `routeNoticeProvider` = `'Fastest route now — updated for your position'` (evidence: Maps `Fastest route now, avoids slowdown on Adarsh Nagar Rd.`; road-name suffix included when `routeViaName(newRoute)` is non-empty).
  - Footer ETA line keeps `'<dist> · <arrival>'` and ticks arrival via existing `formatArrivalTime` (no new timer; refreshes on position updates like the Maps `6:40 PM → 6:44 PM` drift in evidence).

- [ ] **Step 1: Write the failing test** in `test/navigation/reroute_reason_test.dart`:

```dart
test('reroute notice uses fastest-route wording', () {
  expect(rerouteNoticeFor(kRouteWithRoad), startsWith('Fastest route now'));
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/navigation/reroute_reason_test.dart`
Expected: FAIL (helper missing)

- [ ] **Step 3: Implement `rerouteNoticeFor` pure helper in `route_models.dart` + wire into the deviation listener**

One-line change in the listener: set notice after `routeOriginProvider` update instead of null.

- [ ] **Step 4: Run tests to verify they pass**

Run: `flutter test test/navigation/reroute_reason_test.dart test/navigation/route_providers_test.dart`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add lib/features/navigation/route_models.dart lib/features/home/widgets/trip_vibe_sheet.dart test/navigation/reroute_reason_test.dart
git commit -m "feat: reroute reason banner with fastest-route wording"
```

---

## Evidence ledger (device reverse-engineering, 2026-10-10)

Target identity (observed): `com.google.android.apps.maps` v26.40.00.989295350 (versionCode 1068809342, minSdk 32, targetSdk 37) on `I2214` (`10BD8D0276000E7`). Pulled `/tmp/opencode/maps-re/maps-base.apk` — 74 MB, SHA-256 `1fd1f47…d29222` (REA `open_binary`, archive/apk). 10 DEX files (`classes.dex` + `classes2–10.dex`), 4394 zip entries. Requested permissions include `ACCESS_FINE_LOCATION`, `ACCESS_COARSE_LOCATION`, `ACCESS_BACKGROUND_LOCATION`, `POST_NOTIFICATIONS`, `RECORD_AUDIO`, `CAMERA`, `READ_CONTACTS`, `ACTIVITY_RECOGNITION` (dumpsys). Deep-link schemes: `google.navigation`, `geo.action`, `google.maps` (`MapsActivity`).

| # | Screenshot | Observed (fact) | Navora implication |
|---|---|---|---|
| 1 | `maps-home.png` | Dark map, `Search here` omnibox + mic + Lens + avatar; chips `Ask Maps`, `Work · 45 min`, `Restaurants`; Layers / recenter / cyan Directions FABs; `Local vibe` sheet (32°, 134 NAQI); tabs Explore/You/Contribute; blue dot + `You parked here`; bus stops | Home chrome exists in Navora except work-ETA chips, vibe/weather, Lens — out of scope except Task 5 mode ETAs |
| 2 | `maps-directions.png` | `Your location` → `Choose destination`, swap, car/bike/transit/walk icons, `Parking location`, Home/Work, Recents w/ metadata (`Open · Closes 11 PM`) | Navora has origin/dest + swap; recents-with-metadata is a gap (deferred — needs places-history store) |
| 3 | `maps-ghansoli-routes.png` | Preview: cyan selected + gray alternate; on-map pills blue `2 hr 34 min ₹365.00 🌿` / white `2 hr 40 min ₹320.00`; Street View thumb; mode tabs car 2hr34 / bike 3hr30 / transit 4hr23 / walk 1 day; card `2 hr 34 min (127 km)` + `Fastest route now, avoids slowdown on Adarsh Nagar Rd.` + `₹365.00 · Saves gas · Narrow roads`; Start/Add stops/Share/Save | Core of Tasks 1 + 5 (toll/eco/reason need honest metadata model; transit tab out of scope) |
| 4 | `maps-guiding.png` / `maps-active3.png` | Active guidance: dark-teal header `Head west` + `Then ←` sub-card; red 3D car; purple route; right rail compass/search/mute/overview/recenter/Report/media; `0 km/h` pill; bottom bar X + green `2 hr 34 min 🌿` + `127 km · 6:21 PM` + sparkle | Tasks 2 + 3 (Then-strip, speed fallback, rail, bottom bar order) |
| 5 | `maps-sheet-up.png` / `maps-sheet3.png` | Sheet menu: YT Music/Spotify row, `Add a report`, `Share trip progress`, `Search along route`, `Directions`, `Show traffic on map` ⏻, `Show satellite map` ⏻, `Driving avatar` (New) | Task 4 verbatim row order |
| 6 | `maps-itinerary2/3.png` + `maps-directions-list.png` (share sheet) | `Share location`: `They'll also see your route, destination, and how you're traveling`; contacts + WhatsApp/Messages/Telegram/Chrome; `Learn what information will be shared` | Task 4 share row must carry the same disclosure line |
| 7 | `maps-exit5.png` | Exiting guidance returns to preview (header `Your location → Ghansoli`, blue pill, Drive sheet) — no data loss | Navora `exitNavigation` already does this; keep + test |

Static-analysis limitations (preserved, REA skill): `inspect_android_package` unavailable — `REA_JADX_MCP_JAR` unset (caller-supplied jadx-headless-mcp 0.7.1 required, Java 17 present); `inspect_artifact` failed on case-collision `res/3r-.svg` vs `res/3R-.svg`; host `linuxmint 22.3` unsupported per `rea doctor`. Hence internals above are runtime-observed UI + manifest/dumpsys facts, NOT decompiled behavior — no claim is made about Maps' private routing code. Layout dumps on the GL map return only 1–10 nodes (Maps renders routes in the GL surface), so pills/cards are evidenced by annotated pixels, not view text.

## Self-Review

1. **Spec coverage:** every observed row in evidence #5 has an owning task (Task 4); preview card (Task 1), Then/itinerary (Task 2), chrome (Task 3), modes/stops (Task 5), reroute copy (Task 6). Turn-by-turn step list pixels were not captured (share sheet intercepted the tap) — covered by reusing Navora's existing inline steps + new itinerary sheet rather than claiming unseen pixels.
2. **Step scan:** each step names one file, one assertion or signature, one command; no orphan types. `RouteMode`/`DrivingAvatar` enums are defined in the task that first uses them.
3. **Type consistency:** `TripRoute` stays the cross-task currency; new helpers are pure functions on it. State variables (`routeModeProvider`, `waypointsProvider`, `showTrafficProvider`, `drivingAvatarProvider`) are each introduced once with exact names.
4. **Review Focus:** the five risks (index desync, split selection, nav-chrome leak, ETA drift, sheet gesture trap) each map to an existing pattern or explicit test; no empty section.
5. **Proportion:** plan is shorter than the evidence + code it directs; bodies are omitted wherever signatures + tests determine them.

---

Plan complete and saved to `docs/superpowers/plans/2026-10-10-navora-maps-navigation-parity.md`. Please review the plan. Which execution approach would you prefer?

- **Subagent-driven** - A fresh subagent implements each task and a fresh reviewer checks it before the next one starts, then a whole-branch review at the end. Most thorough; costs a fresh context per task and per review.
- **Native** - I implement every task myself in this session, the way this harness runs work, then one fresh reviewer on the most capable model checks the whole branch. Cheapest and fastest; no independent review until the end. Runs well with a mid-tier session model, since the plan carries the design.

For this plan I recommend **Subagent-driven**, because tasks 1–6 share single-file interfaces (`TripRoute`, selection index, sheet) where a drift in one task silently breaks the others, and a shipped navigation regression costs real user trust on the road. Does the plan capture what you want, and which approach should we use?
