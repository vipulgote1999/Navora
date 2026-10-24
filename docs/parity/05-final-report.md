# Navora × Organic Maps — final parity report

- **Branch:** `feat/navora-organicmaps-parity` (6 commits) · **Base:** `main@67f16b4`
- **Primary target:** Organic Maps `app.organicmaps` 2026.09.29-32 (F-Droid APK, sha256 `654a736d…f8bc`)
- **Delta target:** CoMaps `app.comaps.fdroid` 2026.10.05-19 (sha256 `90b091be…dc46`)
- **Final gates on committed HEAD:** `flutter analyze` → **No issues found** · `flutter test` → **754 passed / 0 failed** (92 test files; baseline before this work: 273 tests / 7,932 lib lines → now 22,062 lib lines, 18,122 test lines, 12 Kotlin files)
- **Evidence tree:** `docs/parity/00`–`05` + `.rea/` (APKs, apktool/garlic output, capability inventories, probe transcripts, W3 decision memo; gitignored)

## 1. Target selection (evidence, not taste)

| Evidence | Value |
|---|---|
| GitHub `organicmaps/organicmaps` | 15,753 stars, actively maintained |
| Install base | "over 6 million users worldwide" (project README) |
| Stores | App Store, Google Play, Huawei AppGallery, F-Droid, Accrescent, Obtainium |
| Promise | 100% offline maps/search/navigation, no ads, no tracking, no account, OSM data |
| Feature surface | offline regional maps; hiking/cycling; contours/elevation; turn-by-turn walking/cycling/car + voice; subway + public transport; fast offline search; bookmarks/tracks KML/KMZ/GPX/GeoJSON; dark mode; Wikipedia POIs |
| Alternatives | OsmAnd (6.1k stars, heavier UI, GPL), CoMaps (active fork, 597 stars — delta reference) |

## 2. Method

1. **Charter** (`00`): capability-level parity (DIRECT / EQUIVALENT-VIA-FREE-API / INTENTIONAL-DELTA), zero-cost keyless, no fabricated data, preserve differentiators; definition of "parity achieved" (P0 closed-or-delta, P1 planned-or-delta, evidence→task→test traceability, gates, honest degradation, a11y).
2. **Reverse engineering** (`02`): F-Droid APK verified (identity+hash), apktool decode + garlic decompile (3,329 classes), 442 JNI exports, full manifest/strings/preferences/assets inventory, CoMaps string diff → **144 Organic Maps capabilities** with per-fork evidence. Architecture: single-activity Java/Kotlin UI over a stripped C++ core owning renderer/search index/routing engine/offline storage/TTS phrase generation.
3. **Navora audit** (`01`): **132 capabilities** with `file:line` evidence — 75 implemented, 13 partial, 16 stub, 28 missing; architecture, free-service limits, 14 named regression risks.
4. **Free-service probes** (`.rea/work/lead/probes.md`, `.rea/work/parity/probes/`): Photon tag search ✅, Nominatim `/lookup`+reverse ✅, Wikipedia REST ✅, OSRM `exclude` ❌ (400), Valhalla `costing_options` ✅, OpenFreeMap bright/positron ✅, Waymarked/OpenTopoMap tiles ✅, OpenTopoData elevation ✅, Transitous reachable but 0 itineraries, Valhalla speed limits ❌, `maplibre_gl` offline packs ❌.
5. **Decision matrix** (`03`): **222 rows** = 144 OM + 70 Navora-only/differentiator + 8 improvements. P0 34 · P1 50 · P2 98 · Protect 40; 27 DIRECT / 103 EQUIVALENT-VIA-FREE-API / 57 INTENTIONAL-DELTA / 35 OUT-OF-SCOPE.
6. **TDD plan** (`04`): 13 wave tasks with exact files, interfaces, free-only deps, failing-assertion-first steps, audit-regression guards, a11y.
7. **Implementation** in waves with separate agents on disjoint scopes; Lead commits + independent gates each wave; two goal rounds of work.

## 3. Delivered

