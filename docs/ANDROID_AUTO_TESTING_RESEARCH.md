# Android Auto & Android Automotive OS — In-Depth Testing Research

**Project:** Navora (Flutter + native Car App Library 1.7.0, navigation category)
**Scope:** Everything about testing an Android Auto app on emulators/simulators — what exists, how to set it up, what each tool proves, what it cannot prove, and a concrete plan for Navora.
**Companion doc:** `docs/ANDROID_AUTO.md` (scaffolding/state). This doc is the testing deep-dive.
**Sources:** Android Developers (developer.android.com), Android Open Source Project, Firebase Test Lab / Developer Device Platform, Google Play quality guidelines, Navora repo.

---

## 0. Executive summary (read this first)

1. **There are TWO different "car" platforms and you must not mix them up.**
   - **Android Auto (AA)** = *projection*. The app runs on the **phone**; the car head unit only *displays* it. Testing uses the **Desktop Head Unit (DHU)** on your dev machine connected to a **real phone** (or an AVD running the Android Auto app). The DHU is *not* an emulator of the phone.
   - **Android Automotive OS (AAOS)** = *native in-vehicle*. The app runs **on the car**. Testing uses an **Automotive AVD** in Android Studio. Navora is an **Android Auto (projection)** app today, so the DHU is the primary tool; the AAOS AVD is only relevant if Navora later ships a parked/in-vehicle variant.
2. **The DHU removes the need for a physical car, NOT the phone.** You still need a phone (or phone AVD) with Android Auto installed + developer mode. The DHU is a desktop window that pretends to be the head unit.
3. **Pure-emulator Android Auto is possible but fiddly:** run an x86_64 AVD, sideload the Android Auto APK, enable its developer mode + head unit server, then `adb forward tcp:5277 tcp:5277` + run DHU. It works, but Google's documented/official path is phone + DHU.
4. **DHU is the most powerful testing surface** for AA: touch/rotary/hybrid input, voice (mic + pre-recorded WAVs), day/night, focus, restrictions/driving, sensors (fuel/speed/gear/location/accel/gyro/compass/odometer/parking brake/toll card), instrument cluster, cluster display, media playback status, screenshot, **headless mode + scripted stdin** for CI.
5. **Automated UI testing against the DHU window is NOT officially supported.** The DHU renders in a desktop window; there is no accessibility/automation bridge exposed for Espresso/UI Automator/Maestro to drive it. Automated coverage of the *car face* must come from the **Car App Library testing library** (`TestCarContext`, `SessionController`, `ScreenController`) which runs on the JVM without a device. DHU = manual/exploratory + scripted smoke; `app-testing` library = automated unit/integration.
6. **Firebase Test Lab is being deprecated** (shut down 2026-09-30 → full shutdown 2027-09-30); migrate to **Developer Device Platform (DDP)** (`gcloud beta device-run`). AAOS real-car hardware via Firebase Test Lab exists but is limited early access.
7. **Quality gate:** the `car-app-quality` guidelines (criteria IDs like `DR-1..3`, `VD-1..3`, `DD-1/2`, `NF-1..7`, `MF-1..5`, `PF-1`, `IT-1`, `PA-1`, `NA-1`, `IN-1`, `MA-1`, `SA-1`, `TH-1`, `GB-1`, `PE-1`). Navigation apps must also provide a **"test drive" mode** (`NF-7`) — Navora already has a demo convoy; verify it.
8. **Distribution gate:** Android Auto only surfaces apps installed from **Google Play**. Sideloaded/F-Droid builds will not appear in the car launcher (§7 of `docs/ANDROID_AUTO.md`). DHU testing works regardless.

---

## 1. Platform decision matrix

| Dimension | Android Auto (AA) — Navora today | Android Automotive OS (AAOS) |
|---|---|---|
| Where app runs | Phone | Car IVI |
| Car App Library | Yes (`androidx.car.app:app`) | Yes |
| Primary test tool | **DHU** on dev machine | **Automotive AVD** in Android Studio |
| Needs phone? | Yes (or phone AVD) | No |
| Real-hardware path | Real car + Play install | Pixel Tablet (AAOS image), OEM cars, Firebase Test Lab / CATBox |
| Distraction/parked | Enforced by host; test via `restrict all` | Extended controls (speed/gear) |
| Navora relevance | **Primary** | Only if adding parked/in-vehicle variant |

**Decision for Navora:** focus on DHU + Car App Library JVM tests. Keep AAOS AVD in the back pocket for any future parked experience.

