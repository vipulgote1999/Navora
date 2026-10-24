# Navora × Organic Maps — Parity & Improvement Charter

- **Status:** decided (Lead direction; inputs to parity matrix + implementation plan)
- **Branch:** `feat/navora-organicmaps-parity`
- **Date:** 2026-10-24
- **Evidence owners:** `organicmaps-re` (RE report), `navora-auditor` (baseline), Lead (direction + final synthesis)

## 1. Target selection — decided

**Primary target: Organic Maps** (`app.organicmaps`, v2026.09.29-32, F-Droid APK).
**Delta target: CoMaps** (`app.comaps.fdroid`, v2026.10.05-19) — active community fork of Organic Maps; used to catch features OM lacks and to distinguish "Organic Maps decided not to" from "not built yet".

Why this is "the best free open-source maps app" (evidence, not taste):

| Evidence | Value |
|---|---|
| Organic Maps GitHub `organicmaps/organicmaps` | 15,753 stars, actively maintained (updated 2026-10-24) |
| Install base | "over 6 million users worldwide" (project README) |
| Store presence | App Store, Google Play, Huawei AppGallery, F-Droid, Accrescent, Obtainium |
| Product promise | 100% offline maps/search/navigation, no ads, no tracking, no account, OSM data, biweekly data updates |
| Feature surface (project README) | detailed offline maps; cycling/hiking routes; contour lines, elevation profiles, peaks, slopes; turn-by-turn walking/cycling/car + voice guidance; subway maps + public transport routes; fast offline search; bookmarks/tracks import-export (KML, KMZ, GPX, GeoJSON); dark mode; per-region downloads; Wikipedia POI articles |
| Latest release notes (F-Droid 2026.09.29-32) | improved alternatives + ETAs, optimize order of intermediate stops, add/replace stop buttons, selected alternative preserved during navigation, track recording fixes, KMB import |
| License | OSS (Apache-2.0 lineage; ODbL data) — safe reference for behavior/UX, not for copying code |

Alternatives considered: OsmAnd (6.1k stars, feature-rich but heavy/cluttered UI and GPL plugin model), CoMaps (fork, smaller install base) — both remain useful deltas but Organic Maps is the canonical "free Google Maps alternative" and the clearest parity bar.

## 2. What "parity" means here

Parity is **capability-level and behavior-level**, adapted to Navora's stack — not source porting.
Organic Maps is Java/Kotlin UI over a large C++ core (`liborganicmaps.so` ≈ 15.6 MB: renderer, offline routing engine, search index, MWM storage). Navora is Flutter + MapLibre + keyless OSM services (OpenFreeMap tiles, OSRM/FOSSGIS, Valhalla, Photon/Nominatim) + Firebase. Therefore:

- **Direct parity** = a user can do the same job in Navora and sees the same class of result/feedback.
- **Equivalent parity** = the job is done another way (online free API, local computation, cached data) with honest degradation when a free service is unavailable.
- **Intentional delta** = deliberately not built (documented with rationale), e.g. offline turn-by-turn routing engine, OSM map editor, GTFS transit engine.

Every matrix row must state which of the three it is.

## 3. Non-negotiable constraints

1. **Zero cost / keyless only.** No paid API, no keyed provider. Existing free services: OpenFreeMap (vectors), Esri World Imagery (satellite, non-commercial caveat), OSRM hosts (router.project-osrm.org, FOSSGIS), Valhalla, Photon, Nominatim, Overpass, Firebase (Spark). Any new network dependency must be free, keyless, and bounded by fair-use.
2. **No fabricated data.** If a service cannot supply tolls/traffic/speed limits, the UI must not invent them (existing rules: toll chip null-gated, traffic is a state flag). Parity work must not weaken this.
3. **Graceful degradation.** Network failure → empty/null state + retry, never a throw to the UI; offline → clearly marked degraded, never a blank screen.
4. **Accessibility & touch.** 48 dp minimum targets, explicit Semantics labels, text scaling safe.
5. **TDD.** Failing test first for every behavior; `flutter analyze` clean and `flutter test` green at each wave end.
6. **No regression of Navora differentiators** (see §5). Any task touching convoy/trip/Auto code must keep its tests green.