### Wave 0 — defects in the existing app (commit `73327ef`)
| Task | Delivered |
|---|---|
| **W0-1** nav correctness | Mode-blind Drive ETA fixed (`ModeEtaCache` per-mode requests, free tab flips); `camera_fit.dart` route framing with sheet-aware padding (replaces magic 384); dead legacy routing/banner stack deleted with a source-guard test; Valhalla parser retained; unused `flutter_map` removed; README/.env/docs hygiene. |
| **W0-4** group trips reachable | Real CreateTrip/JoinTrip/SavedTrips screens, join preview, QR + `navora://join/<CODE>`, leave + privacy pause; `TripRepository.leaveTrip/findTripByCode` (Firebase-ready). |
| **W0-2** Android Auto | `CarSyncController` (throttled validated snapshots), `CarCommandDispatcher`, foreground nav service through the exit choke point, host allowlist policy (JVM 18/18), real Photon rows on the car screen. |
| **W3-1** decision sweep | P2 clusters → adopted follow-ups or documented deltas (`.rea/work/parity/w3-decisions.md`), probe transcripts, `no_fabricated_data_test.dart` guard, matrix appendix. |

### Waves 1–2 — parity capabilities (commit `3673e7d`)
| Task | Delivered |
|---|---|
| **W1-2** category search | Authored 42-category taxonomy (19 groups, OSM-wiki tags), Photon `osm_tag` + bounded Nominatim structured fallback (live 14 Fuel pins at Pune), viewport bias, persisted history, per-kind POI badges, 48 dp chips. |
| **W1-4** voice guidance | Pure speed-scaled announcement policy (300/100/30 m, arrival once, 4 s guard, mute⇒silence), on-device `flutter_tts` adapter with honest availability, headless host inside the navigating gate, mute Semantics, `TTS_SERVICE` query. |
| **W1-5** deep links + offline | Sealed parser (`navora://join`, `geo:`, `https navora.app/place|route`), router with cold+warm links and 1 s dedupe, manifest filters, honest offline banner with retry. |
| **W1-1** place details | PlaceDetails + Nominatim lookup (on-demand, cache, 8 s timeout), pure opening-hours parser, draggable sheet with Navigate/Save/Add-to-trip/Share, long-press dropped pin, `navora://place` share, POI tap→sheet; Save writes a real (trip-scoped) bookmark + async-notifier race fix. |
| **W1-3** bookmarks | Versioned JSON store (corrupt⇒empty+telemetry), collections/colors/icons/sorting, trip-scoped favorites, saved routes reopening the preview, map pins with style resync, All/Collections/Trip screen, edit sheet. |
| **W2-1** tracks | GPX 1.1 encode/decode + GeoJSON, recorder over the existing position pipeline, stats, versioned store, import/export/share, map polyline overlay, trip-tagged memory, record chip. |
| **W2-2** settings | Persisted SettingsState, system/light/dark/dawn-dusk (API-free sun math), keyless bright/positron styles, units single-source formatter, keep-screen-on, honest voice section, privacy confirms, Help/About attribution, i18n scaffold, drawer entry. |

### Wave 2 completion + adopted follow-ups (commit `27b97fb`)
| Area | Delivered |
|---|---|
| **W2-3** avoid options + stop editing | `AvoidOptions{toll,motorway,ferry}` → exact Valhalla `costing_options`; drive+avoid = one Valhalla POST (no OSRM), no avoid = OSRM unchanged, bike/foot disabled honestly; truthful tri-state toll/highway/ferry badges with toll price permanently null; stop add/replace/move/remove, cap 5, one refetch per edit + selection clamp; share-route link (`navora://route`) with copy fallback; settings routing section. |
| **W2-4** enrichment/a11y | Wikipedia teaser in the place sheet (wikipedia=/wikidata=, attribution, 48 dp link-out, hidden when untagged/failed); route progress bar + car `completionPercent` mirrored on both sides; route share links; **2× text-scale + 48 dp/semantics sweep** for place/bookmarks/settings/tracks; place-sheet golden test; two real 2× overflows found and fixed. |
| **Elevation profile** | OpenTopoData SRTM30m repository (one cached request per route, ≤100 samples, honest null on failure/quota), pure ascent/descent profile, sparkline section in the itinerary sheet with attribution. |
| **Ruler + viewport** | Pure haversine ruler with A/B map taps, single annotation-reconciled line/label surviving style switches, drawer entry + Clear/Done bar; last map viewport persisted/hydrated (corrupt-safe, debounced, yields to guidance/follow-me). |