---

## 2. Android Auto testing with the Desktop Head Unit (DHU)

### 2.1 What the DHU is (and is not)

- **Is:** a desktop binary (`desktop-head-unit` / `.exe`) that emulates an Android Auto head unit — renders the projected UI in a window, accepts touch/rotary/voice, sends sensor data, toggles day/night, focus, restrictions.
- **Is not:** a phone emulator, a car, a vehicle hardware simulator, or an automation target. It does not reproduce OEM screen sizes, touch controllers, microphones, audio routing, wireless projection, or OEM customization. Emulator success ≠ vehicle compatibility.
- Location after install: `SDK_LOCATION/extras/google/auto/`. Contains `desktop-head-unit`, `libusb`, `voice/*.wav`, `config/*.ini`.

### 2.2 Prerequisites

- Dev machine: Windows/macOS/Linux.
- Android Studio SDK Manager → SDK Tools → **Android Auto Desktop Head Unit Emulator**.
- Linux only (DHU 2.x): `GLIBC >= 2.32`, `libc++1`, `libc++abi1` (`sudo apt-get install libc++1 libc++abi1`). Wayland: `SDL_VIDEODRIVER=x11 ...`.
- Mobile device running Android 9 (API 28)+ with **Android Auto** installed and updated (Play Store sign-in required on Android 10+ before first DHU run).
- App compiled + installed on the device (debug build is fine for DHU).
- USB data cable (charge-only cables will not work).

### 2.3 Enable Android Auto developer mode

1. Open Android Auto settings (Android 10+: Settings → Apps → Android Auto → Advanced → Additional settings in app; older: Android Auto app → menu → Settings).
2. About → tap **Version** 10 times → accept "Allow development settings?".
3. Overflow menu → **Start head unit server** (foreground service notification appears).
4. Settings → Previously connected cars → ensure **Add new cars to Android Auto** is enabled.

### 2.4 Connect — two methods

**A. USB Accessory Mode (recommended, DHU 2.x, AOA protocol)**
```bash
./desktop-head-unit --usb            # scan & connect first compatible device
./desktop-head-unit --usb=[DEVICE_ID]
```
- First run may show ToS/permission prompts on the phone — approve them.
- Windows may need the **WinUSB** driver; it can interfere with ADB. If discovery fails: `adb kill-server` then retry, or use method B.

**B. ADB Tunneling (reliable fallback)**
```bash
adb forward tcp:5277 tcp:5277
cd SDK_LOCATION/extras/google/auto
./desktop-head-unit                 # Windows: desktop-head-unit.exe
```
- Requires head unit server running on the phone (step 2.3).
- Override port: `./desktop-head-unit --adb=5999` or `--adb=localhost:5999`.

### 2.5 CLI flags

| Flag | Purpose |
|---|---|
| `-c, --config=FILE` | Load `.ini` config (repeatable; later overrides) |
| `-i, --input=INPUT` | `touch` / `rotary` / `hybrid` |
| `-a, --adb=HOSTPORT` | ADB transport (port/host) |
| `-a, --usb=DEVICE_ID` | USB AOA transport |
| `-v, --version` | Version |
| `-l, --licenses` | OSS licenses |
| `-h, --headless` | **No UI** — for CI/scripted runs |
| `-t, --always_show_window_on_top` | Keep DHU window on top |
| `-?, --help` | Help |

### 2.6 Configuration file (`~/.android/headunit.ini` or `-c`)

Sample:
```ini
[general]
touch = true
touchpad = false
controller = false
instrumentcluster = false
resolution = 800x480
dpi = 160
framerate = 30
fueltypes = unleaded,electric,hydrogen
evconnectors = supercharger

[sensors]
location = true
fuel = true
speed = true
gear = true
parking_brake = true
```

**Video resolutions supported:** 480p (800×480 default), 720p (1280×720), 1080p (1920×1080). Other aspect ratios via `marginwidth`/`marginheight`/`margins`/`cropmargins`. `normalizedpi`, `realdpi`, `pixelaspectratio`, `contentinsets`.

**Input:** `inputmode` (`default`/`touch`/`rotary`/`hybrid`), `controller`, `touch`, `touchpad`, `touchpadnavigation`, `touchpadtapasselect`, `touchpaduiabsolute`.

