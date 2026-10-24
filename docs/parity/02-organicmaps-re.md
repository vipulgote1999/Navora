# Organic Maps 2026.09.29-32 — Reverse-Engineering Report (+ CoMaps delta)

- **Task:** `task-2` · **Owner:** `organicmaps-re` · **Date:** 2026-10-24 · **Branch:** `feat/navora-organicmaps-parity`
- **Method:** REA + android-re-toolkit static analysis of the shipped F-Droid APKs. apktool 3.0.3 (resources),
  garlic 1.8 (Java decompile + call-graph CSVs), aapt2 (badging), apksigner, readelf/nm/strings on the shipped
  liborganicmaps.so. **No device, no runtime observation, no live network capture.**
- **Raw evidence root:** `.rea/work/om/` (primary) and `.rea/work/comaps/` (delta). Evidence ledger with
  per-path confidence: [.rea/work/om/INDEX.md](../../.rea/work/om/INDEX.md). Machine-readable capability
  inventory: [.rea/work/om/feature-inventory.json](../../.rea/work/om/feature-inventory.json) (144 rows,
  13 areas). Command history: [.rea/work/om/commands.log](../../.rea/work/om/commands.log).
- **Confidence convention:** **high** = direct artifact observation; **medium** = derived from decompiled
  naming / 2+ artifacts; **low** = inference from absence or naming only. Every claim below cites a path; when
  the claim is an inference it says so.

---

## 0. Verdict in one page

**What Organic Maps is, mechanically.** A single-activity Android UI (Java/Kotlin) over one large stripped C++
core. The APK ships liborganicmaps.so (15,634,944 B for arm64) with **442 Java_* JNI exports**, and 41 Java
classes in an embedded SDK namespace (`app.organicmaps.sdk.*`) declare **~400 native methods**. The C++ core owns
the entire map product: vector renderer (drape) over a Vulkan/GL surface, offline search index, offline routing
engine (5 profiles), offline map download/storage (MWM), bookmarks/tracks file engine (KMB/KML/KMZ/GPX/GeoJSON),
OSM editor API client, native HTTP stack (with shipped TLS roots), and even turn-instruction *phrase generation*.
Java owns the UI, Android services (navigation foreground service, track recording, downloader), TTS playback,
location, deep links, sharing, Android Auto templates and all settings/preferences plumbing.

**Feature depth for parity purposes.** The product surface is broad and mature: a 1322-node downloadable map
catalogue with sizes/hashes; category+name+address search with a 21k-line synonym dictionary and 23 curated
category groups; a place page with 47 detail layouts and a 15-action button model; turn-by-turn with lane
guidance, road shields, speed limits, speed-camera modes, 51-language voice guidance; route planning with
stops, avoid-types, stop optimization, elevation profile, transit legs; bookmarks (lists, colors, icons,
sorting, map-label placement) and tracks (recording service, stats, elevation, share/export); OSM editing with
OAuth2, opening-hours editor and WorkManager upload; Android Auto with 21 car screen classes; deep links for
geo/ge0/omaps and file imports for 6 formats.

**What is *not* there (bounded negatives, important for parity honesty).** No home-screen widgets; no cloud
account or bookmark sync (backup is a local file/Android auto-backup only); no analytics/crash/ads SDK; no
Wear UI (a no-op WearBridge hook exists, publisher is NO_OP); no live traffic data source observed (traffic
layer is a toggle over map data); no photos/photo-upload system; transit is planned, and turn-by-turn transit
navigation was not observed.

**CoMaps delta in one line.** Same codebase that forked and kept evolving separately: it *adds* local Favorites
backup, Mangrove place reviews, an exported navigation-data provider, per-app locale, custom map server, speed
limit display, auto-reroute toggle, profile-scoped avoid options (walking/cycling), EV charging-socket editing,
vacant-business marking, explore-by-touch accessibility and expanded socials; it *removes* the satellite/custom
tile layer, cycling/hiking/satellite layer toggles, the color picker, donation/crowdfunding UI and Wear hooks,
and it packages map styles/download metadata differently (older core data formats).

**Parity read-through for Navora.** The *behaviours* are portable; the *engine* is not. Nothing about Organic
Maps' advantage requires its C++ renderer/routing/search engine — it requires the same **jobs and feedback
contracts**: per-region download with size/status/update state, a place page with the same information
hierarchy and action set, guidance that shows turn+next+lanes+speed-limit+ETA, and settings that expose the
same policy knobs. Section 8 lists what is directly reusable as a design/data contract in Flutter with MapLibre.

---

## 1. Identity & verification

| Check | Value | Evidence |
|---|---|---|
| Package | `app.organicmaps` | `aapt2 dump badging` |
| versionName / versionCode | `2026.09.29-32-FDroid` / `26092932` | `aapt2 dump badging` |
| minSdk / targetSdk / compileSdk | 21 / 36 / 36 | `aapt2 dump badging` |
| Size / SHA-256 | 63,797,784 B / `654a736d43317084f13560281fe7013f869800610e9d6036b6789d9c9e07f8bc` | `sha256sum`; matches brief |
| Signer | FDroid, cert SHA-256 `e216fc386c327ec88d056026f1dea27be2bc3f9d7ee956e4361c4b64ec459fe9` | `apksigner verify --print-certs` |
| DEX | classes.dex + classes2.dex | .rea/work/om/apk-filelist.txt |
| Native | 4 ABIs x liborganicmaps.so; arm64 = 15,634,944 B, stripped, BuildID 9f9f79cc... | `readelf -h`, `file` |
| Permissions (16) | FINE/COARSE location, LOCATION_EXTRA_COMMANDS, INTERNET, ACCESS_NETWORK_STATE, WAKE_LOCK, FOREGROUND_SERVICE(+LOCATION/+MEDIA_PLAYBACK/+DATA_SYNC), POST_NOTIFICATIONS, car.app.ACCESS_SURFACE, car.app.NAVIGATION_TEMPLATES, RECEIVE_BOOT_COMPLETED, READ_EXTERNAL_STORAGE (maxSdk 22), custom signature permission | .rea/work/om/apktool/AndroidManifest.xml:8-41 |
| Locales | 61 application-label locales | `aapt2 dump badging` |
| Backup | Android backup includes bookmarks/ + settings.ini | .rea/work/om/apktool/res/xml/backup_content.xml |
| CoMaps delta target | `app.comaps.fdroid` 2026.10.05-19, code 26100519, 70,478,884 B, sha256 `90b091be...` | verified; **brief's size (50,016,256) is wrong, hash matches** |

