# Sensor usage RE: Google Maps vs Organic Maps / CoMaps vs OsmAnd (+ Navora baseline)

- **Task:** `task-19` · **Owner:** `organicmaps-re` · **Date:** 2026-10-24 · **Branch:** `feat/navora-organicmaps-parity`
- **Method:** static reverse engineering (REA + android-re-toolkit). apktool 3.0.3 for resources, garlic 1.8 for
  Java decompile, jadx 1.5.6 as a second decompiler where garlic's control-flow recovery was lossy, aapt2 for
  badging/fingerprints, apksigner, nm/readelf/strings for native libs, adb for pulling one local artifact.
  **No runtime sensor observation, no device interaction beyond read-only `adb pull`.**
- **Raw evidence root:** [.rea/work/sensors/](../../.rea/work/sensors/) — see
  [INDEX.md](../../.rea/work/sensors/INDEX.md) for path-by-path confidence, and
  [sensor-capability-matrix.csv](../../.rea/work/sensors/sensor-capability-matrix.csv) for the machine-readable matrix.
- **Confidence convention:** **high** = direct artifact observation (manifest/decoded resource/decompiled code/
  native symbol/string); **medium** = derived from 2+ artifacts or a decompiler-recovered branch; **low** =
  inference from naming/absence or external docs.
- **External-doc content** (Google Maps Help / Android developer docs) is explicitly labelled
  `EXTERNAL-DOC` and never mixed into binary-verified statements.

---

## 0. Verdict in one page

**The sensor gap is not where the parity brief assumed.** Organic Maps and CoMaps are almost sensor-minimal:
their **only device-sensor use** in the shipped APKs is the *rotation vector* compass
(`TYPE_ROTATION_VECTOR` 11, fallback `TYPE_GEOMAGNETIC_ROTATION_VECTOR` 20, `SENSOR_DELAY_GAME`) plus location
providers. Everything else (accelerometer, gyroscope, magnetometer, pressure, light, proximity, step counter)
is a **bounded negative** in `app.organicmaps` — no imports, no `TYPE_*` references, no settings. Their compass
UX is, however, unusually complete for such a small sensor surface: accuracy → calibration-recommended/required
toasts, display-rotation correction, a saved north value, calibration strings, and car-compass fallback for
Android Auto.

**OsmAnd is the sensor-heavy free app.** Binary-verified: two compass implementations (raw
accelerometer+magnetometer at `SENSOR_DELAY_GAME` when "magnetic field sensor compass" is enabled or no
orientation sensor exists; otherwise `TYPE_ORIENTATION` 3 with `TYPE_ROTATION_VECTOR` 11 fallback), a Kalman
filter option, geomagnetic declination correction (`GeomagneticField`), screen-rotation correction, 50 ms
sensor-event throttle with a single-thread executor, **light sensor** day/night switching, **proximity sensor**
"wave to wake" screen handling, and an **AR star-map mode** (`StarMapARModeHelper`: rotation vector +
accelerometer + magnetometer + `remapCoordinateSystem` + adaptive smoothing). It also has external
BLE/ANT+ sensor plugins (heart rate, bike speed/cadence/power/temperature), an OBD-II vehicle-metrics plugin, and
many sensor *settings* (`use_magnetic_field_sensor_compass`, `use_kalman_filter_compass`,
`daynight_mode=sensor`, `turn_screen_on_sensor`, `ROTATE_MAP`, `map_screen_orientation`).

**Google Maps, contrary to the task premise, was available as a local artifact** — the AVD system image ships
`com.google.android.apps.maps` 11.129.0103 at `/product/app/Maps/Maps.apk`, pulled read-only and analysed. It is
the richest sensor consumer of the three: raw accelerometer, magnetometer (raw + uncalibrated), gyroscope (raw +
uncalibrated), gravity, linear acceleration, game-rotation-vector, pressure/barometer, proximity; JNI-side
"sensor signal processing"/hard-brake detection; compass calibration UX with high/medium/low accuracy and a
figure-eight Lottie animation; Live View AR with tilt-to-enter; car compass modes; `ACTIVITY_RECOGNITION` and
`ACCESS_BACKGROUND_LOCATION` permissions.

**For Navora the actionable read is narrow and cheap.** A Google-Maps-class map app needs exactly three sensor
behaviours to *feel* right: (1) a tilt-compensated compass heading with honest accuracy/calibration states,
(2) map rotation modes (north-up / follow-heading / manual) with a reset affordance, and (3) barometric
*relative* altitude fused with GPS altitude (never fabricated absolute altitude). Everything else — Google's
Live View AR, hard-brake detection, OsmAnd's light/proximity tricks, external sensors — is deliberate
non-parity. Navora's in-flight W3 sensor work already targets exactly (1) and (3) plus motion state; the
remaining gap is the *compass UX contract* (accuracy states + calibration prompt + map heading modes) and
sensor lifecycle discipline.

---

## 1. Targets and verification

| Target | Identity | Size / SHA-256 | Signer | Evidence |
|---|---|---|---|---|
| **Organic Maps** | `app.organicmaps` 2026.09.29-32-FDroid (code 26092932), minSdk 21 / target 36 | 63,797,784 B / `654a736d43317084f13560281fe7013f869800610e9d6036b6789d9c9e07f8bc` | FDroid `e216fc38...fe9` | prior task-2 evidence tree `.rea/work/om`; re-used read-only |
| **CoMaps** | `app.comaps.fdroid` 2026.10.05-19-FDroid (code 26100519), minSdk 21 / target 36 | 70,478,884 B / `90b091be84c5a22f306729ae710b40b1cc1acf3918da6629d15da8027866dc46` | FDroid (Omaps fork) | `.rea/work/comaps`; re-used read-only |
| **OsmAnd** | `net.osmand.plus` 5.4.10 (code 541003), minSdk 24 / target 36, 5 dex, 3 ABIs, native `libOsmAndCoreWithJNI.so` + `libQt5*` + `libosmand.so` | 161,855,613 B / `ca05d8f4ec364f84bde1946738e898abfb392234905eef1dc0ec597d4580b112` | FDroid `38294eaac95c3bb5a994692cd7758f8bcdbffb40819af6e806eb7fe482324dcd` | `sensors/apks/net.osmand.plus_541003.apk`, badging in `evidence/osmand-sensor-scan.txt` |
| **Google Maps** | `com.google.android.apps.maps` 11.129.0103 (code 1067529190), minSdk 26 / target 35, 8 dex, x86_64 native | 85,678,058 B / `3e93a5915dceaf8ebcd852d32f365aeb4c1b14b0b15002f3ea0b4b468dd38ec8` | platform-signed (system image pull) | `sensors/gmaps/Maps.apk`, `sensors/evidence/gmaps-sensor-scan.txt` |

**OsmAnd acquisition:** direct F-Droid download (HTTP 200 recorded in `sensors/gmaps/http-probes.txt`), hash
matches the exact version requested.

**Google Maps acquisition — DEVIATION from the brief (important, recorded):** the brief said the AVD has no
Google Maps and that APK mirror sites are blocked. Reality on this machine: `adb devices` shows
`emulator-5554`, `pm list packages` shows `package:com.google.android.apps.maps` and
`pm path` returns `/product/app/Maps/Maps.apk` (version 11.129.0103, built 2025-12 per targetSdk 35).
The APK was pulled **read-only** (`adb pull`) and used as binary evidence. HTTP probes: apkmirror homepage 200
(no APK link followed), apkpure 000/unreachable, Play Store listing 200, F-Droid 200 — see
`gmaps/http-probes.txt`. Caveats: this is a **system-image build** of Maps (x86_64, not the current Play
release), so version-specific behaviour may differ from Play's latest; all Maps claims below are scoped to
11.129.0103.

---

## 2. Method and tool caveats (read this before trusting a claim)

1. **garlic 1.8 loses some control flow and renders double constants as large integers.** Example: it reported
   `SensorHelper.mSavedNorth = 9221120237041090560` (that is the IEEE-754 bit pattern of `Double.NaN`) and
   `correctCompassAngle` offsets as `3249439782752436224`, which are actually `Math.PI/2`, `Math.PI`, etc.
   **Ground truth was recovered from apktool smali** (`smali/app/organicmaps/sdk/location/*.smali`) and, for
   OsmAnd, from a second decompiler (jadx). Every numeric constant quoted in this report was checked against
   smali or jadx, not garlic alone.
