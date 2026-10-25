# My-location direction beam (Google Maps parity) — research + implementation

- **Goal (user request):** "on Google Maps as the device moves, the arrow direction effect also moves — implement that using sensor data."
- **Status:** implemented, tested, emulator-verified (2026-10-25).

## 1. What Google Maps actually does (external research)

| Source | Finding |
|---|---|
| [Google blog: "Always know which way you're headed with this Google Maps update"](https://blog.google/products-and-platforms/products/maps/always-know-which-way-youre-headed-with/) | "we've replaced the direction arrow on your blue dot with a **shining blue beam** — think of it as a flashlight guiding your travels." |
| [Geoawesome write-up of the redesign](https://geoawesome.com/google-maps-get-redesign-of-the-blue-dot-showing-your-position/) | The beam replaced the old arrow; **the beam is wider when the compass is less accurate/uncalibrated** — narrow = confident direction; calibrate with a figure-8. |
| [Google Support thread: "My blue dot is not showing the beam…"](https://support.google.com/maps/thread/5250219/my-blue-dot-is-not-showing-the-beam-that-indicates-which-direction-i-m-facing-please-help?hl=en) | Beam appears only with **Compass Calibration** and **Motion Calibration & Distance** enabled — it is sensor-driven (compass/rotation vector), not the GPS course arrow. |
| Our RE of Google Maps 11.129.0103 (`docs/parity/07-sensors-re.md`) | Maps requests accelerometer, magnetometer (raw+uncalibrated), gyroscope, gravity, game rotation vector; it self-fuses and draws the beam from fused orientation. |

Correct behaviour therefore: (1) blue dot with a translucent beam showing device facing; (2) beam rotates immediately with device orientation (sensor rate), even standing still; (3) width encodes compass accuracy; (4) guidance replaces it with a travel-direction arrow.

## 2. What Navora had before

A blue dot + rotation-vector arrow, with the rotation driven only by `_smooth`, which was updated **only when a GPS fix arrived**. Standing still or between fixes, the arrow did not follow the phone. No beam existed.

## 3. Implementation

| File | Change |
|---|---|
| `lib/features/home/map/my_location_indicator.dart` | Populated pure module: beam sweep per accuracy (high 34°, medium 56°, low 82°, unreliable 100°), constant on-screen length (`headingBeamLogicalLengthPx = 110`), `headingBeamLengthM` fallback, `headingBeamRing` geographic polygon, `showHeadingBeam` rules, `nextVisualHeadingDeg` smoothing, PNG beam generator for tests/future overlays. |
| `lib/features/home/widgets/convoy_map.dart` | Renders the beam as **two translucent fills** (outer 0.13, core 0.16) anchored at the fix and updated at sensor rate. Listens to `myHeadingDegProvider` and rotates the beam/arrow in place via targeted native updates (no full annotation sync). Removes the beam in guidance / no-compass mode. |
| `test/home/my_location_indicator_test.dart` | 16 pure tests: sweep-by-accuracy, image names, visibility rules, zoom-clamped length, ring geometry (apex/radius/sweep), smoothing across the 0/360 seam, PNG validity. |

### Why fills, not a symbol image
MapLibre symbols are collision-tested by default in this plugin (no `icon-allow-overlap` option is exposed). The beam symbol was created but **invisible** because the destination pin occupied the same coordinate and won the collision. Translucent **fill** layers have no placement collision, so the beam always renders; two nested fills approximate the gradient.

### Behaviour
- **Rotation:** fused sensor heading (compass while stationary, GPS course while moving) → smoothed at sensor rate (α≈0.45) → beam and guidance arrow rotate immediately.
- **Width:** high-accuracy compass → narrow beam; degraded accuracy → wide beam; unreliable → widest.
- **Hide:** no magnetometer/heading → no beam (dot only, honest); guidance → travel-direction arrow, beam removed.
- **Camera untouched:** explore stays north-up (Google default); guidance keeps course-up.

## 4. Device verification (AVD MedTrail_API35)

Sensor injection with `adb emu sensor set magnetic-field …` while on Explore:

| Screenshot | Sensor state | Result |
|---|---|---|
| `.rea/device-test/23_beam_tuned_north.png` | `0:40:-20`, accuracy high | Beam points **north**, narrow (~34°) |
| `.rea/device-test/24_beam_tuned_east.png` | `-40:0:-20` | Beam rotates **east** with the field — direction follows the device |
| `.rea/device-test/25_beam_tuned_wide.png` | weak field `4:0:-2` (accuracy low) | Beam becomes **wide** (~82°) — accuracy communicated visually |

Logs (`adb logcat | grep Navora:beam`) show `show=true hasHeading=true compass=true acc=high rot=…`, then `acc=low … sweep=82`.

## 5. Gates

`flutter analyze` clean; full `flutter test` green (16 beam tests); installed and verified on the emulator; debug build installed on the physical vivo device.

## 6. Known limitations / next steps

1. Beam end is a hard arc (fills have no blur); a soft gradient needs a shader or a symbol layer with overlap enabled in the plugin.
2. Beam points along the fused heading (GPS course while moving); Google primarily uses device facing — identical for hand-held walking, consistent with our learned declination for driving.
3. Beam hidden while navigating by design; a small facing beam under the arrow is a possible later addition.
4. Colors/opacities are constants in the pure module — easy to tune from user feedback.