> **Brief corrections:** (1) the package namespace is app.organicmaps, not com.mapswithme.maps (that was the
> pre-2021 Maps.Me lineage); (2) there are **no home-screen widgets**; (3) the duckdb CLI is *not* installed
> (garlic's DuckDB import failed with code 2 — decompile+CSVs still completed); (4) jadx is present on the box
> but was not needed (garlic decompiled 3,329 classes).

---

## 2. Architecture

### 2.1 Layers

    ┌──────────────────────────────────────────────────────────────────────────────────────────┐
    │ Android app layer — app.organicmaps.*  (495 decompiled classes)                          │
    │  MwmActivity (single-activity shell) · place page · search · routing plan · navigation    │
    │  downloader UI · bookmarks · editor · settings · help                                    │
    │  Services: NavigationService(FGS) · TrackRecordingService · DownloaderService            │
    │            AndroidAutoService (androidx.car.app)                                          │
    │  Platform: AndroidManifest components · deep links · FileProvider · WorkManager          │
    │            androidx.car.app templates · Android TTS (android.speech.tts) · GMS fused loc │
    ├──────────────────────────────────────────────────────────────────────────────────────────┤
    │ Embedded SDK layer — app.organicmaps.sdk.* (41 classes, ~400 native decls)                │
    │  Framework(122 natives) Map(21) MapStyle(3) Router(4) SearchEngine(10) MapManager(28)    │
    │  BookmarkManager(36) BookmarkCategory(14) Track(9) Editor(51) OpeningHours(13)           │
    │  OsmOAuth(6) TrackRecorder(7) LocationState(6) TtsPlayer(3) HttpClient(6) Config(16)      │
    │  RoutingOptions(5) TrafficState(4) IsolinesManager(2) SubwayManager(1) WearBridge(NO-OP)  │
    ├────────────────────────────── JNI (442 Java_* exports) ──────────────────────────────────┤
    │ C++ core — liborganicmaps.so (stripped, ~15.6 MB arm64)                                 │
    │  drape renderer (Vulkan/GL) · search index · routing engine (5 profiles) · MWM storage / │
    │  map downloader · bookmarks/tracks (KMB/KML/KMZ/GPX/GeoJSON) · OSM editor API client ·   │
    │  TTS phrase generation · HTTP/curl with shipped TLS roots · settings.ini config store    │
    ├──────────────────────────────────────────────────────────────────────────────────────────┤
    │ Shipped data — assets/ (175 entries)                                                     │
    │  countries.json (map catalogue) · classificator/types/categories (+cuisines/brands)      │
    │  editor.config · 3 drules_*.bin styles · vulkan_shaders · 17 fonts · 41 POI symbols      │
    │  sound-strings/ (51 languages) · countries-strings/ (41) · icudt78l.dat · languages.txt  │
    └──────────────────────────────────────────────────────────────────────────────────────────┘

### 2.2 The C++/Java boundary (what is and is not portable)

Evidence: .rea/work/om/jni-exports.txt (442 symbols), .rea/work/om/framework-natives.txt, and per-class native
counts from .rea/work/om/tools/extract.py natives.

| Capability | Owned by | Evidence |
|---|---|---|
| Map rendering, styles, layers, camera | **C++** (Java only attaches a surface and forwards touch/scale) | `sdk/Map.java#nativeCreateEngine,nativeAttachSurface,nativeSurfaceChanged,nativeOnTouch,nativeOnScale`; `sdk/MapStyle.java` |
| Search (name/address/category/bookmark) | **C++** | `sdk/search/SearchEngine.java#nativeRunInteractiveSearch,nativeRunSearchMaps,nativeRunSearchInBookmarks,nativeSelectResult` |
| Route building, alternatives, avoid options, transit legs, elevation | **C++** | `sdk/Framework.java#nativeBuildRoute,nativeGetRoutePoints,nativeGetTransitRouteInfo,nativeGetRouteAltitudeData`; `sdk/Router.java`; `sdk/routing/RoutingOptions.java` |
| Turn instructions, lanes, speed limits, road shields, notification text | **C++** generates the model + spoken phrase string | `sdk/routing/RoutingInfo.java`; `Framework.nativeGenerateNotifications`; `Framework.nativeGetRouteFollowingInfo` |
| Map download, storage, updates, disk space | **C++** | `sdk/downloader/MapManager.java` (28 natives), `Framework.nativeChangeWritableDir` |
| Bookmarks/tracks files, sorting, colors, elevation | **C++** | `sdk/bookmarks/data/BookmarkManager.java` (36 natives), `Track.java` |
| OSM editing, opening hours, OAuth, upload | **C++** (Editor 51 natives, OsmOAuth 6) | `sdk/editor/*` |
| HTTP + TLS | **C++** native client (Java only gets progress/data callbacks) | `sdk/util/HttpClient.java#nativeOnProgress,nativeOnData,nativeOnComplete`; `res/xml/network_security_config.xml` |
| Settings persistence | C++ Config (16 natives) writing settings.ini | `sdk/util/Config.java`; `res/xml/backup_content.xml` |
| **All UI/UX, navigation between screens, services, notifications, TTS audio, location, intents, Android Auto** | **Java/Kotlin** | `app/organicmaps/**` (495 classes) |

**Consequence for parity:** the entire "offline engine" advantage is inside the shared library; it is not
observable beyond its API contract and cannot be reused from Flutter without FFI. What *is* reusable is the
**model** each Java wrapper exposes (see Section 8) — those models are effectively Organic Maps' own product spec.

### 2.3 Bootstrap and lifecycle

Observations:

- `MwmApplication` (app class, manifest line 42) creates the `OrganicMaps` SDK context (`sdk/OrganicMaps.java`:
  nativeInitPlatform, nativeInitFramework, nativeAddLocalization, nativeSetSettingsDir), then wires
  initNavigationService, location helper, display manager and activity lifecycle callbacks
  (onActivityCreated/Resumed/Paused/Stopped/Destroyed).
- `SplashActivity` (manifest line 43) is the **only exported entry point for intents**: all deep links,
  share targets and file imports land there, then dispatch to MwmActivity. It has 15 intent filters
  (geo/ge0/om/mapsme, https omaps.app/ge0.me/openstreetmap.org, KML/KMZ/GPX/GeoJSON VIEW + SEND, KMB path
  patterns) — see 5.9.
- MwmActivity is launchMode=singleTask, uiMode config change, MwmTheme.MainActivity (manifest line 333).
- First run forces a world-map download: DownloadResourcesLegacyActivity + the DownloadResourcesActivity
  launcher alias (manifest lines 326-332; strings download_resources).
- Background work: androidx.work for OSM-change upload (`background/OsmUploadWork.java`), DownloaderService
  for map downloads, TrackRecordingService for recording, NavigationService for guidance; boot rescheduling
  receivers from WorkManager (manifest lines 388-422) plus RECEIVE_BOOT_COMPLETED.

### 2.4 Data formats shipped/used

| Format | Use | Evidence |
|---|---|---|
| **MWM** | offline map regions; versioned catalogue countries.json v=260928, per-node size s + hash h; data-file extension queried from native (nativeGetDataFileExt) | `assets/countries.json`, `CountryItem`, `Framework.nativeGetDataVersion` |
| **KMB** | bookmark-list archive for sharing (zip of KML + metadata) | `FileType.Kmb`, manifest .kmb pathPatterns, `BookmarkManager.nativePrepareFileForSharing` |
| **KML / KMZ / GPX / GeoJSON / JSON** | bookmark/track import & export; XML schemas present in native strings (topografix GPX 1.1, gpx_style 0.2, garmin GpxExtensions v3, opengis KML 2.2, google kml ext 2.2) | native strings sweep; `FileType`; manifest mimeTypes |
| **classificator/types/categories** | OSM feature taxonomy + search synonyms | `assets/classificator.txt` (1,566 lines), `types.txt` (1,659), `categories.txt` (21,624 lines) |
| **editor.config** | editable OSM tag schema (32 fields) | `assets/editor.config` (1,525 lines) |
| **sound-strings/*.json** | per-language TTS phrase templates (51 languages) | `assets/sound-strings/en.json/localize.json` |
| **drules_*.bin** | compiled draw-rule/style binaries (3: default, outdoors, vehicle) | `assets/drules_*.bin` |
| **settings.ini + Android prefs** | native config store + typed prefs mirrored by Config natives | `res/xml/backup_content.xml`, `sdk/util/Config.java` |

---

## 3. Module map

Package counts from the garlic decompile (`app/organicmaps/**`, 495 files).

| Package | Files | Responsibility |
|---|---|---|
| `sdk/` (+subpackages) | ~140 | JNI wrappers and models: Framework, Map, MapStyle, Router, bookmarks/data, routing, search, downloader, editor, location, maplayer, util, settings, display, car, sound, products, wear, widget/placepage |
| `editor/` | 30 | Add/edit-place UI, category picker, OSM login/profile, opening-hours editor |
| `bookmarks/` | 22 | Lists screen, list screen, category settings, sorting, sharing, move dialogs |
| `routing/` | 21 | Route plan UI, navigation controller, error dialogs, elevation chart, transit steps |
| `widget/placepage` (+sections) | 33 | Place page bottom sheet, buttons, sections (hours/phone/wiki/links/notes/track), elevation chart |
| `downloader/` | 14 | Download manager UI + foreground service + notifier + on-map downloader |
| `search/` | 13 | Search screen, categories, history, suggestions, tabs |
| `settings/` | 12 | Settings + sub-screens (storage path, voice, driving options, background tiles) |
| `maplayer/` | 9 | Layer bottom sheet, layer toggles, button controller |
| `widget/` (menu, recycler, colorpicker) | ~28 | Reusable UI widgets; color picker (grid/spectrum/sliders) |
| `car/`, `sdk/car/` | 48 + 15 | Android Auto templates (21 screen classes + helpers/interfaces/renderer), car display/renderer/sensors/routing helpers |
| `util/`, `base/`, `adapter/`, `dialog/`, `help/`, `intent/`, `background/`, `location/` | ~40 | Base activities/fragments, theming, sharing, HTML help, intent dispatch, WorkManager, recording service |
| `wear/`, `sdk/wear/` | 4 | Navigation-state publishing **hook only** (no-op in shipped APK) |

---

## 4. Screen and feature inventory

Full machine-readable rows: `.rea/work/om/feature-inventory.json` (144 capabilities). Below is the human
summary by area; every row cites the strongest evidence path.

### 4.1 Offline maps (14 rows, ids offline.*)
| Screen / capability | Status and evidence |
|---|---|
| Downloader screen (hierarchical list, 1322 nodes) | present · `res/layout/fragment_downloader.xml`, `downloader/DownloaderFragment.java`, `assets/countries.json` |
| Region size / downloaded / progress / queued | present · `CountryItem.java` (size, downloadedBytes, progress, status), `strings#mb_downloaded` |
| Download / update / cancel / retry / delete | present · `DownloaderAdapter.java#getDownloadMenuItem,getUpdateMenuItem,getCancelMenuItem,onDeleteActionSelected`; 23 `downloader_*` strings |
| Background download service + notification + channel | present · manifest:366, `downloader/DownloaderService.java`, `DownloaderNotifier.java` |
| Auto-download while browsing / along route | present · `prefs_main.xml#pref_autodownload`, `RoutingMapsDownloadFragment.java` |
| Cellular-data policy (ask/always/never + roaming warning) | present · `arrays.xml#mobile_data_options`, `strings#download_over_mobile_message` |
| Storage location chooser / move maps / free-space checks | present · `settings/StoragePathFragment.java`, `MapManager.nativeMoveFile,nativeHasSpaceToDownload*`, ManageSpaceActivity alias |
| Delete map (with "edits will be deleted" warning) | present · `strings#downloader_delete_map_dialog` |
| World overview first-run download (64.8 MB + 8.4 MB) | present · `strings#download_resources`, DownloadResourcesLegacyActivity |
| Downloaded-regions purple overlay toggle | present · `Framework.nativeSetShowDownloadedRegions`, `prefs_main.xml#pref_show_downloaded_regions` |
| Map data version/date | present · `Framework.nativeGetDataVersion`, catalogue v=260928 |

### 4.2 Search (12 rows, ids search.*)
Category grid (23 curated groups: eat, food, transport, fuel, parking, shopping, hotel, tourism,
entertainment, nightlife, children, atm, rv, bank, secondhand, recycling, and more) · name search with
suggestions and highlight ranges · address search · search history · search-in-bookmarks (per list and global)
· viewport bias · popularity signal · open-now state · map language + transliteration · empty state with
download CTA. Evidence spine: `sdk/search/{SearchEngine,SearchResult,Popularity,SearchRecents,DisplayedCategories}.java`,
`search/SearchFragmentController.java`, `assets/categories.txt`, `strings#search_*`.

### 4.3 Routing (15 rows, ids routing.*)
Profile picker with **5 profiles** (Vehicle, Pedestrian, Bicycle, Transit, Ruler); start/destination/stops with
add/replace/remove/reorder; **stop-order optimization**; alternatives with ETA compare; **avoid** Toll /
Motorway / Ferry / Unpaved; missing-maps prompt + "download maps along route"; elevation profile + ascent/
descent; transit leg planning; saved route points; structured error dialogs; units preference.
Evidence spine: `sdk/Router.java`, `sdk/routing/{RoutingController,RoutingInfo,RoutingOptions}.java`,
`sdk/settings/RoadType.java`, `routing/RoutingPlanController.java`, `strings#routing_*`,
`strings#route_optimization`.

### 4.4 Navigation (18 rows, ids nav.*)
Turn-by-turn panel with current/next/next-next turn, distance-to-turn and distance-to-target, exit number,
street names + road shields, **lane guidance**, **speed limit**, **speed-camera alerts** (auto/always/never +
audible beep `res/raw/speed_cams_beep.m4a`), 51-language **voice guidance** with street-name announcement,
volume slider and test-voice, foreground service + rich notification (colorized, turn icon, stop action,
Android-Auto extender), reroute on deviation, auto-night during navigation, auto-zoom, perspective/3D,
completion %, road warnings (toll/ferry/dirty/stairs/gate/lift-gate), keep-screen-on and lock-screen guidance.
Evidence spine: `sdk/routing/RoutingInfo.java`, `routing/NavigationService.java`,
`sdk/sound/TtsPlayer.java`, `assets/sound-strings/`, `prefs_voice_instructions.xml`.

### 4.5 Rendering and map (12 rows, ids map.*)
Native renderer over Vulkan/GL surface; **6 styles** (Clear, Dark, VehicleClear, VehicleDark, OutdoorsClear,
OutdoorsDark); appearance modes Follow-system/Light/Dark/Scheduled (dawn-dusk via native sunrise/sunset);
3D buildings + perspective; **7 layer modes** (traffic, subway, isolines/terrain, outdoors, hiking, cycling,
satellite) with a layers bottom sheet; isolines expiry state; downloaded-region overlay; map language,
transliteration, label font size; attribution/copyright screen; POI symbols/fonts. Evidence spine:
`sdk/MapStyle.java`, `sdk/maplayer/Mode.java`, `maplayer/*`, assets drules/vulkan/fonts/symbols,
`prefs_main.xml`, `arrays.xml#map_appearance`.

### 4.6 Place page (12 rows, ids pp.*)
Draggable bottom sheet with preview/details/full modes; **47 detail layouts** (address, opening hours with
week schedule, phone, website, email, socials FB/IG/Twitter/VK/LINE, cuisine, operator, network, wifi,
wheelchair, level, capacity, drive-through, outdoor seating, self-service, ATM, entrance, ref, lat/lon);
Wikipedia article screen; personal notes (text/HTML WebView); **15 button types** with a MORE overflow bottom
sheet when exceeding pp_buttons_max; bookmark edit sheet (name/description/color/icon/list); track/elevation
panel; edit and add-place entries. Evidence: `widget/placepage/PlacePageController.java`,
`PlacePageButtons.java`, `sections/*`, `res/layout/place_page_*.xml`.

### 4.7 Bookmarks and tracks (14 rows, ids bm.*, trk.*)
Lists (nested), create/rename/delete/reorder, move items between lists, colors (predefined palette + full color
picker widget in OM) and per-item icons, visibility per list/track + show/hide all, sorting
(type/distance/time/name/custom), search, map-label placement (hide/right/bottom), notifications toggle,
import/export **KML/KMZ/KMB/GPX/GeoJSON**, share list file / single bookmark / track, track recording with
background service, live stats, elevation info, empty-track guard, share track. Evidence:
`sdk/bookmarks/data/{BookmarkManager,BookmarkCategory,Track,FileType,PredefinedColors,Icon}.java`,
`bookmarks/*`, `location/TrackRecordingService.java`, `res/layout/{elevation_profile*,track*}.xml`.

### 4.8 OSM editor (9 rows, ids osm.*)
Add place (category picker all/recent, name in multiple languages, address, contact fields), edit place,
add business, opening-hours editor (simple per-day + advanced OH string, validation), OSM login (OAuth2 browser
+ password), profile with changesets count, **WorkManager upload** of pending changes, report-problem notes,
editing restrictions (points only, not roads/buildings; blocked on stale map data), discard/rollback.
Evidence: `sdk/editor/{Editor,OpeningHours,OsmOAuth}.java`, `editor/*`, `background/OsmUploadWork.java`,
`assets/editor.config`.

### 4.9 Settings (8 rows, ids set.*)
One scrollable screen with groups: General (appearance, units, zoom buttons, 3D buildings, auto-download,
downloaded regions, font size, transliteration, storage, logging, mobile-data policy, power scheme, bookmark
label placement, keep-screen-on, lock-screen, map language, background tiles), Navigation (auto-night, 3D,
auto-zoom, voice instructions screen, driving options), Privacy (Play-Services location, search history),
Information (help/about). Evidence: `res/xml/prefs_main.xml`, `res/xml/prefs_voice_instructions.xml`,
`settings/*`, 71 `pref_*` string keys.

### 4.10 Android Auto (5 rows, ids aa.*)
androidx.car.app template service with NAVIGATION category and geo: navigate filter; 21 car screen classes (map,
navigation, place, search, on-map search, categories, download (first-launch/route/view), bookmarks, sorting,
settings, theme, driving options, help, free-drive, error, placeholder, permission flow); car surface
renderer; minCarApiLevel 5; host signature allowlist. Evidence: manifest:353, `car/**`,
`res/xml/automotive_app_desc.xml`, `arrays.xml#hosts_allowlist_sample`. **Caveat:** both analyzed APKs are
F-Droid builds; Google normally restricts Android Auto to Play-distributed apps, and CoMaps ships a setting
string saying exactly that. Android-Auto parity should be validated independently of these APKs.

### 4.11 Sharing, deep links, imports (8 rows, ids dl.*, share.*)
geo:/geo.offline:/ge0:/om/mapsme schemes; https hosts omaps.app, ge0.me, www.openstreetmap.org; geo.action /
geo.action.offline API-point links; NAVIGATE action incl. VOICE category; imports via VIEW + SEND/SEND_MULTIPLE
for KML/KMZ/GPX/GeoJSON/JSON and path patterns for .kmb/.gpx/.kml/.kmz/.geojson; share place (omaps link +
coordinates via native share data), share my location, share bookmark file/track, FileProvider. Evidence:
manifest:43-322, `util/SharingUtils.java`, `sdk/Framework.nativeGetShareData*`, `intent/*`,
`res/xml/file_paths.xml`.

### 4.12 App shell (7 rows, ids shell.*)
Splash to first-run download to map; rotating tips; runtime permission flow (foreground location only, **no
background location**); help/FAQ/copyright; Manage-space alias; back handling (app-level predictive back
disabled, DownloaderActivity enabled). Evidence: manifest:42-43, SplashActivity, MwmActivity, `help/*`,
`arrays.xml#app_tips`.

---

## 5. Deep dives

### 5.1 Offline map manager — the product's backbone

**Model.** countries.json (v=260928) is a tree of 1,322 nodes across 3 depths: 226 roots (countries), 697
regions, 399 sub-regions. Each node has id, optional g children, per-node s size in bytes and h content hash;
World = 64,801,701 B, WorldCoasts = 8,351,612 B. `DownloaderAdapter` navigates the tree (goDeeper/goUpwards,
breadcrumb, back callback), searches it (setSearchResultsMode), and renders rows with a status icon
(`DownloaderStatusIcon`) and per-row actions from a bottom sheet (getDownloadMenuItem/getUpdateMenuItem/
getCancelMenuItem/appendDeleteMenuItem).

**State machine (observed constants).** `CountryItem`: STATUS_UNKNOWN, DOWNLOADABLE, ENQUEUED, PROGRESS,
APPLYING, DONE, FAILED, UPDATABLE, PARTLY; categories AVAILABLE, DOWNLOADED, NEAR_ME; errors NO_INTERNET, OOM,
UNKNOWN. Fields include size, downloadedBytes, progress, enqueuedSize, childCount, totalChildCount,
topmostParentId — i.e. the UI is designed for both leaf and parent-level progress.

**Execution.** DownloaderService (foreground) drives MapManager.startDownload/startUpdate/retryDownload,
publishes progress/status/timeout callbacks, and DownloaderNotifier posts per-map notifications with
cancel/retry pending intents. Space checks are explicit (nativeHasSpaceToDownloadCountry/Amount,
nativeHasSpaceToUpdate), with a "not enough space, delete data" UX (strings downloader_no_space_*).
Downloads are resumable per file (DownloadResourcesLegacyActivity.nativeStartNextFileDownload,
nativeGetBytesToDownload), and nativeRestoreDownloadQueue restores the queue after process death.
Auto-download can be gated by network type (nativeIsDownloadOn3gEnabled), and pref_autodownload +
OnmapDownloader/CountrySuggestFragment implement the "you moved into an area with no map" prompting.

**Parity-relevant behaviours** (portable to a Flutter app even with online tiles): per-region rows with
size/downloaded/progress/status, a queue with cancel/retry, an update-all flow, space checks, mobile-data
policy, downloaded-area visualisation, and the "download the maps along your route" prompt (evidence:
`RoutingMapsDownloadFragment`, strings routing_download_maps_along).

### 5.2 Search

Two phases: **suggestions** (interactive, typed) and **results** (committed). API:
SearchEngine.searchInteractive() calls nativeRunInteractiveSearch; search()/searchMaps() calls
nativeRunSearchMaps; bookmarks use searchInBookmarks/nativeRunSearchInBookmarks (**two** bookmark search
flavours: current list / all lists — CoMaps exposes nativePrepareForSearchAll). Result model SearchResult:
name, description, lat/lon, highlightRanges[], descHighlightRanges[], type in {PURE_SUGGEST, SUGGEST, RESULT},
open-now in {YES,NO,UNKNOWN}, Popularity. The viewport is pushed to native on every camera change
(Framework.nativeSetSearchViewport) and nativePokeSearchInViewport re-runs search when the map moves.

**Vocabulary.** categories.txt is a large, hand-curated search dictionary: 20,862 non-comment entries, 23
@category_* groups shown in the search screen, per-language synonym lists, and a prefix-length rule (leading
digit = minimum typed characters before a synonym is suggested). Category matching is sub-category aware with
explicit exceptions (documented in-file, lines 15-35). DisplayedCategories.java pulls the group keys and checks
language support natively.

**History.** SearchRecents (native) stores recent items (nativeGetList/nativeAdd/nativeClear); UI is
SearchHistoryAdapter + SearchHistoryFragment; privacy toggle pref_search_history.

### 5.3 Routing

**Controller state machine.** RoutingController (singleton) holds State {NONE, PREPARE, NAVIGATION} (observed),
BuildState {NONE, BUILDING, BUILT, ERROR}, the point list, last result code, last missing maps, last router
type, saved-route state, and observer lists. Public operations reveal the planned UX: startPlanning,
addRoutePoint, replaceRoutePoint, addStop, replaceStop, removeStop, swapPoints, optimizeRoutePoints,
applyRemovingIntermediatePointsTransaction, build, rebuildLastRoute, startNavigation, cancelNavigation,
cancelPlanning, saveRoute, restoreRoute, updatePlan, plus pick-on-map flows (waitForPoiPick,
waitForPoiReplacement, commitStopPick, finalizeStopChange) — i.e. selecting a stop *on the map* is a
first-class mode, not a dialog.

**Result model.** RoutingInfo is the guidance contract (see 5.4). Router profiles are an enum with a
nativeGetBest distance heuristic and nativeGetLastUsed memory. RoutingOptions exposes avoid flags
(RoadType {Usual, Toll, Motorway, Ferry, Dirty}) and route optimization; changing any option while navigating
sets mPendingOptionsRebuild and rebuilds.

**Error/limits UX.** strings routing_requires_all_map ("download and update all maps from your location to
your destination"), routing_failed_cross_mwm_building (route must fit in a single region map),
routing_max_stops_reached, routing_not_enough_space; structured dialogs in routing/RoutingErrorDialogFragment
and routing/ResultCodesHelper.

### 5.4 Navigation

**Guidance contract.** RoutingInfo fields (exact, from decompiled class): carDirection, pedestrianDirection,
distToTurn, distToTarget, currentStreet, nextStreet, nextStreetRoadShields, nextNextStreet,
nextNextStreetRoadShields, exitNum, lanes[], speedLimitMps, speedCamLimitExceeded, shouldPlayWarningSignal,
completionPercent, totalTimeInSeconds. This is the minimum behaviour surface a Google-Maps-class navigation UI
must show to match Organic Maps.

**Runtime loop.** NavigationService (foreground, FOREGROUND_SERVICE_LOCATION) listens to location updates; on
each update it asks the core for the next spoken instruction (Framework.nativeGenerateNotifications with the
street-names pref) and hands the string to TtsPlayer.playTurnNotifications; it plays res/raw/speed_cams_beep.m4a
when RoutingInfo.shouldPlayWarningSignal(); it paints a notification with distance-to-turn title, next street,
and a turn-icon large bitmap (colorized on API 26+ except Xiaomi), with a "Stop navigation" action; it extends
the notification for Android Auto (setCarNotificationExtender) and stops itself when nativeIsRouteFinished.

**Voice.** Phrases are **generated in C++** from per-language templates in assets/sound-strings/<lang>/
localize.json (51 languages; e.g. make_a_right_turn, enter_the_roundabout, take_the_2_exit, in_300_meters,
route_recalculating, you_have_reached_the_destination, plus *_street variants that are NULL where street names
are unsupported). Playback uses Android system TTS, so a device needs a TTS engine and language pack; the app
ships an FAQ link and deep-links to speech settings. Speed-camera warnings have a legal notice in CoMaps
(prefs_speed_cameras_information) — a jurisdiction concern Navora should also respect.

**Camera.** nativeFollowRoute, nativeDisableFollowing, auto-zoom, perspective/3D, auto-night: all native
camera policy toggled by prefs; the Java side only hosts the map and the nav overlay.

### 5.5 Rendering and styles

- MapView is a custom View that hands its surface to native (Map.nativeAttachSurface, nativeSurfaceChanged,
  nativeUpdateEngineDpi), forwards touch/scale (nativeOnTouch, nativeOnScale, nativeOnScroll) and — importantly
  — a MapRenderingInitializationFinishedListener gates UI that must wait for the renderer.
- Styles: 6 enum values (Clear, Dark, VehicleClear, VehicleDark, OutdoorsClear, OutdoorsDark; enum value 2 is absent). Day/night is a separate concept (pref_map_appearance: follow-system / light / dark /
  light-from-dawn-till-dusk) using native sunrise/sunset times. MapStyle.mark() lets the app pre-announce a
  style before applying it (used to avoid flash).
- Layers: Mode {TRAFFIC, SUBWAY, ISOLINES, OUTDOORS, HIKING, CYCLING, SATELLITE}; each has a manager +
  Framework.nativeSet*LayerEnabled toggle and a bottom-sheet row (LayerBottomSheetItem, LayersAdapter,
  ToggleMapLayerFragment). Isolines have an explicit expiry state (EXPIREDDATA) — i.e. terrain data is dated
  and the UI can prompt to refresh.
- Satellite is **user-supplied background tiles** (pref_bg_tiles_*: URL with {z}/{x}/{y}, opacity, cache size,
  disclaimer), not a bundled provider — relevant to Navora's Esri surface decision.
- Assets: 3 compiled drules_*.bin style packs, Vulkan shaders, 17 fonts (incl. Arabic/Hebrew/Thai/Devanagari/
  Khmer/Padauk/emoji), 41 POI symbol sets, packed_polygons.bin, colour tables (colors.txt, transit_colors.txt,
  patterns.txt), ICU 78 data, PublicSuffixDatabase, Wikipedia CSS.
- Text rendering is native: Framework.nativeFormatDistance/Speed/Altitude, nativeGetDrawScale,
  nativeGetDayTimeType.

### 5.6 Bookmarks, tracks, GPX

- **Model**: BookmarkCategory (id, name, description, tags, visibility, color, last-sorting-type, access rules)
  contains Bookmark (title, type, icon, color, description, lat/lon, address/feature metadata) and Track
  (description, color, statistics, elevation info, elevation active point).
- **Operations** (native): create/delete/list categories, add/delete/move bookmarks and tracks, set visibility
  for all, set notifications, suggestions on last edited category/color, sorting types, "prepare for search",
  "prepare file for sharing", elevation listeners, show on map.
- **Import/export**: FileType {Kml, Kmz, Kmb, Gpx, GeoJson, Json}; import through the SplashActivity intent
  filters (5.9) and BookmarkManager.nativeLoadBookmarksFile; export/share through nativePrepareFileForSharing +
  SharingUtils.shareFile + FileProvider; explicit "Export all Bookmarks and Tracks" and "Import Bookmarks and
  Tracks" strings; OM adds an explicit export_file_geojson entry.
- **Track recording**: TrackRecorder natives (start/stop/save-with-name/stats listener/is-empty) +
  TrackRecordingService (foreground) + place-page recording panel + map status chip
  (res/layout/map_status_track_recording.xml), save prompt track_recording_alert_title ("Save into Bookmarks
  and Tracks?"), guard for empty tracks.
- **Elevation**: track statistics (nativeGetStatistics), elevation info, and an elevation profile view with an
  active point you can drag (nativeRouteSetElevationActivePoint, PlacePageTrackFragment,
  ElevationProfileViewRenderer, altitude_chart_panel.xml) — also used for routes.

### 5.7 Android Auto

- Declared as an androidx.car.app service with category NAVIGATION and a geo: NAVIGATE intent filter
  (manifest:353), minCarApiLevel 5, automotive_app_desc.xml declaring uses name="template", plus
  ACCESS_SURFACE/NAVIGATION_TEMPLATES permissions.
- AndroidAutoService extends CarAppServiceBase; onCreate sets CarType.AndroidAuto, initializes the SDK context
  if needed, creates the ANDROID_AUTO notification channel; onCreateSession switches DisplayManager to
  DisplayType.Car and returns AndroidAutoSession.
- 21 car screen classes cover the whole product: map, navigation, place, search, search-on-map, categories, downloads
  (first-launch/for-route/for-view), bookmarks + sorting, settings, theme, driving options, help, free-drive,
  error, map placeholder, and a permission flow (activity + notification + car API variants).
- Car rendering is a separate SurfaceCallback/SurfaceRenderer path in sdk/car/renderer; sensors and routing
  helpers are shared with the phone (CarSensorsManager, RoutingHelpers/RoutingUtils).
- **Gap for Navora:** Android Auto's Car App Library requires a real host to verify; no runtime check was
  possible here. Both APKs analyzed are F-Droid builds, and CoMaps explicitly documents the Play-distribution
  requirement (pref_aa_support_summary_no) — the parity plan should not assume OM-on-AA works from this APK.

### 5.8 Settings

Settings are **string-keyed preferences** (pref_* keys are string resources, so a key rename is a resource
change). prefs_main.xml is the whole surface (evidence quoted in 4.9). Notable behaviours beyond toggles:

- pref_map_locale opens a language picker built from assets/languages.txt (native formats labels).
- pref_storage opens StoragePathFragment (folder picker + permission + move confirmation).
- pref_tts_screen opens the dedicated voice screen; TTS settings are only available when a system TTS engine
  exists (pref_tts_no_system_tts).
- pref_power_management = 3 schemes (never / manual max / auto) — OM's answer to OEM background killing (with a
  dontkillmyapp.com link in assets).
- pref_enable_logging + pref_emulate_bad_external_storage (hidden debug flags).
- Hidden/legacy: pref_map_style_title ("Night Mode"), pref_about, pref_file_name ("OrganicMapsPrefs").

### 5.9 Sharing, deep links, imports

SplashActivity carries **15 intent filters** (manifest lines 43-322). Observed schemes/hosts/MIME:

| Kind | Values |
|---|---|
| Custom schemes (VIEW) | geo, geo.offline, ge0, om, mapsme, geo.action, geo.action.offline |
| Android actions | VIEW, NAVIGATE (incl. VOICE category), SEND, SEND_MULTIPLE |
| Web hosts | https omaps.app, https ge0.me, https www.openstreetmap.org paths / and /search |
| Import MIME | application/gpx(+xml), application/vnd.google-earth.kml+xml, ...kmz(+xml), application/geo+json, application/json, text/xml and application/xml (json variants) |
| Import paths | .kmz/.kml/.gpx/.kmb/.geojson (+ uppercase + nested-dot variants for content URIs) |

Parsing and route/search extraction happen in native: Framework.nativeParseAndSetApiUrl,
nativeGetParsedSearchRequest, nativeGetParsedRoutingData, nativeGetParsedCenterLatLon,
nativeGetParsedAppName, nativeGetParsedOAuth2Code, nativeGetParsedBackUrl. Sharing out:
SharingUtils.shareCurrentPlace() calls Framework.nativeGetShareData() (link + coordinates; native knows
omaps.app/placemarks/, omaps.app/get, osm.org/go/), shareLocation() uses nativeGetShareDataForMyPosition,
shareBookmarkFile/shareFile/shareTrack go through FileProvider.

### 5.10 Editor / OSM

Add place requires choosing a category from the **native creatable-type list**
(Editor.nativeGetAllCreatableFeatureTypes, filtered by nativeSearchCreatableFeatureTypes), then a form built
from assets/editor.config (32 fields; types, alt tags, localized names, ctype mapping). Opening hours have a
simple timetable editor and an advanced raw-OH editor with native validation
(OpeningHours.nativeIsTimetableStringValid). Auth is OAuth2 via browser (native parses the redirect code) or
username/password; OsmOAuth also exposes history/notes URLs and changeset count. Upload is a
network-constrained WorkManager job; local state supports rollback of unsaved edits (nativeRollbackMapObject)
and detection of already-uploaded objects (nativeIsMapObjectUploaded). Reporting a problem creates an OSM
**note** (nativeCreateStandaloneNote) — a lower-friction path than editing, worth mirroring in Navora even if
full editing is a non-goal.

---

## 6. Free-service dependency analysis (what works offline vs online)

Evidence sources: native URL sweep, Java https URL sweep, strings.xml URLs, network_security_config.xml, and the
manifest permissions (INTERNET, ACCESS_NETWORK_STATE only — no USE_BILLING, no AD_ID).

| Job | Offline? | Dependency (observed) |
|---|---|---|
| View the map, all layers/styles | **Yes** | local MWM data + drules + fonts |
| Search (name/address/category), routing, turn-by-turn guidance | **Yes** | local index/routing data |
| Voice guidance audio | **Yes** (device TTS) | Android system TTS engine + installed language pack; app ships phrase templates, not audio |
| Bookmarks/tracks, import/export, GPX/KML | **Yes** | local files |
| Map downloads and updates | **No** | https://meta.omaps.app/maps (catalog), https://cdn.organicmaps.app/ and cdn-nl1/cdn-uk1 mirrors; catalogue version + per-region hash |
| Wikipedia POI articles | **No** | Wikimedia (commons.m.wikimedia.org, article URL from native); wikipedia.css for styling |
| OSM editing: login, upload changes, notes, history | **No** | https://api.openstreetmap.org, web login pages |
| Donation/crowdfunding prompts | **No** | native products config (server-provided); nativeCanShowCrowdfundingPromo, nativeGetProductsConfiguration |
| Custom satellite/background tiles | **No** | user-supplied tile server URL with {z}/{x}/{y} |
| Share/deep-link parsing, geo URI generation | **Yes** | native |
| Traffic layer | **Unknown / no feed found** | toggle exists; no traffic API endpoint in the URL sweep — treat as map-data overlay, **do not claim live traffic** |
| Analytics / crash reporting / ads | **Absent** | no such packages in decompiled tree or manifest |

TLS behaviour (observation): network_security_config.xml ships custom root anchors (ISRG Root X1, GlobalSign R4,
GTS Root R1-R4) and *permits cleartext* for organicmaps.app / omaps.app domains; no cleartext URL was seen in
the binary. Native HTTP is used by the core (Java only handles callbacks), consistent with a mobile-friendly
curl/OpenSSL stack.

**Parity implication:** Organic Maps' "free" story is *offline-first with its own free CDN*, not a set of
third-party APIs. Navora's keyless online services (OpenFreeMap/OSRM/Valhalla/Photon) map cleanly onto the same
jobs except offline routing/search; keep the UI contracts but be explicit in the matrix that "offline map
download" in Navora is a cache/offline-pack story, not an MWM story.

---

## 7. CoMaps delta (2026.10.05-19) — what the active fork changed

CoMaps forked the Organic Maps codebase and ships app.comaps.fdroid with the **same app.organicmaps.**
namespace (478 Java classes vs OM's 495; 3,272 vs 3,329 total decompiled files).

### 7.1 Feature-level additions (present in CoMaps, absent in OM — bounded negatives)

| Added capability | Evidence |
|---|---|
| **Local Favorites backup** (folder via SAF, interval daily/weekly/off, history count, backup-now, restore, failure states) | comaps prefs_backup.xml; strings pref_backup_*; backup/{BackupUtils,LocalBackupManager,PeriodicBackupRunner}.java |
| **Place reviews (Mangrove)**: review list screen, rating stars, add-review deep link | widget/placepage/{ReviewListActivity,AddReviewController,ReviewListFragment,ReviewListAdapter}.java, sdk/bookmarks/data/Review.java, sdk/editor/ReviewEditor.java; strings place_reviews_title, reviews_by_mangrove, rating_stars_description, add_review |
| **Exported navigation-data provider** for third parties/car hosts (signature-level read permission) | manifest:324 + permission READ_NAVIGATION_DATA; provider/{NavigationContentProvider,NavigationContract}.java |
| **Per-app language chooser** | prefs_interface.xml change_app_locale; settings/AppLanguagesFragment.java; AppCompat AppLocalesMetadataHolderService in manifest |
| **Custom map download server URL** (advanced) | prefs_advanced.xml; strings download_resources_custom_url_* |
| **Speed-limit display toggle** | prefs_navigation.xml pref_speedlimit_title |
| **Automatic rerouting toggle** | prefs_navigation.xml pref_enable_auto_reroute_title + description string |
| **Walking/Cycling profile options** ("avoid paved roads", "avoid stairs") | settings/{WalkingOptionsFragment,CyclingOptionsFragment}.java; strings avoid_paved, avoid_steps |
| **EV charging socket editor** (type/count/power; CHAdeMO/NACS/Type1/Type2/Schuko) | strings charge_socket_*, editor_socket; assets/editor.config (+6 fields) |
| **Mark business as vacant** | strings editor_business_vacant_button, editor_mark_business_vacant_* |
| **Map-label font size control**, "alternative map languages" policy, left map button configuration, long-tap-fullscreen setting | prefs_map_appearance.xml pref_font_size, pref_alt_map_lang_handling; prefs_interface.xml pref_left_button_title, enable_long_tap_fullscreen; leftbutton/*.java |
| **Accessibility explore-by-touch over the map** | sdk/MapViewAccessibilityDelegate.java (extends ExploreByTouchHelper), strings accessibility_map_* |
| **Manual map update check** with EOL/error/available states | strings downloader_check_updates_* |
| **Expanded social links** (Bluesky, Fediverse/Mastodon, Pixelfed, Lemmy, Codeberg; Panoramax photo label) | strings bluesky, lemmy, pixelfed, codeberg, panoramax, error_enter_correct_bluesky_page, error_enter_correct_fediverse_page |
| **In-app bug report instructions with logs** | string dialog_report_error_with_logs |
| **Android Auto store-gate notice** | strings pref_aa_support_summary_no / _yes |

### 7.2 Feature-level removals (OM has, CoMaps does not)

| Removed capability | Evidence |
|---|---|
| Satellite/custom background-tile layer + settings | 0 pref_bg_tiles_* strings; no BgTilesSettingsFragment |
| Cycling / Hiking / Satellite layer toggles (only isolines/outdoors/traffic remain) | comaps sdk/maplayer/Mode.java = ISOLINES, OUTDOORS, SUBWAY, TRAFFIC; 3 vs 6 button_layer_* strings |
| Full bookmark/track color picker (grid/spectrum/sliders) | OM has widget/colorpicker/ (10 classes); CoMaps package absent |
| Donation/crowdfunding UI | CoMaps strings lack support_organic_maps, donate_description, already_donated, remind_me_later; OM has sdk/products/* + nativeCanShowCrowdfundingPromo |
| Wear OS navigation publishing hook | no wear/ or sdk/wear/ packages in CoMaps decompiled tree |
| Some place-page button types (replace-stop, track-recording save/delete) | PlacePageButtons ButtonType: CoMaps has 12 types, OM 15 |
| Downloaded-regions overlay, GeoJSON export, ascent/descent formats, max-stops string | bounded string negatives (show_downloaded_regions, export_file_geojson, route_ascent_descent_format_ltr, routing_max_stops_reached) |
| "Follow the system" appearance, one long settings screen, colour words, drag-to-reorder string | om/comaps-strings-diff.txt REMOVED section (170 keys) |

### 7.3 Structural and packaging delta (careful — not all are "features")

| Aspect | OM | CoMaps |
|---|---|---|
| Map style enum | MapStyle 6 values | MapAppearance Light/Dark only; style switching moved behind native prefs |
| Style assets | 3 x drules_{default,outdoors,vehicle}.bin | 10 x drules_proto_<style>_<theme>.bin incl. **public-transport** style and separate outdoor variants |
| Map catalogue | countries.json (v260928) | countries.txt (same JSON content, v261004) + countries_meta.txt |
| ICU | icudt78l.dat | icudt75l.dat (older) |
| Search dict extras | categories_cuisines.txt, categories_brands.txt | absent; instead mapcss-mapping.csv, subtypes.csv |
| Misc assets | PublicSuffixDatabase.list, wikipedia.css | absent |
| Taxonomy | classificator 1,566 lines / editor.config 1,525 lines (32 fields) | 1,695 / 1,670 (38 fields) |
| Settings architecture | one prefs_main.xml | 10 prefs_*.xml sub-screens with icons |
| Car integration | AndroidAutoService + sdk/car/* | CarAppService + car/{renderer,screens/base}/* (legacy surface renderer included) |
| JNI exports | 442 (Framework 125, BookmarkCategory split out) | 435 (bookmarks consolidated into BookmarkManager; older nativeEncode2Ge0Url retained) |
| Permissions | includes FOREGROUND_SERVICE_MEDIA_PLAYBACK | omits it |
| Map data version | v260928 (2026-09-28) | v261004 (2026-10-04) |

> **Interpretation (inference, medium):** CoMaps is a fork of the Organic Maps *codebase* maintained on a
> different core/data-generation cadence (older ICU and style/countries packaging, different JNI layout) while
> *its app layer* gained community-driven features OM does not ship. Therefore the CoMaps delta is more useful
> as "features OM users asked for and the fork delivered" than as "features OM is about to ship".

---

## 8. What is portable to a Flutter app (observations, not decisions)

No architecture decisions are made here (that is 03-parity-matrix.md); these are the observations that should
drive them.

### 8.1 Portable as data/UX contracts (no engine needed)

1. **Downloadable-region list model** — per-region {id, name, size, downloadedBytes, progress, status in
   {available, queued, downloading, applying, done, failed, updatable}}, parent rows aggregate children,
   actions = download/update/cancel/retry/delete. Straightforward in Flutter with a MapLibre online source or
   an offline-pack manager; the *behaviour* (progress, cancel, update-all, space checks) is the value.
2. **Guidance model** — mirror RoutingInfo: {turnType, distanceToTurn, nextStreet, nextTurnType,
   nextNextStreetOrNull, exitNumber, lanes[], speedLimit, completionPercent, remainingTime}. This is the exact
   information budget OM shows; a Google-Maps-class UI needs the "next + next-next + lane + speed" quartet.
3. **Place-page information hierarchy** — 47 detail-page layouts show what OM considers canonical POI detail: address,
   opening hours (with week schedule + open/close now), phone, website, social, cuisine, operator, network,
   wifi, wheelchair, level, capacity, drive-through, outdoor seating, self-service, ATM, ref; plus Wikipedia +
   personal notes + track/elevation panel. Grouped sections with a MORE overflow when > N buttons
   (pp_buttons_max) is a good pattern for small screens.
4. **Place-page action set** (15 types) — the ordering/priority is observable: bookmark save, route from/to,
   share, edit/add, more. Flutter can implement the same set against online routing/POI sources.
5. **Search vocabulary** — categories.txt (23 curated groups + per-language synonyms + prefix-length rules) is
   a ready-made taxonomy that could be *data* for a Flutter search UI (licence: part of the Apache-2.0 project;
   OSM data itself ODbL — check before copying files verbatim).
6. **Settings policy knobs** — the settings list is effectively a product spec: appearance mode (incl.
   dawn-dusk), units, zoom buttons, 3D buildings, auto-download, downloaded-region overlay, font size,
   transliteration, storage path, mobile-data policy, power scheme, bookmark label placement, keep-screen-on,
   lock-screen, map language, voice (enable/street names/language/volume/test), speed-camera mode, privacy
   (Play-Services location, search history).
7. **Route-planning UX details** — alternatives as first-class, "download maps along route" prompt, "route must
   fit one region" explainer, max-stops warning, elevation profile with draggable active point, optimize-stops
   toggle, avoid types (toll/motorway/ferry/unpaved), pick-stop-on-map mode.
8. **Deep-link/file-ingest contract** — geo/ge0/omaps schemes, OSM URLs, VIEW+SEND for KML/KMZ/GPX/GeoJSON/KMB.
   A Flutter app can accept the same intents via a plugin and route them to the same parsers.
9. **TTS phrase model** — per-language phrase templates with *_street variants indicates where street names are
   supported; for Flutter, flutter_tts can speak localized templates and fall back gracefully.
10. **Offline honesty** — OM's empty states ("download the region where you are searching") and "no internet
    needed after download" wording is a model for Navora's degraded-mode copy.

### 8.2 Not portable / requires replacement or an intentional delta

- **Offline vector engine (renderer + search index + routing engine)** — C++ only; a Flutter app would need FFI
  bindings to a different engine or online services. Likely intentional delta per charter 4.
- **MWM data pipeline / map downloader / server** — Navora uses online vector tiles; the equivalent work is a
  cache/offline-pack design, not an MWM downloader.
- **Android Auto Car App Library integration** — needs a native (Kotlin/Java) car app or a plugin; Flutter
  cannot render Car App templates directly. Navora already has an Auto face (per charter) — treat parity as
  "same guidance quality in car", verified on a real host.
- **OSM editor as shipped** — full editor is a non-goal per charter; the portable part is the *report-a-problem
  OSM note* flow and the field schema, not the editor.
- **Wear publishing** — dead hook in OM; ignore.
- **Native TTS phrase generation** — replace with app-side templates; the 51-language JSON is a good starting
  catalogue (licence check).

### 8.3 Flutter-specific gotchas observed in OM that translate directly

- **Foreground service + notification while navigating** (with turn icon + stop action) is essential for
  reliability; Flutter needs a foreground-service plugin and POST_NOTIFICATIONS handling.
- **No background location**: OM uses FOREGROUND_SERVICE_LOCATION during navigation only. Navora convoys may
  need background location — a different (harder) permission posture; call it out in the matrix.
- **Power-management scheme** (3 modes) exists because OEMs kill background work; Flutter equivalents
  (battery-optimization exemptions, foreground service types) should be planned.
- **Bottom sheets + custom map view**: OM's place page is a BottomSheetBehavior with peek-height animation;
  Flutter's DraggableScrollableSheet maps closely.
- **Large-font and RTL support**: OM sets supportsRtl, ships 61 locales, a localeConfig, per-app language on
  Android 13+, and a large-font setting — a11y/text-scaling parity is cheap and visible.
- **Accessibility**: OM relies on content descriptions + native map widgets; CoMaps added explore-by-touch over
  the map canvas — that is the missing piece for a map screen and should be in scope for Navora.

---

## 9. Evidence ledger summary, separations and bounds

**Observations (direct artifact)** — identity table in 1; component/permission/deep-link inventory in 2.1/5.9;
C++/Java boundary in 2.2 (442 JNI exports, ~400 Java native decls); settings surface in 5.8; guidance model in
5.4; download state constants in 5.1; asset taxonomy in 5.5/2.4; CoMaps additions/removals in 7
(string/asset/class existence); absence of widgets/telemetry/Wear UI (bounded negative searches).

**Inferences (reasoned, labelled)** — p2p_* strings mean point-to-point routing, not P2P networking; traffic
layer has no live feed (absence of any traffic endpoint in the URL sweep); CoMaps layer removal means its UI
shows fewer layer toggles (Mode enum + strings, not UI code read); CoMaps core is on an older data-generation
cadence (ICU 75 vs 78, older style/countries packaging, different JNI layout); route alternates are produced by
native BuildRoute (not enumerated); OM's sdk/products donation prompt is server-configured.

**Unknowns (bounded)**

- Native algorithm behaviour: the shared library is stripped; garlic's ELF analyser failed to load on this host
  ("ELF analysis failed", rosemary embedded-library error), so only nm -D, readelf and strings were used. No
  pseudocode of native code was produced.
- Runtime behaviour of any kind (screen counts, animation, permission prompts, Android Auto on a real head unit,
  TTS quality) — out of scope, no device.
- Voice search handler: voice_search string exists, but no SpeechRecognizer usage was found under
  app/organicmaps/** (bounded negative) — unproven.
- CoMaps backup restore, review submission, NavigationContentProvider URI contract: class/presence only.
- Traffic data provenance; whether the traffic layer draws anything on real data.
- Exact fragment composition of MwmActivity panels (programmatic; layout inventory is a lower bound).
- Play-Store vs F-Droid differences (billing, Android Auto availability) — not analyzed; both analyzed APKs are
  F-Droid.

**Reproduce:** see [.rea/work/om/commands.log](../../.rea/work/om/commands.log) (exact commands) and the helper
scripts in [.rea/work/om/tools/](../../.rea/work/om/tools/) (extract.py, strings_group.py, strings_diff.py,
cg_query.py). The garlic call-graph CSVs in .rea/work/om/garlic/cg/ remain an unexhausted evidence source
(DuckDB queries for entry points/caller trees are available via cg_query.py).

---

## Appendix A — capability id index (144 rows in feature-inventory.json)

| Area | Count | Id prefixes |
|---|---|---|
| offline-maps | 14 | offline.* |
| search | 12 | search.* |
| routing | 15 | routing.* |
| navigation | 18 | nav.* |
| rendering | 12 | map.* |
| place-page | 12 | pp.* |
| bookmarks-tracks | 14 | bm.*, trk.* |
| editor-osm | 9 | osm.* |
| settings | 8 | set.* |
| android-auto | 5 | aa.* |
| sharing-intents | 8 | dl.*, share.* |
| app-shell | 7 | shell.* |
| data-formats | 10 | data.*, net.*, no.* |

## Appendix B — strongest single artefacts to re-check a claim

| Claim | Artefact |
|---|---|
| "Whole product is a C++ core + thin Java shell" | .rea/work/om/jni-exports.txt (442 symbols) + .rea/work/om/framework-natives.txt |
| "5 routing profiles / 6 styles / 7 layers / 5 avoid types" | sdk/Router.java, sdk/MapStyle.java, sdk/maplayer/Mode.java, sdk/settings/RoadType.java |
| "Guidance shows turn + next + next-next + lanes + speed limit + completion" | sdk/routing/RoutingInfo.java |
| "Download states and catalogue sizes" | sdk/downloader/CountryItem.java + assets/countries.json (1322 nodes) |
| "Settings surface" | apktool/res/xml/prefs_main.xml + prefs_voice_instructions.xml |
| "Deep links and import formats" | apktool/AndroidManifest.xml lines 43-322 |
| "Voice guidance is templated in 51 languages" | assets/sound-strings/ + res/xml/prefs_voice_instructions.xml |
| "Android Auto coverage" | apktool/AndroidManifest.xml:353 + car/screens/** |
| "CoMaps adds backup/reviews/provider" | comaps manifest + backup/**, widget/placepage/Review*.java, provider/** |
| "CoMaps removes satellite/tiles layer" | comaps strings (0 pref_bg_tiles_*) + sdk/maplayer/Mode.java |