2. **OsmAnd's compass registration branch is dropped by garlic** (only the unregister branch survives — see
   `sensors/evidence/osmand-sensor-scan.txt`). jadx recovered the complete branch; that is the cited source.
3. **Google Maps is obfuscated** (`default/*.java`, 58,094 classes). Sensor facts are established by
   (a) `getDefaultSensor(N)` numeric arguments, (b) `SensorEventListener`/rotation-matrix API calls,
   (c) resource names/values, (d) manifest permissions, (e) native symbols. Feature *attribution* for a given
   sensor class is inference unless a string/name proves it — flagged per row.
4. **No runtime evidence.** Sampling rates below are the *requested* `SensorManager` rates in code, not measured.
5. Prior evidence trees (`.rea/work/om`, `.rea/work/comaps`) were re-used read-only; nothing outside
   `.rea/work/sensors/` and `docs/parity/` was written by this task.

---

## 3. Capability matrix — sensor / radio × app

Legend: **Y** = binary-verified present; **y** = present via a library or inferred; **N** = bounded negative
(searched, not found); **U** = unknown (not determined). "NV-HEAD" = Navora committed HEAD, "NV-WIP" = in-flight
uncommitted sensor work in the working tree (2026-10-24).

| # | Sensor / radio / capability | Google Maps | Organic Maps | CoMaps | OsmAnd | NV-HEAD | NV-WIP | Evidence (short) |
|---|---|---|---|---|---|---|---|---|
| 1 | Accelerometer `TYPE_ACCELEROMETER` (1) | **Y** | **N** | **N** | **Y** | N | Y (via sensors_plus) | GM `tys` `wov` `wpf`; OS `OsmAndLocationProvider` + `StarMapARModeHelper`; OM/CM bounded negative |
| 2 | Magnetometer raw `TYPE_MAGNETIC_FIELD` (2) | **Y** | **N** | **N** | **Y** | N | Y | GM `wnf`; OS accel+mag compass fallback; OM/CM none |
| 3 | Magnetometer uncalibrated (14) | **Y** | N | N | N | N | N | GM `wnf`×1, `wov`, `wpf` |
| 4 | Gyroscope raw (4) | **Y** | N | N | N | N | Y (gyro used in fusion if present) | GM `wnf`, `wov`; OS app code none (only libs) |
| 5 | Gyroscope uncalibrated (16) | **Y** | N | N | N | N | N | GM `wnf`, `wpf` |
| 6 | Rotation vector (11) | N (not requested) | **Y** (primary) | **Y** | **Y** (fallback) | N | Y (fused) | OM `SensorHelper.start()` `getDefaultSensor(11)`; OS `getDefaultSensor(3)`→`(11)`; GM numeric list has no 11 |
| 7 | Game rotation vector (15) | **Y** | N | N | N | N | N | GM `izo`: `getDefaultSensor(15)` + `registerListener` |
| 8 | Geomagnetic rotation vector (20) | N | **Y** (fallback) | **Y** | N | N | N | OM `SensorHelper` fallback path |
| 9 | Orientation sensor (3, deprecated) | N | N | N | **Y** (primary) | N | N | OS `hasOrientationSensor`, registration branch |
| 10 | Gravity (9) | **Y** | N | N | N | N | N | GM `wov`, `wpf` |
| 11 | Linear acceleration (10) | **Y** | N | N | N | N | N | GM `wov`, `wpf` |
| 12 | Pressure / barometer (6) | **Y** | N | N | N | N | **Y** (WIP barometer) | GM `wof`: `getDefaultSensor(6)`, hPa→Pa pipeline; OS/OM/CM bounded negative |
| 13 | Light sensor (5) | N | N | N | **Y** | N | N | OS `DayNightHelper` `getDefaultSensor(5)`, `SENSOR_DELAY_UI`, setting `daynight_mode=sensor` |
| 14 | Proximity (8) | **Y** | N | N | **Y** | N | N | GM `vhv`; OS `LockHelper` `getDefaultSensor(8)`, `turn_screen_on_sensor` |
| 15 | Step counter / detector (19/18) | N | N | N | N | N | N | bounded negatives in all four binaries |
| 16 | Body sensors (heart rate) | N | N | N | N (device) / via BLE-ANT+ | N | N | OS external plugin only |
| 17 | External BLE/ANT+ sensors | N (BLE used for beacons) | N | N | **Y** | N | N | OS `plugins/externalsensors` 59 classes incl. `AntPlusSettingsFragment`, BLE GATT devices |
| 18 | Car hardware sensors (androidx.car.app `CarSensors`) | **y** (car library + car compass UI) | **Y** | **Y** | **U** | U | U | OM/CM `CarSensorsManager` (car compass first, phone fallback); GM `CAR_COMPASS_*` strings |
| 19 | GNSS location | **Y** | **Y** | **Y** | **Y** | **Y** (geolocator) | **Y** | all four |
| 20 | Network (Wi-Fi/cell) provider | **Y** | **Y** (`getProviders(true)`) | **Y** | **Y** | U (fused only) | U | OM `AndroidNativeProvider` requests all enabled providers minus passive |
| 21 | GMS fused location | **Y** (own client) | **Y** (optional, reflection + setting) | **Y** (moved to app pkg) | N (not GMS) | Y (geolocator: fused) | Y | OM `LocationProviderFactory`; CM `app/organicmaps/location/GoogleFusedLocationProvider` |
| 22 | Background location | **Y** (`ACCESS_BACKGROUND_LOCATION`) | **N** (foreground-service location only) | **N** | **N** (bounded negative in badging) | U (app has convoy/tracking) | U | badging tables |
| 23 | Activity recognition | **Y** (`ACTIVITY_RECOGNITION` perm) | N | N | N | N | N | GM badging |
| 24 | GNSS status / satellites | **y** (raw GNSS packages) | **Y** (`GnssStatusCompat` logs) | **Y** | **Y** (`registerGpsStatusListener`) | U | U | OM/OS code |
| 25 | Raw GNSS measurements | **Y** (`rawgnssmeasurements` pkg + logging DB) | N | N | U | N | N | GM package tree |
| 26 | A-GPS injection | U (via GMS) | **Y** (`force_xtra/force_time`, 16 h) | **Y** | **Y** (same, 57600000 ms) | N | N | OM `checkForAgpsUpdates`; OS `redownloadAGPS` |
| 27 | Compass calibration UX (accuracy states) | **Y** (high/medium/low + figure-eight dialog + Lottie) | **Y** (recommended/required toasts) | **Y** | **Y** (`compass_calibration_needed`, AR accuracy warning) | N | **Y** (accuracy enum + fusion API; UI pending) | strings + code |
| 28 | Compass/display-rotation correction | U (likely) | **Y** (smali-exact π/2, π, 3π/2 offsets) | **Y** | **Y** (`calcScreenOrientationCorrection`) | N | U | `LocationUtils.correctCompassAngle` smali; OS jadx |
| 29 | Geomagnetic declination correction | U (may sit in GMS/Live View) | **N** (0 `GeomagneticField` refs) | **N** | **Y** (`calcGeoMagneticCorrection`) | N | **Y** (HeadingBlender learns offset from GPS course) | code |
| 30 | Map heading modes (north-up/follow/manual) | **Y** (`ACCESSIBILITY_COMPASS_*`, nav north-up setting, car modes) | **Y** (5 location modes incl. FOLLOW_AND_ROTATE) | **Y** | **Y** (ROTATE_MAP_BEARING/COMPASS/MANUAL/NONE) | Y (bearing + compass reset nonce) | Y | OM `LocationState`; OS settings |
| 31 | Sensor sampling policy | U (mixed: some `registerListener(...,60000)`) | fixed `SENSOR_DELAY_GAME` (2) | fixed GAME | GAME for compass, UI for light/proximity, 50 ms throttle | n/a | sensors_plus default UI rate | code |
| 32 | Sensor lifecycle tied to location | U | **Y** (`LocationHelper.start/stop` lines 423/463) | **Y** | **Y** (pause/resume all updates) | n/a | **Y** (shell start/stop) | code |
| 33 | AR / tilt features | **Y** (Live View, tilt-to-enter AR, "Tilt to look", Lens in Maps) | N | N | **Y** (Astronomy plugin star AR) | N | N | GM strings; OS `StarMapARModeHelper` |
| 34 | Barometric altitude | **y** (pressure sensor class; use in positioning inferred) | N (uses Location altitude: MSL on API 34+, vertical accuracy 26+) | N | N (altitude = GPS + online DEM) | N | **Y** (ICAO formula + EMA + relative) | code |
| 35 | Driving-dynamics (hard brake) from sensors | **Y** (`location/hardbrake/SensorSignalProcessingJni` + native symbol) | N | N | N | N | N | GM code + `nm` |
| 36 | Sensor settings surface | U (strings only) | **N** (no sensor settings; map rotation only) | **N** | **Y** (5+ settings keys) | N | N | OS `OsmandSettings` |
| 37 | Pedometer / step tracking | N | N | N | N | N | N | bounded negatives |
| 38 | Ambient light-driven theme | N | N (`ThemeSwitcher` uses clock/sun, not light) | N | **Y** | N | N | OS `DayNightHelper` |

