# Navora × Organic Maps — final parity report (living draft)

- Branch: `feat/navora-organicmaps-parity` · Base: `main@67f16b4`
- Primary target: Organic Maps `app.organicmaps` 2026.09.29-32 (F-Droid APK, sha256 654a736d…f8bc)
- Delta target: CoMaps `app.comaps.fdroid` 2026.10.05-19 (sha256 90b091be…dc46)
- Evidence: `docs/parity/00-charter.md`, `01-navora-audit.md`, `02-organicmaps-re.md`, `03-parity-matrix.md` (222 rows), `04-implementation-plan.md` (13 tasks), `.rea/work/` evidence tree, `.rea/work/lead/probes.md`, `.rea/work/parity/w3-decisions.md`.

## 1. Method

1. Selected target from measured evidence (Organic Maps: 6M+ installs, 15.7k GitHub stars, offline/privacy OSM app; CoMaps used as active-fork delta).
2. Reverse-engineered the shipped F-Droid APK with REA + garlic/apktool: 3,329 decompiled classes, 442 JNI exports, full manifest/strings/preferences/assets inventory, CoMaps string diff → `02-organicmaps-re.md` (144 capabilities).
3. Audited Navora on the same axes → `01-navora-audit.md` (132 capabilities, evidence file:line, 273-test baseline).
4. Probed every candidate free service before planning (Photon category search, Nominatim lookup, Wikipedia, OSRM exclude, Valhalla avoid, OpenTopoMap/Waymarked tiles, OpenTopoData elevation, Transitous, flutter_tts, OpenFreeMap styles).
5. Built the decision matrix (222 rows: 144 OM + 70 Navora + 8 improvements; 34 P0) and a 13-task TDD plan.
6. Implemented in waves with separate agents, disjoint file scopes, full-suite gates, and Lead commits/verification.

## 2. Delivered in this cycle

| Wave | Task | Result | Tests |
|---|---|---|---|
| W0 | W0-1 nav correctness, route framing, dead-stack removal | **done** (commit 73327ef) | +28 |
| W0 | W0-4 group trips reachable (create/join/saved/QR) | **done** (commit 73327ef) | +29 |
| W0 | W0-2 Android Auto bridge + nav FGS | in progress | — |
| W1 | W1-2 category search + history + viewport bias | in progress | — |
| W1 | W1-4 voice guidance TTS | queued | — |
| W1 | W1-5 deep links + offline state | queued | — |
| W1 | W1-1 place details sheet | blocked | — |
| W1 | W1-3 bookmarks/favorites | blocked | — |
| W3 | W3-1 P2 decision sweep + no-fabricated-data guard | memo + guard test landed | +5 |

**Baseline gate:** `flutter analyze` → No issues; `flutter test` → 325 passed / 0 failed (independently re-run by Lead on 73327ef).

## 3. Parity decisions (from 222-row matrix)

- 137 rows planned across 13 tasks; 58 already at parity/protected; 27 deliberate backlog.
- Parity types: 27 DIRECT, 103 EQUIVALENT-VIA-FREE-API, 57 INTENTIONAL-DELTA, 35 OUT-OF-SCOPE.
- Documented intentional deltas: offline vector packs/MWM (no Maplibre offline API), speed limits/cameras/live traffic/toll prices (no verified free source), GTFS transit (coverage unverified), OSM editor/reviews, MWM/KMB/Wear/widgets/CarPlay/cloud sync, OSM-API bbox fallback.
- Adopted follow-ups: elevation (OpenTopoData), opt-in contour/hiking overlays (OpenTopoMap/Waymarked, default-off), ruler, share-my-location, offline route cache/last viewport.

## 4. Navora improvements beyond Organic Maps (differentiators)

- Group trips are first-class and now reachable: create/join/saved lists, join preview, QR share link `navora://join/`, leave + privacy pause.
- Convoy live positions/quick messages/vibe remain the product differentiator; parity work integrates without assuming a live backend.
- Android Auto navigation face wired to real app state (in progress).
- Trip-scoped bookmarks and saved routes (planned) pair OM's favourites with group travel.

## 5. Verification

- `flutter analyze` clean; `flutter test` green at every committed wave (325 after Wave 0).
- Evidence tree reproducible from `.rea/work/om/commands.log` and `.rea/work/navora/navora-capabilities.json`.
- Device-only checks still owed (documented): native camera framing visual check, Android Auto DHU run, real GPS drive.

## 6. Open items / next wave

Fill in as waves complete: W0-2, W1-2, W1-4, W1-5, W1-1, W1-3, Wave 2 (tracks/GPX, settings/styles, Valhalla avoid, enrichment/a11y).
