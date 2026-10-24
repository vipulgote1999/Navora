/// Keyless vector map styles for the maps-home view.
///
/// No API keys, no HTTP logic — just style URLs + attribution consumed by
/// the MapLibre canvas in `ConvoyMap`. OpenFreeMap exposes four keyless looks:
/// liberty (standard), bright (Organic Maps Clear-like), positron (light) and
/// dark. Satellite is the liberty vector base with an Esri World Imagery
/// raster overlay added at runtime (hybrid look, still keyless).
///
/// Enum order IS the in-map style cycler order (map_shell advances by index),
/// so new styles are reachable without a second picker surface.
enum MapStyle { standard, bright, positron, dark, satellite }

/// MapLibre style documents keyed by [MapStyle].
const Map<MapStyle, String> mapStyleUrls = {
  MapStyle.standard: 'https://tiles.openfreemap.org/styles/liberty',
  MapStyle.bright: 'https://tiles.openfreemap.org/styles/bright',
  MapStyle.positron: 'https://tiles.openfreemap.org/styles/positron',
  MapStyle.dark: 'https://tiles.openfreemap.org/styles/dark',
  // Base for satellite; the Esri overlay is added in ConvoyMap.
  MapStyle.satellite: 'https://tiles.openfreemap.org/styles/liberty',
};

/// Human style names for the settings row and accessibility labels.
const Map<MapStyle, String> mapStyleDisplayNames = {
  MapStyle.standard: 'Liberty',
  MapStyle.bright: 'Bright',
  MapStyle.positron: 'Positron',
  MapStyle.dark: 'Dark',
  MapStyle.satellite: 'Satellite',
};

/// Esri World Imagery raster tiles overlaid for [MapStyle.satellite].
///
/// Non-commercial use only; keep behind the style switcher, never default.
const String esriRasterTemplate =
    'https://server.arcgisonline.com/ArcGIS/rest/services/'
    'World_Imagery/MapServer/tile/{z}/{y}/{x}';

/// Attribution shown on the map (OpenFreeMap requires OSM credit).
const String mapAttribution =
    '© OpenStreetMap contributors · © OpenMapTiles · OpenFreeMap';

/// Style document URL for [style].
String mapStyleUrl(MapStyle style) => mapStyleUrls[style]!;

/// Persisted style id for [style] (settings + legacy prefs use names).
String mapStyleIdFor(MapStyle style) => style.name;

/// Parses a persisted style id, falling back to [MapStyle.standard]
/// (liberty) for missing/unknown values — a corrupt preference must never
/// leave the map without a style.
MapStyle mapStyleForId(String? id) {
  if (id == null) return MapStyle.standard;
  return MapStyle.values.asNameMap()[id.trim()] ?? MapStyle.standard;
}

/// Human style name for UI (never null).
String mapStyleDisplayName(MapStyle style) =>
    mapStyleDisplayNames[style] ?? style.name;

/// Expands [esriRasterTemplate] for tile coordinates (`z`, `x`, `y`).
///
/// Esri uses `z/y/x` order. Kept beside the style map so the satellite
/// overlay template stays tested without a native map view.
String esriTileUrl(int z, int x, int y) => esriRasterTemplate
    .replaceAll('{z}', '$z')
    .replaceAll('{x}', '$x')
    .replaceAll('{y}', '$y');