---

## 4. Deep dives

### 4.1 Organic Maps / CoMaps — the compass (the entire device-sensor surface)

**Class:** `app.organicmaps.sdk.location.SensorHelper` (implements `SensorEventListener`).
Evidence: `.rea/work/om/garlic/decompiled/app/organicmaps/sdk/location/SensorHelper.java`,
`.rea/work/om/apktool/smali/app/organicmaps/sdk/location/SensorHelper.smali`, scan file
`sensors/evidence/om-sensor-scan.txt`.

**Sensor selection (smali-verified):**

1. `sensorManager.getDefaultSensor(0xb)` = `TYPE_ROTATION_VECTOR` (11) — primary.
2. If null: warn "There is no ROTATION_VECTOR sensor, requesting GEOMAGNETIC_ROTATION_VECTOR" and
   `getDefaultSensor(0x14)` = `TYPE_GEOMAGNETIC_ROTATION_VECTOR` (20) — fallback.
3. If both null: warn "…device orientation can not be calculated" and **return without registering** (no
   accelerometer/magnetometer fallback — contrast with OsmAnd).
4. Registration: `registerListener(this, sensor, 2)` where 2 = `SENSOR_DELAY_GAME` (~50 Hz class),
   for the lifetime of location updates.

**Heading computation (`onSensorChanged`):**

- Accuracy handling: `event.accuracy` compared with last; `SENSOR_STATUS_ACCURACY_MEDIUM` (2) →
  `onCompassCalibrationRecommended()` for all listeners; anything not 2 and not 3 (i.e. LOW 1 / UNRELIABLE 0) →
  `onCompassCalibrationRequired()`; HIGH (3) → no callback.
- `event.accuracy == 0` → returns early (no heading from unreliable data).
- `SensorManager.getRotationMatrixFromVector(mRotationMatrix, event.values)` →
  `SensorManager.getOrientation(mRotationMatrix, mRotationValues)` → azimuth = `mRotationValues[0]` (radians).
- `mSavedNorth = LocationUtils.correctCompassAngle(mRotation, azimuthRadians)` then notifies every listener with
  `onCompassUpdated(mSavedNorth)`.
- `mSavedNorth` starts as `NaN`; a late listener gets the last value replayed by `addListener`
  (`if (!Double.isNaN(mSavedNorth)) listener.onCompassUpdated(mSavedNorth)`).

**Display-rotation correction — exact constants (smali ground truth):**

`LocationUtils.correctAngle(a, b) = (a + b) mod 2π, adding 2π when negative`.
`LocationUtils.correctCompassAngle(rotation, angle)`:

| `rotation` (from `Display.getRotation()`, i.e. `Surface.ROTATION_*`) | Offset added | smali constant |
|---|---|---|
| 0 (`ROTATION_0`) | none (returns angle unchanged) | — |
| 1 (`ROTATION_90`) | +π/2 | `0x3ff921fb54442d18` = 1.5707963267948966 |
| 2 (`ROTATION_180`) | +π | `0x400921fb54442d18` = Math.PI |
| 3 (`ROTATION_270`) | +3π/2 | `0x4012d97c7f3321d2` = 4.71238898038469 |
| other | +0 | `0x0` |

The rotation value is pushed from the activity lifecycle:
`MwmApplication.java:162 — getSensorHelper().setRotation(activity.getWindowManager().getDefaultDisplay()
.getRotation())` (same line in CoMaps, `MwmApplication.java:157`).

**Lifecycle (who starts/stops it):** only `LocationHelper`.
`LocationHelper.start()` line ~423: `if (LocationUtils.checkFineLocationPermission(mContext))
mSensorHelper.start();` — i.e. the compass only runs while location updates run *and* fine-location permission
is granted. `LocationHelper.stop()` line ~463: `mSensorHelper.stop()` (unregister + null sensor).
Consequence: compass is on during map-follow modes / navigation / track recording; it is not a free-running
sensor. `SensorHelper.start()` is idempotent ("Already started"), and `stop()` unregisters the listener.

**Consumers (binary-verified call graph by grep):**

| Consumer | Use | Evidence |
|---|---|---|
| `MwmActivity` (implements `SensorListener`) | `onCompassUpdated(north)` → `Map.onCompassUpdated(north, false)` (native camera compass); `onCompassCalibrationRecommended/Required` → toasts `compass_calibration_recommended` / `compass_calibration_required` | `MwmActivity.java:659-668, 1189, 1040, 1911` |
| `widget/placepage/DirectionFragment` | direction-to-place arrow: `Framework.nativeGetDistanceAndAzimuthFromLatLon(targetLat, targetLon, myLat, myLon, north)` → `mAvDirection.setAzimuth(az)` | `DirectionFragment.java:70, 116-123` |
| `widget/placepage/PlacePageView` | same azimuth arrow, show/hide when unknown; hides for my-position/track objects | `PlacePageView.java:532, 655, 676` |
| `sdk/car/CarSensorsManager` (Android Auto) | prefers **car hardware compass** (`androidx.car.app.hardware.info.CarSensors`); if unsupported (`CarValue.STATUS_UNSUPPORTED`) falls back to phone `SensorHelper`; pushes `Map.onCompassUpdated(radians, true)` | `CarSensorsManager.java:35-122` |
| `sdk/Map` / `MapController` | `Map.nativeCompassUpdated(radians, animate)`; `MapController.updateCompassOffset(...)` re-pushes saved north during inset changes | `Map.java:94-96`, `MapController.java:94-96` |
| `OrganicMaps` (SDK singleton) | creates the single `SensorHelper` instance, exposes `getSensorHelper()` | `OrganicMaps.java:55-56, 112` |

**Native boundary.** The C++ core never touches Android sensors; it receives a heading in radians:
`Java_app_organicmaps_sdk_Map_nativeCompassUpdated` (exported) plus
`Java_app_organicmaps_sdk_Framework_nativeGetDistanceAndAzimuth` and
`..._nativeGetDistanceAndAzimuthFromLatLon` (azimuth math including the compass value). Native also owns the
drape compass widget (`N3gui12_GLOBAL__N_113CompassHandleE`, `CompassInfoMessage` strings in
`liborganicmaps.so`). So: **Java owns sensor acquisition + calibration UX; C++ owns compass rendering and
bearing math.**

**What OM does NOT do (bounded negatives, whole `app.organicmaps` tree):** no references to
`TYPE_ACCELEROMETER`, `TYPE_GYROSCOPE`, `TYPE_MAGNETIC_FIELD`, `TYPE_PRESSURE`, `TYPE_STEP_COUNTER`,
`TYPE_LINEAR_ACCELERATION`; no `barometer`/`altimeter`/`pedometer`/`step_counter` identifiers; no
`GeomagneticField` (0 files) — i.e. **no declination correction in Java** (whether the native core applies one
is unverified; the rotation-vector azimuth is magnetic-north based). No sensor-related settings exist: the only
compass-ish UI is the map compass button and the two calibration strings.

