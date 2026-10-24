# Navora × Organic Maps — final parity report

- **Branch:** `feat/navora-organicmaps-parity` · **Base:** `main@67f16b4`
- **Commits:** `6a9ed8c` (RE + audit + matrix + plan), `73327ef` (Wave 0), `3673e7d` (Waves 1–2)
- **Primary target:** Organic Maps `app.organicmaps` 2026.09.29-32 (F-Droid APK, sha256 `654a736d…f8bc`)
- **Delta target:** CoMaps `app.comaps.fdroid` 2026.10.05-19 (sha256 `90b091be…dc46`)
- **Gate on committed HEAD:** `flutter analyze` → **No issues found**; `flutter test` → **678 passed / 0 failed** (baseline was 273 before this work).
- **Evidence tree:** `docs/parity/00-charter.md`, `01-navora-audit.md`, `02-organicmaps-re.md`, `03-parity-matrix.md` (222 rows), `04-implementation-plan.md` (13 tasks), `.rea/work/` (APKs, apktool/garlic output, inventories, probe transcripts, W3 decision memo).

## 1. Why Organic Maps is the target (evidence, not taste)

| Evidence | Value |
|---|---|
| GitHub `organicmaps/organicmaps` | 15,753 stars, actively maintained |
| Install base | "over 6 million users worldwide" (project README) |
| Stores | App Store, Google Play, Huawei AppGallery, F-Droid, Accrescent, Obtainium |
| Product promise | 100% offline maps/search/navigation, no ads, no tracking, no account, OSM data, biweekly data refresh |
| Feature surface (README + release notes) | offline regional maps; hiking/cycling routes; contour lines, elevation profiles, peaks, slopes; turn-by-turn walking/cycling/car + voice guidance; subway + public transport; fast offline search; bookmarks/tracks KML/KMZ/GPX/GeoJSON; dark mode; Wikipedia POI articles |
| Alternatives considered | OsmAnd (6.1k stars, heavier UI, GPL), CoMaps (active fork, 597 stars — used as delta reference) |

## 2. Method

1. **Charter** (`00`): capability-level parity (direct / equivalent-via-free-API / intentional delta), zero-cost keyless constraint, no fabricated data, preserve Navora differentiators.
2. **Reverse engineering** (`02`, task-2): F-Droid APK verified, apktool decode + garlic decompile (3,329 classes), 442 JNI exports, full manifest/strings/preferences/assets inventory, CoMaps string diff → 144 Organic Maps capabilities with per-fork evidence. Architecture: single-activity Java/Kotlin UI over a stripped C++ core that owns the renderer, search index, routing engine, offline storage and TTS phrase generation.
3. **Navora audit** (`01`, task-1): 132 capabilities with file:line evidence — 75 implemented, 13 partial, 16 stub, 28 missing; 14 regression risks named for every implementation task.
4. **Free-service probes** (`.rea/work/lead/probes.md`): Photon category search, Nominatim `/lookup` extratags, Wikipedia REST, OSRM `exclude` (rejected), Valhalla `costing_options` (works), OpenTopoMap/Waymarked tiles, OpenTopoData elevation, OpenFreeMap bright/positron, flutter_tts, Offline-packs API absence.
5. **Decision matrix** (`03`, task-3): 222 rows = 144 OM + 70 Navora-only/differentiator + 8 improvement candidates. P0 34 · P1 50 · P2 98 · Protect 40. Parity types: 27 DIRECT, 103 EQUIVALENT-VIA-FREE-API, 57 INTENTIONAL-DELTA, 35 OUT-OF-SCOPE. 137 planned, 58 already at parity/protected, 27 deliberate backlog.
6. **TDD plan** (`04`, task-3): 13 wave tasks with exact files, interfaces, pub deps, failing-assertion-first steps, a11y and audit-regression guards.
7. **Implementation** (Waves 0–2) with separate agents on disjoint scopes, Lead commits and independent gates.

## 3. Delivered

### Wave 0 — defects in the existing app (commit 73327ef)

| Task | Delivered |
|---|---|
| **W0-1** nav correctness | Mode-blind Drive ETA fixed (`ModeEtaCache`: each mode has its own request, tab flips free, endpoint change refetches once); `camera_fit.dart` frames the whole route with sheet-aware padding (replaces magic 384 offset); dead legacy routing/banner stack deleted end-to-end (old providers, `NavBanner`, `_RouteErrorLine`, Valhalla-primary orchestration) with a source-guard test; Valhalla parser retained for W2-3; unused `flutter_map` removed; README/.env/docs hygiene. |
| **W0-4** group trips reachable | Real CreateTrip / JoinTrip / SavedTrips screens, join preview + typed errors + leave + privacy pause, QR + `navora://join/<CODE>` share card; `TripRepository.leaveTrip/findTripByCode` (Firebase-ready, mock impl); trip drawer wired. |
| **W0-2** Android Auto bridge | `CarSyncController` pushes validated snapshots (≥2 s AND ≥20 m/step change), `CarCommandDispatcher` handles car commands through the same providers, navigation foreground service started/stopped through the exit choke point, ALLOW_ALL replaced by host policy (+ JVM tests 18/18 pass with Gradle JDK 21), real Photon results on the car search screen. |
| **W3-1** decision sweep | P2 clusters resolved to adopted follow-ups or documented deltas (`.rea/work/parity/w3-decisions.md`), probe transcripts saved, `test/parity/no_fabricated_data_test.dart` guard added, matrix appendix updated. |

### Waves 1–2 — parity capabilities (commit 3673e7d)

