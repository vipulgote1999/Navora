# Post-merge verification — 2026-12-03

Consolidation of the Organic Maps parity branch into `main`, plus the
device-verification pass that followed.

## Branch consolidation

| Step | Result |
|---|---|
| `feat/navora-organicmaps-parity` → `main` | Fast-forward, 197 files, `+37,793 / −1,284` |
| Untracked research doc | Committed separately as `docs: Android Auto testing research` |
| `main` pushed | `origin/main` advanced from `4e33381` to `693ac1d` |
| Review workspace | Fast-forwarded to the same commit; no unique work lost |

## Gates on `main`

- `flutter analyze` → **No issues found**
- `flutter test` → **849 passed / 0 failed** (848 before the drawer fix + 1 regression test)
- Android debug build → **succeeded** (`app-debug.apk`), Gradle JDK 21
- Maestro suite → **5/5 flows passed** (1 m 29 s) on `emulator-5580`:
  `smoke_launch`, `smoke_create_trip`, `smoke_join_trip`,
  `regression_demo_convoy`, `regression_navigate_bhosari`

## Defect found and fixed

The join-trip smoke flow failed because tapping a drawer entry left the
drawer open behind the pushed screen. Back from `JoinTripScreen` returned
to the open drawer, not the map, and the drawer's auto-focused code field
added a keyboard-back step on top.

Fix: `TripDrawer` now closes the drawer before pushing Create, Join,
Saved trips, Bookmarks, Tracks or Settings. The post-selection
`Navigator.pop()` calls were removed because the drawer is already closed,
so returning from a screen no longer risks popping the map route.

- Code: `lib/features/home/widgets/trip_drawer.dart`
- Regression test: `test/home/vibe_drawer_test.dart` —
  "drawer closes before pushing; back returns to the map"
- Commit: `fix(drawer): close drawer before pushing screens`

## Environment notes

The first device run used the shared `NovelSpeak_API35` AVD with only
1.5 GB RAM while another app (`com.posepal.pose_pal`) was running. Navora
was ANR'd in `GeolocatorLocationService` under CPU starvation, and a
parallel MedTrail automation later took over the emulator. The passing
run used a dedicated port (`emulator-5580`), 3 GB RAM, the pose app
disabled, and animations off. The failures were environmental except for
the drawer defect above.

## Follow-up delivered: share live location (2026-12-03)

- Drawer trip action (`Share my location`, 48 dp + Semantics) shares the
  current fix as an OSM coordinate link named for the active trip.
- No fix → "Waiting for a GPS fix"; no invented coordinates.
- Fixed the coordinate OSM fallback URL: it previously emitted
  `...#%23map=...` and omitted the host path slash, so shared links were
  malformed.
- Tests: helper + URL formatting + both drawer paths; full suite
  **854 passed / 0 failed**, `flutter analyze` clean.

## Next increments (unchanged backlog)

1. Opt-in contour/hiking overlays (OpenTopoMap/Waymarked; default-off + attribution).
2. Offline route cache, KML import.
3. Transitous coverage/terms probe before transit work.
4. Device matrix for Android Auto DHU, real-GPS drive/TTS, and Play/Auto submission prep.