**Sensors (must be enabled here or commands are ignored):** `accelerometer`, `compass`, `driving_status`, `fuel`, `gyroscope`, `location`, `night_mode`, `odometer`, `speed`, `toll_card`, `gps_satellite`, `parking_brake`, `gear`.

**Misc:** `instrumentcluster`/`navcluster`/`phonecluster`, `playbackstatus`, `driverposition` (`left`/`center`/`right`), `windowleft`/`windowtop`, `fueltypes`, `evconnectors`.

**Cluster display (rich, e.g. map tiles)** — DHU ≥ 2.1 (beta channel): a `[display:cluster]` section with `displaytype = cluster`, combinable via multiple `-c` files.

**Configurable emulator note:** for AAOS AVDs, RROs (`com.android.systemui.rro.left/right/bottom/bottom.rounded`) and cutout emulation RROs change system bar position/cutouts — useful to test irregular screens.

### 2.7 Console commands (the testing surface)

Commands typed in the terminal where DHU runs; multiple per line separated by `;`. Also scriptable via `./desktop-head-unit < script.txt`.

**System:** `help [cmd]`, `quit`/`exit` (Alt+Q), `sleep [s]`, `screenshot filename.png`, `licenses`, `keycode <name>`.

**Touch:** `tap x y`; multi-touch via right-click + hold.

**Rotary:** `dpad {up|down|left|right|ur|dl|ul|dr}`, `dpad soft {left|right}`, `dpad click` (Return), `dpad back` (Backspace), `dpad rotate left/right` (1/2), `dpad flick left/right` (Shift+1/2). Mouse scroll wheel → `dpad rotate`; middle click → `dpad click`.

**Microphone/voice:** `mic begin` (M), `mic play filename.wav`, `mic repeat`, `mic reject {on|off}`. Bundled WAVs in `voice/`: `navhome.wav`, `navwork.wav`, `navsoh.wav`, `navgoogle.wav`, `exitnav.wav`, `howlong.wav`, `showtraffic.wav`, `showalternateroute.wav`, `pause.wav`, `nextturn.wav`.

**Sensors:** `fuel [pct]`, `range [km]`, `lowfuel {on|off}`, `accel [x y z]`, `compass bearing [pitch] [roll]`, `gyro [x y z]`, `location lat long [accuracy altitude speed bearing]`, `odometer km [trip]`, `speed [m/s]`, `tollcard {insert|remove}`, `gps_satellite ...`, `parking_brake engaged`, `gear gear_value`.

**Day/night:** `day` (Shift+N), `night` (Ctrl+N), `daynight`/`nightday` (N).

**Focus:** `focus video {on|off|toggle}`, `focus audio {on|off|toggle}`, `focus nav {on|off|toggle}`.

**Restrictions/driving:** `restrict none` (U), `restrict all` (Shift+U).

**Keycodes:** `home`, `back`, `call`/`endcall`, `search`, `media_play_pause`/`media_play`/`media_pause`, `media_next`/`media_previous`, `media`, `navigation`, `tel`.

### 2.8 Navora-specific DHU manual test matrix (from `docs/ANDROID_AUTO.md` §5)

1. Install DHU; `adb forward tcp:5277 tcp:5277`; `./gradlew :app:installDebug`.
2. Phone connected → Navora appears under navigation apps.
3. Matrix:
   - trips list (0 / 1 / 6+ rows),
   - Search submit → guidance,
   - Demo → maneuver + ETA,
   - Mute toggle,
   - End → back to root,
   - day/night,
   - wide + portrait,
   - rotary input,
   - kill phone screen → guidance + notification persist (foreground service).

**Additional recommended DHU scenarios for Navora:**
- Force-stop app → reopen; clear data → reopen; lock/unlock phone; USB disconnect/reconnect.
- Demo convoy with `restrict all` (simulated driving) — verify restricted UI behavior and that navigation guidance still works.
- `speed`/`gear`/`parking_brake` changes for any speed-dependent logic.
- Voice: `mic play voice/navgoogle.wav` → verify search/navigation intent handling.
- Cluster display if Navora ever pushes navigation metadata to cluster.
- Screenshot capture for Play Store listing + review evidence: `screenshot dh_*.png`.

### 2.9 What DHU cannot prove

- OEM screen dimensions/touch controllers/rotary hardware/microphones/speaker routing/steering-wheel buttons/USB/wireless projection/OEM customization.
- Real-vehicle audio focus, background location, notification behavior under Doze.
- Play Store distribution/approval behavior (must test via Internal Test Track + real car or Pixel Tablet).
- Performance/thermal on real hardware.