**CoMaps delta for sensors: none functional.** `SensorHelper.java` diff between OM and CoMaps shows only
garlic output differences (StringBuilder reconstruction, mangled local type names) — identical logic, identical
registration path. CoMaps keeps the same two calibration strings, same `MwmApplication.setRotation` call, same
callers (only the car manager moved from `sdk/car/` to `car/util/`). CoMaps **did** restructure the location
provider layer: `LocationProviderFactory` is now an interface with `LocationHelper` taking a factory in its
constructor and falling back to `new AndroidNativeProvider(...)`; the GMS fused provider moved from
`sdk/location/gms/` to `app/organicmaps/location/GoogleFusedLocationProvider.java`. Net behaviour unchanged.

### 4.2 Organic Maps / CoMaps — location stack (the sensor-adjacent surface)

Evidence: `sdk/location/{LocationHelper,LocationProviderFactory,AndroidNativeProvider,BaseLocationProvider,
LocationState,LocationCompatExtractor,LocationUtils}.java`, `sdk/location/gms/*` (OM).

- **Provider selection:** `LocationProviderFactory.getProvider()` → if
  `isGmsLocationProviderAvailable(context) && Config.useGoogleServices()` use the **GMS fused** provider
  (loaded by reflection from `app.organicmaps.sdk.location.gms.GmsLocationProviderFactoryImpl`; absent class →
  stub fallback), else `AndroidNativeProvider`.
- **GMS fused request:** `LocationRequest.Builder(priority=100 /*PRIORITY_HIGH_ACCURACY*/, interval)`
  `.setWaitForAccurateLocation(true).setGranularity(0).setMaxUpdateAgeMillis(3600000)`, then
  `SettingsClient.checkLocationSettings` before requesting updates; failure → `onFusedLocationUnsupported()`.
- **Native provider:** `LocationManager.getProviders(true)` (GPS + network + any vendor providers), remove
  `"passive"`, request each with `LocationRequestCompat` quality 100 and the same interval. So Wi-Fi/cell
  positioning enters through the platform `network` provider (or GMS fused when enabled).
- **Interval policy** (`calcLocationUpdatesInterval`): **100 ms while navigating or track-recording**;
  **3000 ms when location mode is NOT_FOLLOW / NOT_FOLLOW_NO_POSITION**; 100 ms otherwise (pending/follow/rotate).
- **Accuracy gate** (`onLocationChanged` → `LocationUtils.isAccuracySatisfied`): GPS-provider fixes always
  accepted; non-GPS fixes must have `accuracy > 0`; then `isLocationBetterThanLast` compares timestamp /
  provider rank / accuracy to avoid regressions. Only accepted fixes update listeners and the native core.
- **Native handoff** (`notifyLocationUpdated`): `LocationState.nativeLocationUpdated(timeMs, lat, lon, accuracy,
  altitude, altitudeAccuracy, speed, bearing)` with **-1 sentinels** when the platform has no speed/bearing/
  altitude. Altitude extraction (`LocationCompatExtractor`): API 34+ prefers MSL altitude + accuracy; API 26+
  uses `getAltitude()` + `getVerticalAccuracyMeters()`; default altitude accuracy = 2× horizontal accuracy, or
  20.0 m when unknown. **This is how OM gets altitude — from GNSS/fused `Location`, not from a pressure sensor.**
- **GNSS status:** `LocationManagerCompat.registerGnssStatusCallback` while active; logs satellite count,
  used-in-fix count, time-to-first-fix (debug telemetry only; no UI widget observed in Java).
- **A-GPS:** `checkForAgpsUpdates()` sends `force_xtra_injection` and `force_time_injection` when the stored
  timestamp is older than **57,600,000 ms (16 h)** and network is allowed.
- **Navigation simulation:** `RouteSimulationProvider` replaces the real provider for demo routes.
- **Background policy** (`MwmApplication.stopLocationInBackgroundIfUnused`): keep location while Android Auto's
  display is active, while navigating, while track recording, or while location mode is PENDING_POSITION;
  otherwise `LocationHelper.stop()` — which also **stops the compass**. No `ACCESS_BACKGROUND_LOCATION`
  permission exists in the manifest, so all background work is foreground-service-bound
  (`FOREGROUND_SERVICE_LOCATION`).
- **Location modes** (`LocationState`): 5 modes — `PENDING_POSITION(0)`, `NOT_FOLLOW_NO_POSITION(1)`,
  `NOT_FOLLOW(2)`, `FOLLOW(3)`, `FOLLOW_AND_ROTATE(4)`; native owns the mode and the camera; the compass feeds
  the FOLLOW_AND_ROTATE camera. This is the concrete "map rotation modes" contract.

### 4.3 OsmAnd 5.4.10 — the sensor-heavy free app

Evidence: `sensors/osmand/decompiled/net/osmand/plus/OsmAndLocationProvider.java`,
`sensors/osmand/jadx/sources/net/osmand/plus/OsmAndLocationProvider.java` (better recovery),
`helpers/DayNightHelper.java`, `helpers/LockHelper.java`,
`plugins/astronomy/utils/StarMapARModeHelper.java`, settings keys, strings —
all rolled up in `sensors/evidence/osmand-sensor-scan.txt`.

**Compass — two implementations, user-selectable (jadx-verified):**

```java
// OsmAndLocationProvider.registerOrUnregisterCompassListener(true):
if (settings.USE_MAGNETIC_FIELD_SENSOR_COMPASS || !hasOrientationSensor(sensorManager)) {
    sensorManager.registerListener(this, getDefaultSensor(1 /*ACCELEROMETER*/), 2 /*SENSOR_DELAY_GAME*/);
    sensorManager.registerListener(this, getDefaultSensor(2 /*MAGNETIC_FIELD*/), 2);
} else {
    if (!registerListener(this, getDefaultSensor(3 /*ORIENTATION*/), 2)) {
        registerListener(this, getDefaultSensor(11 /*ROTATION_VECTOR*/), 2);
    }
}
```

- `hasOrientationSensor(manager)` = `getDefaultSensor(3) != null || getDefaultSensor(11) != null`.
- So OsmAnd supports **accelerometer+magnetometer fusion** (the classic AOSP compass) *as a preference*, plus
  deprecated ORENTATION sensor, plus rotation vector — three paths; OM has only rotation vector.
- **Event pipeline:** listener throttles to **≥50 ms** (20 Hz), clones values, dispatches to a single-thread
  `sensorExecutor`; `processSensorEvent` switches on sensor type: type 11 → `getRotationMatrixFromVector` +
  `getOrientation()[0]`; type 3 → `values[0]` directly; types 1/2 → stored into gravity/magnetic arrays and
  combined with `SensorManager.getRotationMatrix(rotationM, null, gravs, geoMags)`.
- **Corrections:** geomagnetic **declination** from `new GeomagneticField(lat, lon, alt, now).getDeclination()`
  (`calcGeoMagneticCorrection`), plus **screen-orientation correction** (`calcScreenOrientationCorrection`);
  then sin/cos accumulation either via a **Kalman filter** (`USE_KALMAN_FILTER_FOR_COMPASS`) or plain
  averaging; heading = `atan2(avgSin, avgCos)` normalized to 360°.
- **Settings exposed:** `use_magnetic_field_sensor_compass`, `use_kalman_filter_compass`,
  `select_compass_mode_on_map`, `show_compass_ruler`, `compass_on_circles`, `compass_always_hidden/visible`,
  `compass_visible_if_map_rotated`, `ROTATE_MAP` ∈ {BEARING, COMPASS, MANUAL, NONE}, `map_screen_orientation`,
  `map_orientations` (multi-select allowed modes), `compass_click_desc` (double-tap compass to cycle modes),
  strings `compass_calibration_needed`, `magnetic_bearing_widget_desc`.

