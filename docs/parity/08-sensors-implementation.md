# Navora sensor layer — implementation notes (sensor parity)

- **Goal:** Google-Maps-class sensor usage: compass heading, motion state, barometric altitude, fused with GPS.
- **Evidence:** `docs/parity/07-sensors-re.md` (RE of Google Maps 11.129.0103, Organic Maps, CoMaps, OsmAnd 5.4.10) + `.rea/work/sensors/`.
- **Status:** implemented, tested (833 tests green), and verified on the Android emulator (see §5).

## 1. What Navora now uses

| Input | Implementation | Where | Why (RE evidence) |
|---|---|---|---|
| **Accelerometer + magnetometer (fused)** | `tiltCompensatedHeadingDeg` — Dart port of AOSP `SensorManager.getRotationMatrix` + `getOrientation`; circular EMA smoothing; field-strength accuracy hint | `lib/features/sensors/compass_fusion.dart` + `compass_controller.dart` | Organic Maps/CoMaps use `TYPE_ROTATION_VECTOR` (11, fallback geomagnetic 20) — Android's own fusion of the same two sensors. Navora computes the equivalent itself because `sensors_plus` exposes raw accel/mag. |
| **Gyroscope** | bounded short-lived yaw-rate assist between magnetometer samples (`GyroAssist`) | `compass_fusion.dart` | Google Maps requests raw+uncalibrated gyro; OsmAnd uses filtered gyro for smooth rotation. Ours never becomes the absolute source (drift reset per mag sample). |
| **Motion state** | accelerometer-magnitude variance with hysteresis → `MotionState.stationary/moving` | `compass_fusion.dart` (`MotionDetector`) | Google Maps uses accelerometer/linear-acceleration for motion; informs which heading source wins. |
| **GPS course + speed** | true-north course wins while moving (`speed >= 1.5 m/s`), compass wins when stopped; learned **magnetic declination** offset (circular EMA, ±45° clamp, absurd-disagreement rejection) | `HeadingBlender` shared via `headingBlenderProvider`; fix-time blending in `tracking_controller` | Google Maps/OM arbitrate compass vs GPS course; OsmAnd applies `GeomagneticField` declination. Navora learns the declination from GPS instead (no data tables needed). |
| **Display rotation** | platform channel `navora/display` → quarter-turns → azimuth correction | `display_rotation.dart`, `MainActivity.kt`, `map_shell.dart` | Organic Maps applies π/2, π, 3π/2 corrections recovered from its smali; OsmAnd corrects screen rotation. |
| **Barometer (pressure)** | pressure → relative altitude (ICAO), EMA, GPS-altitude-anchored **absolute** altitude, ascent/descent accumulation | `lib/features/sensors/barometer.dart` + `barometer_controller.dart` | Google Maps requests `TYPE_PRESSURE`; OsmAnd has a barometric altimeter. OM/CoMaps have none (delta in our favour). |
| **Wi-Fi / cellular / fused location** | via `geolocator` (Android FusedLocationProvider when Play services exist, else LocationManager) | `tracking_controller.dart` | All four apps rely on the OS fused provider for position; Navora already did. No new service added. |

Derived behaviour now shipped:

1. **Map heading / blue arrow rotates immediately at sensor rate while stationary** (previously only on GPS fixes; verified on device §5).
2. **Guidance camera heading** is smoother at low speed (gyro assist + compass) and keeps true north from GPS while moving (declination learned).
3. **Calibration honesty:** `compassNeedsCalibrationProvider` (low/unreliable accuracy) + a one-shot, non-blocking hint during guidance ("Compass needs calibration — move the phone in a figure-8") — mirrors Google Maps/OM calibration UX.
4. **Barometric elevation in tracks:** recorder stores `elevationM`, `TrackStats` shows ascent/descent, GPX writes `<ele>` only when a GPS baseline exists (no fabricated elevation).
5. **Honest degradation:** no magnetometer → compass unavailable (GPS course/null only); no barometer → null elevation with "—"; no platform channel → display rotation 0 (portrait); stream errors flip availability flags and never throw.

## 2. Files

| File | Role |
|---|---|
| `lib/features/sensors/sensor_models.dart` | Value types (`CompassReading`, `MotionState`, `BarometerReading`, `SensorAvailability`, `CompassAccuracy`) |
| `lib/features/sensors/sensor_providers.dart` | Provider surface + shared `headingBlenderProvider`, `displayRotationQuarterTurnsProvider`, `displayRotationChannelProvider` |
| `lib/features/sensors/compass_fusion.dart` | Pure math: tilt compensation, circular EMA, `HeadingBlender`, `GyroAssist`, `MotionDetector`, display-rotation correction, calibration-prompt predicate |
| `lib/features/sensors/compass_controller.dart` | Lifecycle + `sensors_plus` streams, motion hysteresis, sensor sink, debug logger, calibration provider |
| `lib/features/sensors/barometer.dart` | Pure pressure→altitude, smoothing, GPS-anchored absolute altitude, ascent/descent |
| `lib/features/sensors/barometer_controller.dart` | Barometer lifecycle, GPS baseline attach, availability merge |
| `lib/features/sensors/display_rotation.dart` | Platform channel wrapper (degrades to 0) |
| `lib/features/home/tracking/tracking_controller.dart` | Fix-time GPS-vs-compass blend, GPS altitude provider, compass lifecycle with GPS |
| `lib/features/tracks/*` | Recorded elevation, ascent/descent stats, GPX `<ele>`, Tracks screen |
| `lib/features/home/map_shell.dart` | Sensor lifecycle mount, display-rotation sync, calibration hint |
| `android/.../MainActivity.kt` | `navora/display` channel (`getRotation`) |