---

## 3. Pure-emulator Android Auto (no physical phone)

Documented by community (StackOverflow/XDA). Google's official path is phone + DHU, but AVD works:

1. Create AVD: system image `system-images;android-33;google_apis_playstore;x86_64` (or similar, with Play Store).
2. Boot AVD; install Android Auto APK (x86_64 build, e.g. from APKMirror) via `adb install`.
3. Enable AVD developer options (tap Build number 7×).
4. Open Android Auto settings in AVD → tap Version 10× → developer mode.
5. Three-dots menu → **Start head unit server**.
6. `adb forward tcp:5277 tcp:5277`
7. `SDL_VIDEODRIVER=x11 .../desktop-head-unit` (Linux Wayland).
8. Linux: may need `LD_LIBRARY_PATH` pointing at emulator/NDK libc++.

**Caveats:** Android Auto on AVD is not a supported configuration; Play Services/Android Auto versions must match; wireless/USB projection not applicable; some features (location, mic) differ. Use for smoke checks only; treat phone + DHU as authoritative.

---

## 4. Android Automotive OS (AAOS) emulator testing (for reference / future)

Even though Navora is AA today, this is the path if a parked/in-vehicle variant is ever added.

### 4.1 System images

- Generic images via SDK Manager → SDK Platforms → Show Package Details → Automotive targets (API 28–34+). Include Google Play services + Google Automotive App Host (API 29+; API 28 image lacks host). Some images only downloadable via Android Studio preview, then usable in stable.
- OEM images: GM, Honda, Mazda, Polestar, Renault Group (follow OEM sites).
- Pixel Tablet as hardware (§6).

### 4.2 Create AVD

- Device Manager → Create Virtual Device → Automotive category → pick hardware profile (1024p/1080p/1408p/Portrait/Ultrawide/Distant Display) → select Automotive system image → Finish.
- Custom hardware profiles supported only with non-Play-Store images.
- Recommended RAM ≥ 4 GB, storage ≥ 8 GB.

### 4.3 Extended controls (car-specific)

- **Car data / VHAL:** modify `VehiclePropertyIds` (e.g. `PERF_VEHICLE_SPEED`, `GEAR_SELECTION`, `PARKING_BRAKE_ON`) via Car data tab or `adb shell cmd car_service inject-vhal-event`.
- **Simulate driving:** set speed non-zero + gear ≠ P (Park). Parked = gear P.
- **Distraction-optimized activities** (e.g. `CarAppActivity`) only show while UX restrictions active if installed from Play Store → use non-Play-Store image for dev.
- **Rotary controller:** focus APIs (keyboard navigation).
- **Media apps:** no launch activity; Run config → Launch: Nothing.

### 4.4 Configurable emulator (RROs)

- Modify system bar position: `com.android.systemui.rro.bottom`, `.bottom.rounded`, `.left`, `.right`.
- Emulate display cutouts: `com.android.internal.display.cutout.emulation.top_and_right`, `.free_form`, `.automotive_ultrawide_cutout`.
- Recommended combos: 1080p landscape + left/right bar; Ultrawide + left + ultrawide cutout.

### 4.5 AOSP Car AVD (build from source)

For OEM/platform work: build `sdk_car_x86_64` via AOSP (`lunch sdk_car_x86_64-userdebug && m`), run `emulator`. Also CATBox/Spectatio for AAOS compliance.

---

## 5. Automated testing layers for a Car App Library app

### 5.1 Layer 1 — Pure JVM unit tests (already in Navora)

- `android/app/src/test/.../car/CarNavStateTest.kt`, `CarBridgeTest.kt` (JUnit4).
- Test `CarNavState`, `CarBridge` validation/sanitization, maneuver mapping, distance units, trip caps.
- **No device/emulator needed.** Fast, runs in CI trivially.
- Add: `CarHostPolicy` tests (already JVM-tested per docs), template-construction logic if extracted.

### 5.2 Layer 2 — Car App Library testing library (JVM, no device)

Dependency: `androidx.car.app:app-testing` (add `testImplementation`). Provides:
- `TestCarContext.createCarContext(context)` — fake car services.
- `FakeHost` — simulates host.
- `SessionController` — move Session through Lifecycle states, inject TestCarContext.
- `ScreenController` — move Screen through states; `getTemplatesReturned()` to assert which Template/Screen was produced.
- `TestScreenManager`, `TestAppManager`, `TestNavigationManager` (navigation managers, trips sent, navigation started/ended counts, toasts).
- `FakeHost.setMicrophoneInputData(InputStream)` for voice input testing.