**Light sensor → day/night (binary-verified):** `DayNightHelper` registers `getDefaultSensor(5 /*LIGHT*/)` at
`SENSOR_DELAY_UI` (3) only when `DAYNIGHT_MODE.isSensor()`; unregisters otherwise. String
`daynight_mode_sensor = "Light sensor"` + "Uses the device's light sensor to toggle between light and dark
themes according to ambient light levels." Day/night modes: App theme / Sunrise-sunset / Day / Night / Light
sensor.

**Proximity sensor → navigation screen handling (binary-verified):** `LockHelper` registers
`getDefaultSensor(8 /*PROXIMITY*/)` at `SENSOR_DELAY_UI`; setting `turn_screen_on_sensor`; used to switch the
screen on/off (wave-over-sensor behaviour) during navigation-style usage; `LockHelper` owns the wake lock.

**AR star mode (Astronomy plugin, binary-verified):** `StarMapARModeHelper implements SensorEventListener`;
sensors `ROTATION_VECTOR(11)`, `ACCELEROMETER(1)`, `MAGNETIC_FIELD(2)`; uses
`getRotationMatrixFromVector`, `getRotationMatrix`, `remapCoordinateSystem`; smoothed azimuth/altitude with
adaptive alpha (`minAlpha`/`maxAlpha`, jitter/move thresholds), `GeomagneticField` update on location change,
and an accuracy-warning throttle. Toggled by AR mode on/off (unregisters on pause).

**External sensors (real sensor feature, not device sensors):** `net/osmand/plus/plugins/externalsensors`
(59 classes) supports **BLE GATT** and **ANT+** devices — heart rate, bike speed/cadence/power, temperature
(strings `avg_sensor_heartrate`, `avg_sensor_bycicle_power`, `avg_sensor_cadence`, `avg_sensor_speed`,
`avg_sensor_temperature`, `external_sensors_plugin_description`, `ant_plus_pair_new_sensor_ble`), and
`ExternalSensorTrackDataType` / `ExternalSettingsWriteToTrackSettingsFragment` write sensor data into track
recording. Separately, `plugins/odb` (OBD-II over Bluetooth) provides vehicle metrics.

**Location radio:** `OsmAndLocationProvider` is a fused wrapper with `LocationServiceHelper`;
`isGPSEnabled()`/`isNetworkEnabled()` query provider state directly; `useOnlyGPS()` filter drops non-GPS fixes
worse than 50 m; `redownloadAGPS()` sends the same two `force_*_injection` commands with the same **16 h**
(57,600,000 ms) freshness window as OM; `registerGpsStatusListener` (satellite status); location altitude used
for altitude widgets, with an optional **online DEM** correction (`calculate_online_altitude_descr`: "Calculate
elevation online on OsmAnd servers, based on satellite imagery and digital elevation models").

**Car:** OsmAnd has `net/osmand/plus/auto/{NavigationCarAppService,CarAppNotification,views/CarSurfaceView}`
(androidx.car.app templates + a separate car surface renderer). Sensor-level car-hardware use was **not**
positively identified (U).

**Settings-visible sensor policy summary:** compass source (magnetic sensor vs orientation), Kalman filter,
compass visibility/behaviour, map rotation mode, screen orientation, light-sensor day/night, proximity wake,
external sensor pairing, OBD pairing.

### 4.4 Google Maps 11.129.0103 — binary-verified sensor usage

Evidence: `sensors/gmaps/decompiled` (58,094 classes), `sensors/evidence/gmaps-sensor-scan.txt`,
`gmaps/badging.txt`, `gmaps/native/libgmm-jni.so`.

**Sensor classes (obfuscated, identified by API use):**

| Class | Lines | Sensors requested / APIs | Interpretation (inference where marked) |
|---|---|---|---|
| `default/izo` | 125 | `getDefaultSensor(15)` (GAME_ROTATION_VECTOR) + `registerListener(this.s, sensor, …)` | orientation/heading pipeline for map or Live View (inference: game RV gives stable 3-DoF orientation) |
| `default/izm` | 81 | `getRotationMatrixFromVector` + `getOrientation` | azimuth from rotation vector (compass math) |
| `default/wnd` | 466 | `getRotationMatrix`, `getRotationMatrixFromVector` ×2 | full sensor-fusion / compass with gravity+mag (466 lines = filtering state machine) |
| `default/wnf` | 483 | `getDefaultSensor(2,4,14,16)` + `registerListener(…, maxReportLatency=60000)` | raw mag/gyro/uncalibrated fusion with batched delivery (60,000 µs = 60 ms max report latency) |
| `default/wov` | 186 | `getDefaultSensor(1,4,9,10,14)` (accel, gyro, gravity, linear accel, mag-uncalibrated) | motion/activity or driving-dynamics source |
| `default/wpf` | 438 | `getDefaultSensor(9,10,14,16)` (gravity, linear accel, mag-uncalib, gyro-uncalib) | motion classifier (438 lines) |
| `default/wof` | 54 | `getDefaultSensor(6)` (PRESSURE), `manager.getDefaultSensor(6)`; on event converts to (timestampMs, value×100) | **barometer**. Interpretation: barometric pressure feeding altitude/position aiding (inference — no altitude string in class) |
| `default/tys` | 105 | `getDefaultSensor(1)` (accel) | simple accelerometer consumer (inference: screen/step/orientation aid) |
| `default/vhv` | 43 | `getDefaultSensor(8)` (PROXIMITY) | proximity consumer (inference: screen-off / in-pocket handling during navigation) |

**Sensor-set statistics (numeric-argument counts over the whole decompiled tree):**
`getDefaultSensor(14)`×3, `(9)`×2, `(4)`×2, `(16)`×2, `(10)`×2, `(1)`×2, `(8)`×1, `(6)`×1, `(2)`×1,
`(15)`×1. **No `getDefaultSensor(11)` and no `(3)`** — Maps does not use the high-level rotation vector or the
deprecated orientation sensor; it fuses raw/uncalibrated sensors itself (consistent with 400+ line fusion
classes). `SENSOR_DELAY_*` constants are not used; Maps passes explicit periods/max-report-latency.

**Native sensor processing (binary-verified, unique among the four):**

```
com.google.android.apps.gmm.location.hardbrake.SensorSignalProcessingJni
  static native void nativeCalculateSmoothedAcceleration(long[] t1, float[] v1, long[] t2, float[] v2,
                                                         long[] t3, float[] v3, long samplingNs);
  static native boolean nativeInitClass();
nm -D libgmm-jni.so: T Java_com_google_android_apps_gmm_location_hardbrake_
                     SensorSignalProcessingJni_nativeInitClass
```

This is a C++ (via JNI) **sensor signal-processing pipeline for "hard brake" detection**: three parallel
(timestamp, value) streams are smoothed natively — i.e. Google Maps derives driving events from phone sensors.
Adjacent location packages: `location/rawgnssmeasurements/{storage/RawGnssLoggingDatabase, …}` (raw GNSS
logging), `location/federatedlocation/*` (federated location learning), `location/navigation/*`.

**Permissions/features (manifest, binary-verified):**

- `ACCESS_BACKGROUND_LOCATION` **present** (contrast: OM, CoMaps and OsmAnd do not request it).
- `ACTIVITY_RECOGNITION` **present** (Google activity recognition — walking/driving classification; the phone
  sensors above are the fallback/refinement layer).
- `com.google.android.gms.permission.CAR_SPEED` present (car speed from vehicle).
- `CAMERA`, `NFC`, `BLUETOOTH_SCAN/CONNECT`, `VIBRATE`, `READ_CONTACTS`, `FOREGROUND_SERVICE_LOCATION`.
- `uses-feature-not-required: android.hardware.sensor.accelerometer` (only sensor feature declared; no
  compass/gyro feature flags).
- Car: `androidx.car.app.connection.provider`; car compass resources `car_compass_overview(_night)`,
  strings `CAR_COMPASS_CAMERA_NORTH_UP_LABEL / OVERVIEW / PERSPECTIVE`.

**Compass + calibration UX (resource names/values, binary-verified):**

- `COMPASS_CALIBRATION_FIGURE_EIGHT_DIALOG_COMPASS_ACCURACY = "Compass accuracy:"` with
  `HIGH/MEDIUM/LOW = "high"/"medium"/"low"`; `..._SUBTITLE = "Tilt and move your device"`;
  `COMPASS_CALIBRATION_FINISHED_DIALOG_TITLE = "Compass calibrated"`; raw animation
  `compass_calibration_figure_eight_lottie`; accessibility strings `ACCESSIBILITY_CALIBRATE_COMPASS`,
  `ACCESSIBILITY_COMPASS = "North up view"`, `COMPASS_ACCESSIBILITY_FOLLOW = "Follow your orientation"`,
  `COMPASS_ACCESSIBILITY_NORTH_UP = "Keep map north up"`, `ACCESSIBILITY_ENTER/EXIT_COMPASS_MODE`.
- `NAVIGATION_SETTING_NORTH_UP_PREFERRED = "Keep map north up"`.
- Calibration can also be requested from location feedback: `LOCATION_FEEDBACK_CALIBRATE_YOUR_COMPASS =
  "Calibrate your compass."`; location-accuracy help flow includes camera-based calibration strings
  (`BLUEDOT_FIX_LOCATION_ACCURACY_CAMERA_CALIBRATION`, `ACCESSIBILITY_CALIBRATE_WITH_LIVE_VIEW`).

**Live View / tilt (AR) — resource evidence, binary-verified:** `ARWN_LIVE_VIEW = "Live View"`;
`ARWN_TILT_SETTING_TEXT = "Tilt phone to enter Live View automatically"`;
`MENU_SHOW_TILT_UP_TO_ARWN = "Tilt up to change view"`; `TILT_TO_LOOK_MENU_ITEM = "Tilt to look"`;
`ACCESSIBILITY_CALIBRATE_WITH_LIVE_VIEW = "Calibrate with Live View"`;
`LIVE_VIEW_SEARCH_CONTENT_DESCRIPTION = "Lens in Maps"`; `LIVE_VIEW_PROMO_TEXT = "New! See the way"`.
No dedicated Live View activity appears in the manifest (feature is embedded in the main map activity).

### 4.5 Google Maps — external-doc evidence (EXTERNAL-DOC, corroboration only)

Fetched with curl; HTTP status recorded in `sensors/gmaps/external/status.txt`. These are **external
documentation, not binary evidence**; they are used only to corroborate/explain the binary findings above.

| URL | HTTP | Title (as served) | Used for |
|---|---|---|---|
| https://support.google.com/maps/answer/2839911 | 200 | "Find & improve your location's accuracy in Google Maps - Computer - Google Maps Help" | corroborates blue-dot accuracy / calibration guidance category |
| https://support.google.com/maps/answer/9332056 | 200 | "Use Lens in Google Maps - Android phone & tablet" | corroborates Live View = Lens-in-Maps AR feature |
| https://developer.android.com/reference/android/hardware/SensorManager | 200 | "SensorManager | API reference" | corroborates sensor type constants/registration API semantics used by all apps above |
| https://developer.android.com/develop/sensors-and-location/sensors/sensors_position | 200 | "Position sensors | Sensors and location" | corroborates rotation-vector/geomagnetic RV semantics |
| https://developers.google.com/android/reference/com/google/android/gms/location/FusedLocationProviderClient | 200 | "FusedLocationProviderClient" | corroborates fused-provider model used by OM/CoMaps/Navora |
| https://play.google.com/store/apps/details?id=com.google.android.apps.maps | 200 | "Maps - Apps on Google Play" | store listing reachable (permission/description hints; page is JS-rendered) |
| https://www.apkmirror.com/apk/google-inc/maps/ | 200 | (HTML) | reachable but no APK link followed |
| https://apkpure.com/google-maps/com.google.android.apps.maps | 000 | (unreachable) | blocked/unreachable as briefed |

Support Help pages are JS-rendered: the HTML body contains no extractable article text (verified by grep for
`compass/tilt/calibrat` returning no text nodes), so no content claims are made from them beyond titles.
Google Maps Help answer IDs that 404'd during this pass: 6145864, 9023441, 9335399 (recorded in
`external/status.txt`) — i.e. article URLs are unstable; do not cite them as sources.