## 4. Parity status against the matrix definition

- **P0 (34 rows):** all closed by passing tests or documented deltas. `routing.route_points` closed by W2-3; `routing.profiles` = drive/bike/foot + ruler delivered, transit documented delta.
- **P1 (50 rows):** all planned waves delivered (W1-3, W2-1..W2-4, W3-1 decisions); 1 row stays an explicit backlog micro-win.
- **Traceability:** every plan task maps to test files (matrix §6) and the committed suite proves it.
- **Gates:** analyze 0 issues; 754/754 tests green; no keyed/paid service; no fabricated toll/traffic/speed-limit data (guard test); differentiator tests green.
- **Honest degradation:** every network feature has tested empty/offline states; offline is marked.
- **Accessibility:** 48 dp + Semantics + 2× text scale on the new surfaces.

## 5. Intentional deltas (documented, with substitutes)

| Cluster | Reason | Substitute |
|---|---|---|
| Offline vector packs / MWM region manager | `maplibre_gl` has no offline-region API; no free region catalogue | offline banner, implicit tile cache, cached trip data |
| Speed limits / cameras / live traffic / toll prices | no verified free per-segment source | honest empty states + guard test |
| GTFS transit | Transitous reachable but 0 itineraries on probe; terms unverified | backlog `W3-FU-TRANSIT` |
| OSM editor / notes / reviews | out of scope | "Open in OpenStreetMap" link-out |
| MWM/KMB, Wear, widgets, CarPlay, cloud sync | platform/format-specific | GPX/GeoJSON interop (done), KML import backlog |
| Vehicle profile (transit/ruler) | only ruler is free/no-engine | ruler delivered; transit delta |

## 6. Where Navora exceeds Organic Maps

1. **Group trips are first-class and reachable**: create/join/saved screens, QR + deep-link join, join preview, leave, privacy pause.
2. **Trip-scoped favorites**: a bookmark saved during a trip lands in that trip's tab (OM has global lists only).
3. **Android Auto guidance face fed by real app state**, with a validated Dart↔Kotlin contract and car command dispatch.
4. **Trip memory**: recorded tracks are tagged with the trip and surfaced in the trip sheet.
5. **Convoy-aware navigation**: regroup/waypoint routing (stops are first-class up to 5, avoid options honored) with member pins/live positions, quick messages and trip vibe.
6. **Dead-zone honesty**: explicit offline banner + never-throw degradation across routing/search/place/track/bookmark operations.
7. **Zero-cost keyless stack** throughout (OSM tiles, OSRM/Valhalla, Photon/Nominatim, Wikipedia, OpenTopoData) — no API keys or accounts.

## 7. Verification & outstanding device checks

- Verified here: `flutter analyze` 0 issues; **754/754** tests; JVM car tests 18/18 (Gradle JDK 21); golden test stable on second run; all network features tested against fakes with empty/offline fallbacks.
- Not verifiable in this environment (documented, not claimed): Android Auto DHU run, native camera framing visual check, real-GPS drive with voice prompts, `adb VIEW` deep-link check, OpenTopoData daily-quota exhaustion UX.

## 8. Suggested next increments (backlog, not blocking parity)

1. Opt-in contour/hiking overlays (OpenTopoMap/Waymarked tiles probed working; default-off + attribution).
2. Share-my-location row, offline route cache, KML import.
3. Transit probe with Transitous (coverage + terms) before any implementation.
4. Device verification matrix and Play data-safety/Auto submission prep.