## 4. Parity scope tiers

| Tier | Meaning | Examples (to be refined by the parity matrix) |
|---|---|---|
| **P0** | Core Google-Maps-class table stakes; without these Navora is not a maps app | category/POI search + place details, bookmarks/favorites, route planning UX (alternatives, stops, avoid options honored), turn-by-turn quality (voice, next-step preview, reroute), map style & night mode, search history, coordinate/ruler basics |
| **P1** | Content depth that makes OM better than a bare map | Wikipedia/POI enrichment, tracks recording + GPX/KML import-export, elevation profile, per-category icons/colors, share place/route, offline data story (cache/offline packs or honest offline mode), settings surface completeness |
| **P2** | Advanced/fork-differentiating | contour lines, public transport/subway data, hillshade/3D, ruler/elevation, multi-region download manager |
| **Non-goals (documented)** | Not feasible/valuable on the current stack | offline vector routing engine (OSRM online), OSM editor, GTFS transit engine, proprietary POI/photos, account systems beyond Firebase trips |

## 5. Navora differentiation thesis ("improve", not just match)

Organic Maps is a **single-player offline map**. Navora is a **multiplayer trip companion**. Parity work must make Navora feel complete as a map/nav app *without* turning it into a clone:

- Keep and extend: convoy group trips, live member positions, quick messages, trip vibe, join codes, Android Auto navigation face, driver-safe UI, zero-cost keyless services.
- Improvement candidates to validate against the parity matrix (must be cheap, testable, and honest):
  - **Group-aware navigation**: regroup/waypoint routing to a member's position, leader-follow camera mode, shared ETA/arrival board, member proximity alerts.
  - **Offline-tolerant convoy**: queued position/message writes and replay on reconnect (road trips cross dead zones), explicit stale/offline indicators.
  - **Shared places**: trip-scoped bookmarks/favorites lists (both OM parity and convoy value).
  - **Car-first**: extend the existing Android Auto face with the same guidance quality as phone.
  - **Trip memory**: track recording + GPX export of the driven route per trip (OM parity reused for groups).
- "Improve" acceptance: each improvement must be (a) implemented behind existing providers, (b) covered by tests, (c) documented in the final report as exceeding Organic Maps.

## 6. Deliverables & evidence rules

| Path | Owner | Content |
|---|---|---|
| `docs/parity/01-navora-audit.md` + `.rea/work/navora/navora-capabilities.json` | navora-auditor | Current capability baseline |
| `docs/parity/02-organicmaps-re.md` + `.rea/work/om/feature-inventory.json` + `INDEX.md` | organicmaps-re | RE evidence + CoMaps delta |
| `docs/parity/03-parity-matrix.md` | parity-architect | Row-per-capability decision matrix |
| `docs/parity/04-implementation-plan.md` | parity-architect | TDD wave/task breakdown |
| `docs/parity/05-final-report.md` | Lead | Parity achieved, deltas, improvements, verification evidence |

Evidence rules (REA): every claim cites a path (source file:line / decompiled class / evidence file). Observations ≠ inferences ≠ unknowns. Negative searches are bounded. A capability is only "parity" when a Navora test proves the behavior.

## 7. Verification gates

1. `flutter analyze` → 0 issues.
2. `flutter test` → all green (baseline recorded by auditor).
3. No new keyed/paid service; grep for `http` additions reviewed against §3.1.
4. No fabricated data paths added (toll/traffic/speed-limit rules respected).
5. Differentiator tests (convoy, trips, car) still green.
6. Final report links each delivered parity row to the test(s) and file(s) that prove it.

## 8. Team

- **Lead** — direction, RE target decision, final synthesis/report, verification, commits.
- **navora-auditor** — capability baseline (task-1).
- **organicmaps-re** — RE evidence (task-2).
- **parity-architect** — matrix + plan (task-3, blocked on 1+2).
- **Implementers** — spawned per wave after the plan (disjoint file scopes).
