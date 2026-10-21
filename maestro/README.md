# Navora UI tests (Maestro)

Black-box UI tests. No app-code integration needed — Maestro drives the
compiled APK/IPA via the Flutter semantics tree. Docs: https://maestro.dev/

## Run

```sh
maestro test maestro/                              # full suite (skips wip)
maestro test maestro/ --include-tags=smoke         # smoke only
maestro test maestro/ --include-tags=navigation   # nav journeys only
maestro test maestro/ --exclude-tags=regression    # skip slow tests
maestro test maestro/journeys/smoke_launch.yaml    # one flow
maestro check-syntax maestro/journeys/<flow>.yaml  # validate without device
```

Needs one booted target: Android emulator (`MedTrail_API35`) or `chromium`
for web. See `maestro list-devices`. APK under test: `com.navora.navora`.

Device notes (learned the hard way):
- Prefer the emulator for suites: physical OEM phones (vivo tested) kill
  the Maestro driver mid-run and shared human use races the taps.
- Keep the device screen on and hands off during a run.
- Use `--no-reinstall-driver` for repeat runs; drop it after a Maestro
  upgrade or when the driver misbehaves.
- Target one device explicitly when several are attached:
  `maestro test --udid <deviceId> maestro/`.

## Layout

```text
maestro/
  config.yaml        # appId, discovery (journeys/**), wip exclusion, smoke order
  elements/          # Page objects: selectors live HERE, never in journeys/
    loadElements.yaml
    home.js trips.js
  journeys/          # One user journey per file, independent and re-runnable
```

## Rules for new tests

1. **One journey per file**, named `<tag>_<what>.yaml`. Every flow starts with:
   ```yaml
   - runFlow: ../elements/loadElements.yaml
   - launchApp:
       clearState: true
   ```
   Flows must be independent — `clearState: true` on every launch, no
   cross-flow state.
2. **Never hardcode selectors in journeys.** Add them to `elements/*.js`
   (`output.<screen>.<name>`) and reference `${output.<screen>.<name>}`.
3. **Assert, don't sleep.** Use `extendedWaitUntil` (with timeout) for async
   UI; never fixed waits. Prefer `scrollUntilVisible` over raw `swipe`.
4. **Tag every flow**: `smoke` (fast, gating, <1 min), `regression`
   (full journeys), `navigation` (guidance journeys — needs GPS/network),
   `wip` (unstable — excluded from default runs by
   `config.yaml`; remove the tag to promote, don't delete the test).
5. **Label non-obvious steps** (`label:`) and screenshot key screens
   (`takeScreenshot`) for failure triage.
6. Keep suites parallelizable — Maestro Cloud caps a run at ~20 min.
7. Match composite semantics with prefix regex (`'Next maneuver[\s\S]*'`):
   Maestro matches the whole node, and Flutter merges child text into the
   parent label. Exact strings fail on merged nodes.
8. Exit guidance via the banner X (`End navigation`), never the sheet's
   `End` button — the sheet re-renders every second during a drive and the
   button moves under the tap.

## Navigation journeys

- `regression_demo_convoy` — offline: starts the canned demo convoy,
  navigates, runs the simulated drive ("Simulate drive" = fast mode,
  synthetic GPS at 12 m/s), then ends. Covers banner, maneuver guidance,
  sim engage/stop, and exit-to-map.
- `regression_navigate_bhosari` — live: searches Bhosari, navigates from
  current location, simulated drive, then ends. Needs network (Photon +
  OSRM); falls back to the canned route offline.

Both assert mid-drive state, not arrival — driving 12.5 km to the
destination would take ~17 min. The sim speed is fixed in
`lib/features/navigation/drive_simulator.dart`, not a UI setting.

## Making widgets testable (Flutter)

Maestro cannot see Flutter `Key`s — it reads the semantics tree. When adding
UI, expose stable identifiers (available Flutter 3.19+):

```dart
Semantics(
  identifier: 'home_search_bar', // stable: never changes with locale/A-B tests
  child: TextField(decoration: const InputDecoration(hintText: 'Search here')),
)
```

then target with `- tapOn: { id: "home_search_bar" }` and mirror it in
`elements/*.js`. Priority widgets still on raw text: search bar, bottom nav
(Explore/You/Contribute), Create/Join trip buttons, Navigate/Share/End
navigation. Text selectors break on rewording or i18n — identifiers don't.

## CI sketch

```sh
flutter build apk --debug
# boot emulator, then:
maestro test maestro/ --include-tags=smoke
```

Gate merges on the smoke exit code; run full `regression` nightly or on
release branches. Pass secrets via `-e NAME=value`, never in YAML.