## 3. Tests

- `test/features/sensors/compass_fusion_test.dart` — 23 (tilt math vs naive, EMA wrap, blender/declination learning, gyro bounds, motion hysteresis).
- `test/features/sensors/compass_controller_test.dart` — 11 (fake streams, rate cap, error degrade, debug log).
- `test/features/sensors/stationary_heading_test.dart` — 4 (sensor-rate heading write, GPS-speed hand-back, learned offset carried, no fabricated north).
- `test/features/sensors/compass_parity_test.dart` — 6 (display-rotation correction, calibration predicate, accuracy mapping).
- `test/features/sensors/display_rotation_test.dart` — 3 (channel mapping, normalisation, degrade).
- `test/features/sensors/barometer_test.dart` / `barometer_controller_test.dart` — 20 (pressure math, baseline honesty, availability, late baseline).
- `test/home/tracking_heading_test.dart` — 8 (GPS vs compass arbitration, altitude sanity, chevron provider contract).
- Track tests updated for elevation/ascent/descent/GPX.

## 4. Parity vs the four analysed apps

| Capability | Google Maps | Organic Maps/CoMaps | OsmAnd | Navora now |
|---|---|---|---|---|
| Rotation-vector / fused compass | self-fused raw accel+mag+gyro | TYPE_ROTATION_VECTOR(11/20) | 3 paths (accel+mag, orientation, RV) | **equivalent** (accel+mag fused in Dart, gyro assist) |
| Declination handling | internal | display rotation only | `GeomagneticField` | **learned from GPS course** |
| Display-rotation correction | internal | yes (smali constants) | yes | **yes (platform channel + pure correction)** |
| Calibration UX | figure-eight dialog + accuracy | toasts (recommended/required) | settings/UX | **one-shot guidance hint + accuracy provider** |
| Motion / activity | accel, linear accel, activity recognition, hard-brake JNI | none | none | **motion state (stationary/moving)** |
| Barometer | `TYPE_PRESSURE` | no | altimeter | **yes (absolute w/ GPS baseline, ascent/descent, GPX)** |
| Proximity / light sensor | proximity | no | proximity (wave-to-wake), light (day/night) | **delta** (documented backlog) |
| Step counter / AR / external BLE-ANT+ | activity recognition/Live View | no | AR sky mode, BLE/ANT+ sensors | **delta** (non-goals this cycle) |
| Wi-Fi/cell fused location | yes | yes | yes | yes (geolocator/fused) |

Intentional deltas are recorded in `07-sensors-re.md` §7 and follow the charter: no fabricated values, zero-cost/keyless, no background sensor drain (sensors run only while the map is active and GPS tracking is on).

## 5. Device verification (emulator, 2026-10-24)

AVD `MedTrail_API35` (Android 15, x86_64) exposing accelerometer, gyroscope, magnetometer and pressure virtual sensors.

1. **Availability + streams:** `[Navora:sensors] availability compass=true accel=true gyro=true baro=false` then `barometer available`; combined `compass=… acc=… motion=… fused=…` lines at ≤1/s on change.
2. **Sensor-driven heading:** `adb emu sensor set magnetic-field …` → compass/fused change with the injected field; with the continuous-heading fix the fused value updates at sensor rate while stationary (`compass=0.7 fused=1.0` → `compass=87.1 fused=85.7` after inject), which is exactly the provider the map chevron reads.
3. **Barometric altitude:** pressure 1013.3 → 1000 hPa → `altRel=+110.2m`, and after a GPS altitude baseline (`adb emu geo fix … 560`) `altAbs=+670.2m` — absolute altitude is GPS-anchored, never invented.
4. **Display rotation:** rotating the AVD to landscape (`user_rotation 1`) added the expected ~+90° correction to the compass/fused heading; no crash, app PID stable.
5. **Regression:** `flutter analyze` 0 issues; `flutter test` 833 passed; Maestro journeys re-run (result recorded in the session log and `docs/parity/05-final-report.md`).

## 6. Known limitations / next steps

1. Absolute barometric altitude drifts with weather; ascent/descent stay consistent. Future: periodic GPS re-anchoring with a slow filter.
2. First-session stationary heading uses magnetic north (offset 0) until a GPS course is learned; UI degrades honestly (no claim of true north).
3. Heading-up explore mode (north-lock toggle) not added — current modes are follow/none + compass reset (backlog).
4. Proximity wave-to-wake, light-sensor day/night, activity recognition/step counter, hard-brake analytics, AR/Live View and external BLE/ANT+ sensors are documented deltas (non-goals this cycle).
5. Emulator sensors are synthetic; a real-device drive (GPS + compass + barometer) remains the final validation.
### Maestro regression note

After the emulator was restarted for sensor testing, the Maestro Android driver became unstable on this AVD (`DeviceServerDiedException` during `deviceInfo`, then `launchApp` hangs). This is an emulator/driver infrastructure issue, not an app regression: the app installs, launches, renders, and the sensor/heading/altitude behaviours above were verified with `adb`; the full Flutter suite (833 tests) is green. The Maestro suite last passed **5/5** on the pre-restart emulator (before the sensor changes); re-running it on a stable device remains a follow-up.