---

## 5. Cross-app behaviour comparison (what the same sensor is *used for*)

| Behaviour | Google Maps | Organic Maps / CoMaps | OsmAnd | Notes |
|---|---|---|---|---|
| Compass source | self-fused raw accel/gyro/mag + game rotation vector | rotation vector (geomagnetic fallback) | user choice: accel+mag fusion, or orientation sensor, or rotation vector | Maps is the only one fusing uncalibrated sensors itself |
| Compass filtering | proprietary fusion classes (400+ lines) + JNI | none beyond platform rotation matrix | EMA **or Kalman** (user setting) | OM deliberately minimal |
| Declination correction | U | none in Java | yes (`GeomagneticField`) | Navora WIP learns offset from GPS course instead |
| Display-rotation correction | U | yes (π/2 steps, smali-exact) | yes | both have it |
| Calibration UX | figure-eight dialog w/ high/medium/low accuracy, Lottie, accessibility label, optional Live View calibration | two one-line toasts (recommended/required) | "Compass calibration needed" string + AR accuracy warning | Maps is richest; OM's is the cheapest honest version |
| Map heading modes | north-up/follow toggles, car modes | 5 modes incl. FOLLOW_AND_ROTATE, compass widget | ROTATE_MAP 4 modes + compass visibility policies | parity target: north-up vs follow + a reset |
| Barometer | yes (pressure sensor class) | no (GNSS altitude only) | no (GPS altitude + online DEM) | only Maps uses pressure; Navora WIP uses ICAO formula |
| Light sensor | no | no | yes (day/night theme) | unique to OsmAnd |
| Proximity | yes (1 class) | no | yes (wave-to-wake) | unique-ish to OsmAnd/Maps |
| AR / tilt | Live View (heavy) | no | Astronomy star AR (plugin) | Navora: non-goal |
| Driving events | hard-brake via JNI sensor pipeline | no | OBD-II (external) instead | Navora convoys may want harsh-driving later — not parity |
| External sensors | no (BLE for beacons) | no | yes (BLE/ANT+ HR/power/cadence) | Navora: non-goal |
| Sensor settings | U | **none** | many | Navora should expose at most: compass on/off + heading mode |

---

## 6. Navora baseline and gap (read-only survey of the working tree)

**Committed HEAD (`git show HEAD`): no device sensors.** Only `geolocator` (GPS/fused location) is used for
position; heading/bearing is GPS-course based. There is a compass-reset affordance
(`compassResetNonceProvider`, `convoy_map.dart` "compass reset from the drive stack") and an l10n string
`settingsCompass`, but no sensor source behind them at HEAD.

