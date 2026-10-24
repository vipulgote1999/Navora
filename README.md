# Navora

Navora is a **free group-trip navigation** app for Android (Flutter): a map,
turn-by-turn guidance and a live convoy view in one screen, so a group of
vehicles can ride the same route together.

Everything the map and routing stack uses is **free and keyless** — there is no
paid API, no API key and no account requirement for the core experience.

## What is in the app

| Area | What it does | Notes |
|---|---|---|
| Map | MapLibre vector map (OpenFreeMap tiles), standard / dark / satellite styles, 3D drive camera, member pins, POI pins, search pin | Satellite uses Esri World Imagery, which is **non-commercial only** |
| Routing | Keyless OSRM: drive (`router.project-osrm.org`), bike + walk (FOSSGIS host), alternates, up to 3 stops, mode tabs with independent Drive/Bike/Walk ETAs | No tolls/traffic/speed limits are invented — the UI shows an honest empty state |
| Guidance | Maneuver banner (then-strip, lanes, road shields), step itinerary, ETA sheet, speed pill, re-center, auto-reroute on deviation, arrival confirmation | Voice guidance is not implemented yet |
| Search & places | Photon autocomplete with Nominatim fallback, cached and debounced; nearby OSM POIs via Overpass | Fair-use limits are respected in code |
| Group trips | Create/join a trip by code (mock data source today), live member positions (mock), demo convoy with scripted riders, trip vibe sheet | Group features are **mock/demo-backed** in this build; Firebase dependencies exist but no backend is wired yet |
| Android Auto | Native Car App Library face (templates, guidance, trips) mirrored from Dart over a MethodChannel | Needs the Play-distributed build — see docs/ANDROID_AUTO.md §7 |

## Stack

- Flutter (Dart 3.12) + Riverpod state management
- MapLibre GL (native map surface) + `latlong2` coordinate models
- Keyless HTTP: OSRM / FOSSGIS, Photon / Nominatim, Overpass, OpenFreeMap, Esri
- Firebase Auth / Firestore dependencies for later backend waves (currently mock providers)

## Run and verify

```bash
export PATH="/home/vipul/flutter/bin:$PATH"
flutter pub get
flutter run                      # debug build on a connected device
flutter analyze                  # must be clean
flutter test                     # full suite must be green
```

There is no key to provision: copy `.env.example` to `.env` only if you need a
Firebase project id or the mock-mode flags.

## Repository layout

```
lib/features/home/          map shell, MapLibre canvas, search bar, FABs, sheets
lib/features/navigation/    routing repository, route models/providers, drive camera
lib/features/trips/         trip models, mock data source, demo convoy
lib/features/car/           Dart <-> Android Auto contract
android/                    Flutter host + Kotlin Car App Library face
docs/                       product/parity documentation (start with docs/parity/00-charter.md)
test/                       unit + widget tests (the proof gate for every change)
```

## Documentation

- [Parity charter](docs/parity/00-charter.md) — target, constraints, non-goals
- [Baseline audit](docs/parity/01-navora-audit.md) — capabilities, dead code, regression risks
- [Parity matrix](docs/parity/03-parity-matrix.md) and [implementation plan](docs/parity/04-implementation-plan.md)
- [Android Auto](docs/ANDROID_AUTO.md) — current car scaffolding, limits, distribution constraint

## Honest limits

- Offline turn-by-turn routing is out of scope (OSRM is online); offline map
  style failure shows a retry card instead of a blank screen.
- No tolls, live traffic or speed-limit data: the free routing hosts do not
  expose them, so the app never fabricates them.
- Group features are demo/mock-backed until the Firebase wave lands.