| Task | Delivered |
|---|---|
| **W1-2** category search | Authored 42-category taxonomy (19 groups, OSM-wiki tags), Photon `osm_tag` search + bounded Nominatim structured fallback (Probe: 14 real Fuel pins end-to-end at Pune), viewport bias from camera, search history MRU≤10 persisted, per-kind POI badges with style-load resync, category chips 48 dp. |
| **W1-4** voice guidance | Pure announcement policy (speed-scaled 300/100/30 m, step-change/arrival once, 4 s guard, mute⇒silence), `flutter_tts` on-device adapter with honest availability, headless host inside the navigating gate, banner/drive-stack mute with toggled Semantics, `TTS_SERVICE` manifest query. |
| **W1-5** deep links + offline | Sealed link parser (`navora://join`, `geo:`, `https navora.app/place|route`, 1 s dedupe, cold+warm), router into existing providers, manifest intent filters, honest offline banner with retry and no blank map. |
| **W1-1** place details | `PlaceDetails` + Nominatim lookup (on-demand, 10-min cache, 8 s timeout), pure opening-hours parser (unknown⇒unknown), draggable place sheet with Navigate/Save/Add-to-trip/Share, long-press dropped pin with reverse label, shareable `navora://place` + OSM fallback, POI tap→sheet (no more SnackBar-only). Save now writes a real bookmark (trip-scoped when a trip is selected) including an async-notifier race fix. |
| **W1-3** bookmarks | Versioned JSON store (schema 1, corrupt⇒empty+telemetry, caps), model CRUD, collections, colors/icons/sorting, trip-scoped favorites, saved routes that reopen the preview, map pins with style-load resync, bookmarks screen All/Collections/Trip tabs, edit sheet. |
| **W2-1** tracks | GPX 1.1 encode/decode (wpt, GeoJSON LineString), recorder over the existing position pipeline (no second listener), stats, versioned store, tracks screen with import/export/share, map polyline overlay, trip-tagged memory section, record chip. |
| **W2-2** settings | Persisted SettingsState, appearance system/light/dark/dawn-dusk with API-free sun math, keyless OpenFreeMap **bright/positron** added to styles, units single-source formatter, keep-screen-on wake lock while guiding, voice settings honest states, privacy confirms, Help/About attribution, i18n scaffold (`app_en.arb` + generated localizations), drawer entry. |
| **W2-4** enrichment (partial) | Wikipedia REST repository (wikipedia=/wikidata= one-hop, cache, never-throw), pure route progress 0–1, route share link encoder/parser with round-trip, thin non-blocking progress bar, car `completionPercent` mirrored on both sides (Kotlin validated). |

### Navora improvements beyond Organic Maps

- **Convoy differentiator completed to reachable UI:** create/join/saved trips, QR + deep-link join, join preview, leave, privacy pause.
- **Trip-scoped favorites:** a bookmark saved while a trip is active lands in that trip's tab — Organic Maps has global lists only.
- **Android Auto guidance face fed by real app state** (OM ships a car face but its runtime couldn't be verified on F-Droid builds).
- **Group-trip track memory:** recorded tracks are tagged with the trip and surfaced in the trip sheet.
- **Dead-zone honesty:** explicit offline banner + never-throw degradation across routing/search/place/track operations.

## 4. Intentional deltas (documented, not silently missing)

| Cluster | Reason | Substitute |
|---|---|---|
| Offline vector map packs / MWM region manager | `maplibre_gl` exposes no offline-region API; no free region catalogue | offline banner, MapLibre implicit tile cache, cached trip data |
| Speed limits, speed cameras, live traffic, toll prices | No verified free per-segment source (Valhalla `trace_attributes` → 400; OSRM no data) | honest empty states + `no_fabricated_data_test.dart` |
| GTFS transit | Transitous reachable but 0 itineraries on probe; terms/coverage unverified | backlog `W3-FU-TRANSIT` |
| OSM editor / notes / reviews | Out of scope per charter | "Open in OpenStreetMap" link-out |
| MWM/KMB, Wear, widgets, CarPlay, cloud sync | Platform/format-specific | GPX/KML/GeoJSON interop (GPX done, KML/GeoJSON partial) |
| Elevation profile | No verified keyless per-route source at planning time (OpenTopoData found later) | adopted follow-up `W3-FU-ELEV` |
| Contours/hiking/cycling overlays, subway | Overpass unreliable (all mirrors time out); tile providers OK | opt-in layers follow-up `W3-FU-LAYERS` |

## 5. Verification

- Committed HEAD `3673e7d`: `flutter analyze` clean, `flutter test` **678 passed / 0 failed** (independently run by the Lead after all agent work + final fixes).
- JVM Android Auto tests: `CarBridgeTest` 12/12 + `CarNavStateTest` 6/6 (BUILD SUCCESSFUL with Gradle's provisioned JDK 21; default JDK 17 fails on an unrelated `maplibre_gl` source-21 step).
- Tests are TDD-first for every task; per-task regression guards from audit §6 are named and covered.
- Still device-only (documented): native camera framing visual check, Android Auto DHU matrix, real GPS drive/voice smoke, `adb VIEW` deep-link check.

## 6. Remaining work (next goal round)

1. **W2-3** Valhalla avoid options + stop editing (dedicated P1 task, not started — OSRM rejects `exclude`; Valhalla `costing_options` probed working; keep toll cost null).
2. **W2-4 residuals:** Wikipedia teaser section in the place sheet, share-route action in the trip sheet, a11y 2× text-scale sweep + place-sheet golden.
3. Adopted follow-ups: elevation profile (OpenTopoData), opt-in contour/hiking overlays (default-off + attribution), ruler, share-my-location, offline route cache/last viewport.
4. Device verification matrix (DHU, camera framing, TTS, deep links).