**Sensor work in the working tree (2026-10-24, another agent's scope — observed only, not modified):**

| File | What it does (from source reading) |
|---|---|
| `pubspec.yaml:54` | adds `sensors_plus: ^7.1.1` (comment: "exposing the phone's accelerometer / gyroscope / magnetometer / barometer") |
| `lib/features/sensors/sensor_models.dart` | value types; `CompassAccuracy` enum mirrors Android accuracy 0–3; "null always means unknown — never fabricated" |
| `lib/features/sensors/compass_fusion.dart` | pure math: `tiltCompensatedHeadingDeg` (AOSP `getRotationMatrix`+`getOrientation` azimuth port), `circularEmaDeg`, `HeadingBlendResult`/`HeadingBlender` (learns declination offset from GPS course → true north), null-safe/degenerate-safe |
| `lib/features/sensors/barometer.dart` | ICAO barometric formula `h = 44330(1-(p/p0)^(1/5.255))`, EMA smoothing, `RelativeAltitudeTracker`, 3 m noise threshold; doc explicitly says absolute altitude is approximate and treated as relative |
| `lib/features/sensors/barometer_controller.dart` | 500 ms write throttle (~2 Hz), 1 s log throttle; pushes to providers; injectable stream for tests |
| `lib/features/sensors/sensor_providers.dart` | `compassReadingProvider`, `motionStateProvider`, `barometerReadingProvider` — all start unknown/null, missing sensor never writes |
| `lib/features/home/providers/map_ui_providers.dart` | adds `myHeadingDegProvider` ("GPS course when moving, fused compass heading when stationary"), `myGpsAltitudeMProvider` (barometer baseline), keeps `myAltitudeMProvider` |
| `lib/features/home/map_shell.dart` | starts/stops `BarometerController` with the shell lifecycle; track recorder now records `elevationM: ref.read(myAltitudeMProvider)` (honest null when unknown) |
| `test/features/sensors/*` (4 test files) | TDD tests for compass fusion/controller and barometer; `compass_controller.dart` landed during this task - final run green (820 tests) |

**Gap table (parity-relevant, Navora WIP vs targets):**

| Capability | Navora WIP | Target behaviour (from OM/OsmAnd/Maps) | Gap |
|---|---|---|---|
| Tilt-compensated compass heading | yes (pure math + providers) | heading usable while phone tilted (car mount/pocket) | **UI wiring**: no compass widget / no map bearing from heading yet (map still GPS-course driven) |
| Compass accuracy states + calibration prompt | enum mirrors Android; no UI | OM: recommended/required toasts; Maps: dialog w/ accuracy level; OsmAnd: "Calibration needed" | **missing UX**: map a medium/low accuracy to a non-blocking one-shot prompt, never a modal loop |
| Heading vs GPS-course arbitration | HeadingBlender exists (learns declination) | maps use compass for stationary, GPS course when moving | verify integration order in tracking pipeline; stationary heading currently not on screen |
| Barometric relative altitude | yes (ICAO + EMA + 3 m) | Maps uses pressure for altitude aid; OM uses GNSS MSL altitude only | **fusion**: combine GPS altitude baseline + pressure delta; mark source and unknown honestly |
| GPS altitude on track points | WIP writes `myAltitudeMProvider` (barometric) | OM writes MSL/altitude from `Location` (API34 MSL, 26+ vertical accuracy) | WIP currently prefers barometric altitude for elevation; ensure GPS-altitude fallback when no barometer |
| Sensor lifecycle/battery | shell start/stop | OM: compass only while location active; OsmAnd: pause/resume, UI rates for light/prox | add app-pause stop, avoid double subscriptions, respect navigation-only high-rate |
| Motion state (still/walk/drive) | `motionStateProvider` (in-flight) | Maps/OsmAnd derive activity (ACTIVITY_RECOGNITION / accel) | useful for heading hysteresis + "stationary → compass" rule |
| Sensor settings | none | OsmAnd: compass source/Kalman/rotation modes; OM: none | optional: heading mode (north-up/follow), compass on/off |
| Calibration guidance copy | none | OM has 2 strings; Maps has figure-eight copy | add concise Semantics-labelled snackbar/dialog copy (48 dp targets) |
| AR / hard-brake / external sensors | none | Maps AR/hardbrake; OsmAnd AR/external | **intentional non-parity** per charter §4 |

**Gate status (final, re-checked after the concurrent sensor work landed in the working tree):**
`flutter analyze` -> **No issues found!**; `flutter test` -> **All 820 tests passed** (754 baseline + 66 new
sensor/tracking tests). An earlier snapshot during this task saw transient failures while the in-flight sensor
files were incomplete (`compass_controller.dart` missing, `map_shell.dart` referencing `myAltitudeMProvider`);
those files are now present and green. This task made **no source changes** (only `docs/parity/07-sensors-re.md`
and `.rea/work/sensors/`). Raw logs: `sensors/logs/flutter-analyze-final.log`,
`sensors/logs/flutter-test-final.log`.

**Sensor-level gap vs the matrix (§3) — what Navora needs to close, per sensor group:**

| Sensor group | Best-in-class behaviour in market | Navora WIP coverage | Parity gap (requirement) |
|---|---|---|---|
| Rotation vector / accel+mag compass | heading usable while tilted, calibrated, honest accuracy (OM/OsmAnd/Maps all) | `sensors_plus` raw accel/mag/gyro + `compass_fusion.dart` tilt-compensated math | wire heading into map bearing (north-up/follow modes) + surface accuracy/calibration UI |
| Gyroscope | faster/smoother heading, Maps/OsmAnd use it in fusion | gyro sampled if available (WIP motion) | use gyro for smoothing/hysteresis if present; degrade to mag-only |
| Pressure / barometer | relative altitude aiding (Maps) | `barometer.dart` ICAO + EMA + 3 m threshold | fuse against GPS altitude baseline; choose source per availability; never fabricate absolute altitude |
| Light / proximity | auto theme / wave-to-wake (OsmAnd), proximity (Maps) | none | **not required** (Navora uses system/scheduled theme; proximity handling is platform-level) |
| Step counter / body / external sensors | none of the three maps app needs them; OsmAnd has external BLE/ANT+ | none | **intentional non-parity** |
| AR / tilt (Live View) | Google Maps Live View | none | **intentional non-parity** (camera+AR+cloud dependency) |
| Car hardware sensors | OM/CoMaps use car compass with phone fallback; Maps has car compass modes | Navora has an Android Auto face (per charter) | verify the AA face uses car compass/location when available and falls back to phone safely |
| Location radio (fused/GNSS/network) | all four: fused optional, GNSS high accuracy | `geolocator` fused/GPS | already at parity; keep accuracy-based UI honest (blue-dot accuracy circle) |

---

## 7. Parity recommendations (behaviour-level, constraint-aware)

These are observations for `03-parity-matrix.md` / `04-implementation-plan.md`; no code changes made here.

1. **Compass UX contract (P0).** Show heading only when the platform gives one; on `accuracy < high` surface a
   *non-blocking* "compass needs calibration — move the phone in a figure eight" hint once per session
   (OM: toasts; Maps: dialog with accuracy; OsmAnd: "Calibration needed"). Never fabricate a heading.
   Constraint fit: zero-cost, no network, 48 dp snackbar/action.
2. **Map heading modes (P0).** North-up / follow-heading with a tap-to-reset affordance (OM
   FOLLOW/FOLLOW_AND_ROTATE + compass offset; OsmAnd ROTATE_MAP modes + double-tap compass; Maps
   north-up/follow accessibility strings). Navora already has the reset nonce — wire it to a real heading mode.
3. **Heading arbitration (P0).** When stationary/slow: compass; when moving above a threshold: GPS course
   (both OM and Maps effectively do this; Navora WIP has the blender). Add hysteresis so the wedge doesn't
   flip; degrade to GPS-only when no compass.
4. **Barometric altitude honesty (P1).** Use pressure for *relative* altitude change only, baseline against GPS
   altitude; label source; never show absolute barometric altitude as truth (Navora WIP already documents this;
   Maps uses a pressure pipeline, OM avoids pressure entirely). If no barometer → GPS altitude only.
5. **Sensor lifecycle discipline (P1).** Subscribe only while the map is visible / tracking / navigating; stop
   on app background (OM ties compass to location lifecycle; OsmAnd pause/resume). This is the battery story.
6. **Motion-state hysteresis (P1).** Use accelerometer-derived motion state (still/walk/drive) to gate compass
   vs course and to avoid spinning the map when the phone is jostled.
7. **Discovery/settings (P2).** At most two settings: "Compass" on/off, "Map rotation" (north-up/follow).
   OsmAnd's Kalman/light-sensor/proximity options are not worth parity.
8. **Non-goals (documented).** Live View/Lens AR (camera+AR dependency), hard-brake/driving-event analytics
   (Google's JNI pipeline, privacy-sensitive), external BLE/ANT+ sensors (hardware ecosystem, not maps UX),
   light-sensor theme (Navora already has system theme + schedule), proximity wake (device-specific).
9. **Accessibility.** If a compass control is added, give it a Semantics label with bearing/mode (Maps does:
   `COMPASS_ACCESSIBILITY_FOLLOW/NORTH_UP`, `plurals/COMPASS_ACCESSIBILITY_BEARING`).
10. **CoMaps check.** CoMaps' sensor surface equals OM's; there is no CoMaps-only sensor feature to import.

---

## 8. OBSERVATIONS / INFERENCES / UNKNOWNS (separated, with bounds)

### 8.1 Observations (direct artifact, binary-verified)

- OM/CoMaps register exactly one device sensor: `TYPE_ROTATION_VECTOR` (11) with
  `TYPE_GEOMAGNETIC_ROTATION_VECTOR` (20) fallback at `SENSOR_DELAY_GAME`, no accel/mag fallback; no other
  `TYPE_*` references anywhere in `app.organicmaps` (bounded search of 495 decompiled classes).
- OM compass math: `getRotationMatrixFromVector` → `getOrientation` → azimuth → display-rotation offset
  (π/2 steps; smali constants) → saved north; accuracy 2 → recommended, else required, 3 → silent.
- OM compass lifecycle is owned by `LocationHelper.start/stop`; compass runs only with fine-location granted
  and location updates active; stopped when app backgrounds unless navigating/recording/AA-active/PENDING mode.
- OM location: GMS-fused *optional* (reflection + user setting) else all enabled platform providers; interval
  100 ms navigating/recording, 3000 ms non-follow modes; accuracy gate; -1 sentinels for missing altitude/speed/
  bearing; A-GPS injection with 16 h freshness; MSL altitude on API 34+.
- OM/CoMaps expose *no* sensor settings and no sensor-related prefs keys (bounded negative on `pref_*`,
  settings XML).
- OsmAnd: three compass sensor paths (accel+mag `SENSOR_DELAY_GAME`; orientation(3); rotation vector(11)
  fallback), Kalman option, declination correction, screen-rotation correction, 50 ms throttle + executor;
  light sensor for day/night (UI rate); proximity for screen wake (UI rate); AR star mode with
  rotation+accel+mag and `remapCoordinateSystem`; BLE/ANT+ external sensors (59 classes); OBD plugin;
  A-GPS with same 16 h window; no `ACCESS_BACKGROUND_LOCATION`; no step counter/pedometer.
- Google Maps 11.129.0103: requests accelerometer, magnetometer (raw+uncalibrated), gyroscope (raw+
  uncalibrated), gravity, linear acceleration, game rotation vector, pressure, proximity (numeric
  `getDefaultSensor` evidence, 5 classes with `SensorManager`); no rotation-vector(11)/orientation(3) request;
  400+ line fusion classes + JNI `SensorSignalProcessingJni.nativeCalculateSmoothedAcceleration` (hard-brake
  pipeline, symbol present in `libgmm-jni.so`); raw GNSS logging package; `ACCESS_BACKGROUND_LOCATION` +
  `ACTIVITY_RECOGNITION` + `CAR_SPEED` permissions; compass calibration UI strings with high/medium/low
  accuracy + figure-eight Lottie; Live View/tilt AR strings; car compass modes.

### 8.2 Inferences (reasoned, labelled)

- Google Maps' pressure sensor class (`wof`) most plausibly feeds altitude/position aiding; the class contains
  no altitude string, so **the exact use is not proven**.
- Google Maps' accelerometer/gyro/gravity classes (`wov`, `wpf`, `wnd`, `wnf`, `izo`) feed the fused
  orientation/motion pipeline and the hard-brake JNI; per-class feature mapping is by API shape, not by name.
- Google Maps' proximity class (`vhv`) most likely implements in-pocket/screen handling; not proven.
- OsmAnd's orientation-sensor path is legacy fallback; the preference-driven accel+mag path is the modern one
  (inference from `USE_MAGNETIC_FIELD_SENSOR_COMPASS` default and `hasOrientationSensor` guard).
- OM no longer requests the deprecated orientation sensor because rotation vector is universally available on
  minSdk 21 devices; the geomagnetic-RV fallback exists for devices without a gyro.
- Navora WIP barometer wiring into track elevation (rather than GPS altitude) is a deliberate honest-relative
  choice, not a bug — but it needs a documented GPS-altitude fallback.

### 8.3 Unknowns (bounded)

- No runtime measurements: sensor sample rates/actual battery impact are *requested* rates only.
- Google Maps: feature-level attribution of obfuscated classes; whether Maps uses `Sensor.TYPE_ROTATION_VECTOR`
  indirectly via GMS APIs; whether Play/current builds differ from this system-image build (11.129.0103).
- OM native core: whether `liborganicmaps.so` applies magnetic declination when rendering the compass (Java does
  not); native code is stripped and was not decompiled (garlic ELF analysis unsupported on this host, prior task).
- OsmAnd: whether the car app path uses `androidx.car.app CarSensors` (the class exists in the bundled library
  only; no app-level `CarSensors` usage found — bounded negative).
- Navora: final shape of in-flight sensor work changes while this report was written (files being added by a
  concurrent implementer); the §6 snapshot is not a stable API contract.

### 8.4 Bounded negative searches performed (explicit)

| Search | Scope | Result |
|---|---|---|
| `TYPE_ACCELEROMETER`, `TYPE_GYROSCOPE`, `TYPE_MAGNETIC_FIELD`, `TYPE_PRESSURE`, `TYPE_STEP_COUNTER`, `TYPE_LINEAR_ACCELERATION` | OM `app.organicmaps` (495 classes), same for CoMaps | 0 matches each |
| `barometer`, `altimeter`, `pedometer`, `step_counter` identifiers | OM/CoMaps app trees | 0 files |
| `GeomagneticField` | OM/CoMaps app trees | 0 files (OsmAnd: 4 files) |
| `android.hardware.Sensor` imports | OM/CoMaps app trees | only `SensorHelper.java` |
| `getDefaultSensor(11)` / `(3)` | Google Maps decompiled | 0 matches (only 1,2,4,6,8,9,10,14,15,16 appear) |
| `getDefaultSensor(18/19)` step detectors | Google Maps | 0 matches |
| `TYPE_STEP_COUNTER`/`pedometer` | OsmAnd app trees | 0 files |
| `ACCESS_BACKGROUND_LOCATION` | OM, CoMaps, OsmAnd manifests | 0 (only Google Maps has it) |
| `android.hardware.Sensor` in OsmAnd beyond known classes | OsmAnd `net/` tree | only DayNightHelper, LockHelper, OsmAndLocationProvider, StarMapARModeHelper, DayNightMode (enum), no other |
| Sensor settings keys `pref_*`/settings XML | OM/CoMaps resources | 0 sensor/compass settings |
| Google Maps Help articles 6145864, 9023441, 9335399 | HTTP | 404 (content unavailable) |

---

## 9. Evidence ledger summary and reproduction

**Ledger:** [`.rea/work/sensors/INDEX.md`](../../.rea/work/sensors/INDEX.md) — path → what it proves → confidence.
**Matrix (machine-readable):** [`.rea/work/sensors/sensor-capability-matrix.csv`](../../.rea/work/sensors/sensor-capability-matrix.csv).
**Commands:** [`.rea/work/sensors/commands.log`](../../.rea/work/sensors/commands.log).

Primary evidence files:

| File | Contents |
|---|---|
| `sensors/evidence/om-sensor-scan.txt` | OM sensor imports, registration lines, bounded negatives, native compass symbols |
| `sensors/evidence/comaps-sensor-scan.txt` | CoMaps SensorHelper diff vs OM, sensor references, compass strings, location package |
| `sensors/evidence/osmand-sensor-scan.txt` | OsmAnd sha256, SensorManager users, numeric sensor args, jadx registration branch, settings keys, DayNight/LockHelper, AR plugin, external-sensor plugin, bounded negatives, sensor strings |
| `sensors/evidence/gmaps-sensor-scan.txt` | Maps sha256/HTTP probes/badging/permissions/sensor classes/registration calls/hardbrake JNI/string resources |
| `sensors/gmaps/external/status.txt` + `excerpts.md` | external-doc fetch statuses and notes (EXTERNAL-DOC only) |
| `sensors/osmand/jadx/sources/net/osmand/plus/OsmAndLocationProvider.java` | jadx recovery of OsmAnd compass registration (ground truth for §4.3) |
| `sensors/logs/flutter-analyze.log`, `sensors/logs/flutter-test.log` | gate status at snapshot |
| `.rea/work/om/apktool/smali/app/organicmaps/sdk/location/{SensorHelper,LocationUtils}.smali` | smali ground truth for OM compass constants |