Use this to assert: given a snapshot, `NavoraRootScreen.onGetTemplate()` returns a `PlaceListMapTemplate` with expected rows; `NavoraGuidanceScreen` returns `NavigationTemplate` with `TravelEstimate`; navigation manager receives `updateTrip`. This is the *automated* proof that the car face behaves correctly — DHU cannot give you this in CI.

### 5.3 Layer 3 — Instrumented tests (androidTest, emulator/device)

- Espresso / Compose UI tests for any phone-side Activities (Navora's `MainActivity` is Flutter; car face is templates, not Activities, so limited).
- UI Automator for system-level flows (notifications, permission dialogs, foreground service).
- Robolectric alternative for running Espresso/Compose on JVM (optional).
- **Media Controller Test app** for `MediaBrowserService` (N/A for Navora — it's navigation, not media, but reference).

### 5.4 Layer 4 — DHU manual/exploratory + scripted smoke

- Headless mode `-h` + stdin scripts (`sleep`, `screenshot`, `tap`, sensors) for CI smoke: launch session, open root screen, capture screenshot, assert file exists/non-zero.
- Not a full automation framework; treat as smoke only.

### 5.5 Layer 5 — Real hardware / cloud

- **Pixel Tablet** with AAOS image (can also act as Android Auto receiver on `user` images) — real hardware for AAOS + AA receiver testing.
- **Firebase Test Lab** (deprecated 2026-09-30, full shutdown 2027-09-30) — limited AAOS car hardware access (early access, limited devs).
- **Developer Device Platform (DDP)** — successor: `gcloud beta device-run` for instrumentation tests on physical/virtual devices; longer shard timeouts (3h), test-APK-only.
- **Real vehicle** via Internal App Sharing / Internal Test Track (Play) — final validation. Sideloaded builds won't appear in car launcher.
- **CATBox / Spectatio** (AOSP) — AAOS compliance/performance suites for OEMs.

---

## 6. Quality guidelines (car-app-quality) — what reviewers check

Categories supported: Media, Media (templated), Messaging (notifications/templated/calling), Navigation, POI, IOT, Weather, Video, Games, Browsers (labs). Navora = **Navigation**.

Key criteria IDs relevant to Navora navigation:
- `DR-1` app-specific buttons respond ≤ 2 s; `DR-2` launch ≤ 10 s; `DR-3` content load ≤ 10 s.
- `VD-1` icons/colors meet contrast; `TH-1` light+dark theme support (Car App Library ≥ 1.9).
- `DD-1` navigation audio channel only for nav instructions; `DD-2` video/games/browsers not launchable while driving.
- `NF-1` turn-by-turn directions; `NF-2` only map content on surface; text directions/ETA on template components; `NF-3` trigger nav notifications when text directions; `NF-4` send next-turn to cluster; `NF-5` don't duplicate when another nav app active; `NF-6` handle nav requests from other apps; **`NF-7` provide "test drive" mode simulating driving** (Navora demo convoy — verify).
- `NA-1` no ads in notifications; `IN-1` only relevant notifications.
- `PA-1` simple purchase flows (N/A unless IAP).
- `SA-1` no animated elements (canvas animations allowed while parked).
- `PE-1` (AAOS) no functionality via own activities except setup/settings/sign-in while parked.

Pre-submission: test UX + verify all category criteria. Navora's Play review (nav category) takes 1–3 weeks.

---

## 7. Distribution & testing gates

- **Android Auto surfaces only Play-installed builds.** Debug/locally-installed builds work in DHU; sideloaded/F-Droid builds will not appear in the car launcher. This is a policy rule, not a bug — do not "fix" with extra permissions.
- **"Allow unknown sources"** developer option applies to media/messaging/parked apps but **not** to Car App Library apps.
- Real-vehicle testing requires install from trusted source (Play) except unknown-sources exception above. Use Internal App Sharing / Internal Test Track for pre-review builds.
- Play path: declare AA navigation in Play Console, privacy policy (background location + Firebase trip sharing), Data Safety, attach DHU video + test account.

---

## 8. CI/CD integration blueprint

### 8.1 Unit tests (no emulator)
```bash
cd android && ./gradlew :app:testDebugUnitTest
flutter test test/car/car_channel_contract_test.dart
```
Runs on any CI runner. Add `app-testing` library tests here.

### 8.2 DHU smoke in CI (headless + scripted)
```bash
adb forward tcp:5277 tcp:5277
./desktop-head-unit -h < dh_smoke.txt   # sleep, screenshot, etc.
```
Requires a connected phone or AVD with Android Auto + head unit server. Fragile; use for smoke only.

### 8.3 Emulator-based instrumented tests (GitHub Actions)
- Use `budtmo/docker-android` or `reactivecircus/android-emulator-runner` action.
- KVM required (`--device /dev/kvm`).
- Build APK + test APK; `./gradlew connectedDebugAndroidTest`.
- Maestro flows for high-level journeys (YAML), screenshot capture, JUnit reports.

### 8.4 CircleCI-style parallelization
- Build once, attach workspace, split tests by timing across N VMs, each with its own AVD.

### 8.5 Real-device cloud (DDP successor to Firebase Test Lab)
- `gcloud beta device-run` for instrumentation tests; longer timeouts, test-APK-only, supports physical + virtual.

---

## 9. Navora-specific recommendations & gaps

**Already good:**
- JVM unit tests for `CarNavState`/`CarBridge` (validation, maneuver mapping, distance units, trip caps).
- `CarHostPolicy` JVM-tested; debug/release host validator split.
- `CarSyncController` throttling + foreground service + ongoing notification.
- Demo convoy satisfies `NF-7` test-drive requirement (verify it's reachable from car UI).

**Gaps to close (testing):**
1. Add `androidx.car.app:app-testing` dependency and write `SessionController`/`ScreenController` tests asserting template types/rows for Root/Search/Guidance screens (currently no automated car-face coverage).
2. Add a DHU manual test checklist to CI/PR (the §2.8 matrix) — currently only documented.
3. Add headless DHU smoke script (`dh_smoke.txt`) producing a screenshot artifact.
4. Add instrumented `androidTest` for `NavoraNavigationService` foreground service + notification.
5. Verify demo convoy works under `restrict all` (driving) and rotary-only input.
6. Verify cluster display metadata (`NF-4`) if implementing cluster support.
7. Add contrast/theme check (`VD-1`, `TH-1`) — light/dark on Car App Library ≥ 1.9.
8. Plan Play Internal Test Track build + real-vehicle or Pixel Tablet validation before submission.
9. Document F-Droid/phone-only vs Play/AA difference in release notes (`aa.store_gate`).

---

## 10. Troubleshooting DHU

- **Blank screen on first connect:** close DHU; restart head unit server on phone; restart DHU; approve permission prompts; restart again if needed.
- **DHU won't discover phone (Windows):** install WinUSB driver; `adb kill-server`; or use ADB tunneling.
- **Sensors ignored:** must be enabled in `[sensors]` section of config.
- **Wayland (Linux):** `SDL_VIDEODRIVER=x11`.
- **GLIBC too old:** upgrade OS / use distro with GLIBC ≥ 2.32.
- **Android Auto won't start head unit server:** ensure developer mode enabled; "Add new cars to Android Auto" enabled; screen unlocked.
- **App not appearing in car launcher:** only Play-installed builds appear; DHU works with any build for dev.
- **Firebase Test Lab deprecation:** plan migration to DDP before 2027-09-30.

---

## 11. Reference index

- DHU: https://developer.android.com/training/cars/testing/dhu
- Testing cars overview: https://developer.android.com/training/cars/testing
- AAOS emulator: https://developer.android.com/training/cars/testing/emulator
- Configurable emulator: https://developer.android.com/training/cars/testing/emulator/configurable
- AAOS on Pixel Tablet: https://developer.android.com/training/cars/testing/aaos-on-pixel
- Firebase Test Lab (cars): https://developer.android.com/training/cars/testing/firebase
- Car App Library test library: https://developer.android.com/training/cars/apps/library/test-library
- Car app quality: https://developer.android.com/docs/quality-guidelines/car-app-quality
- CATBox: https://source.android.com/docs/automotive/tools/catbox
- Spectatio: https://source.android.com/docs/automotive/tools/spectatio
- Firebase Test Lab deprecation → DDP: https://docs.cloud.google.com/developer-device-platform/device-run/migrate
- Navora: `docs/ANDROID_AUTO.md`

---

*Research compiled 2026-11-04 from primary sources; verify version-specific details (DHU 2.x, Car App Library 1.7.0) against current SDK Manager before acting.*