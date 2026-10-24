import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:navora/features/home/places/place_poi.dart';

/// Authored taxonomy icon name → Material icon (POI-004 parity).
///
/// Pins are drawn from the Material icon font as runtime MapLibre images, so
/// no sprite assets are added. Unknown names fall back to [Icons.place].
const Map<String, IconData> poiCategoryIcons = {
  'place': Icons.place,
  'restaurant': Icons.restaurant,
  'fastfood': Icons.fastfood,
  'restaurant_menu': Icons.restaurant_menu,
  'local_bar': Icons.local_bar,
  'local_cafe': Icons.local_cafe,
  'local_grocery_store': Icons.local_grocery_store,
  'storefront': Icons.storefront,
  'bakery_dining': Icons.bakery_dining,
  'directions_bus': Icons.directions_bus,
  'train': Icons.train,
  'local_taxi': Icons.local_taxi,
  'flight': Icons.flight,
  'local_gas_station': Icons.local_gas_station,
  'local_parking': Icons.local_parking,
  'shopping_bag': Icons.shopping_bag,
  'local_mall': Icons.local_mall,
  'checkroom': Icons.checkroom,
  'devices': Icons.devices,
  'hotel': Icons.hotel,
  'holiday_village': Icons.holiday_village,
  'bed': Icons.bed,
  'attractions': Icons.attractions,
  'museum': Icons.museum,
  'visibility': Icons.visibility,
  'palette': Icons.palette,
  'atm': Icons.atm,
  'account_balance': Icons.account_balance,
  'local_hospital': Icons.local_hospital,
  'medical_services': Icons.medical_services,
  'local_pharmacy': Icons.local_pharmacy,
  'ev_station': Icons.ev_station,
  'local_police': Icons.local_police,
  'local_fire_department': Icons.local_fire_department,
  'local_post_office': Icons.local_post_office,
  'car_repair': Icons.car_repair,
  'local_laundry_service': Icons.local_laundry_service,
  'park': Icons.park,
  'child_care': Icons.child_care,
  'church': Icons.church,
  'wc': Icons.wc,
  'water_drop': Icons.water_drop,
  'handyman': Icons.handyman,
  'school': Icons.school,
  'local_convenience_store': Icons.local_convenience_store,
};

/// Neutral tint when neither the taxonomy nor the kind supplies one.
const poiFallbackColor = '#5F6368';

/// Resolves a taxonomy icon name; never null so pin rendering can't fail.
IconData categoryIconData(String name) =>
    poiCategoryIcons[name] ?? Icons.place;

/// Material icon name for a POI pin: taxonomy icon when present, else a
/// per-kind mapping for raw Overpass results.
String poiIconName(PlacePoi poi) {
  final icon = poi.icon;
  if (icon != null && poiCategoryIcons.containsKey(icon)) return icon;
  return poiKindIcons[poi.kind] ?? 'place';
}

/// Pin tint for a POI: taxonomy colour when present, else per-kind, else
/// the neutral fallback. Always a valid `#RRGGBB` string.
String poiColorHex(PlacePoi poi) {
  final color = poi.color;
  if (color != null && _hexPattern.hasMatch(color)) return color;
  return poiKindColors[poi.kind] ?? poiFallbackColor;
}

/// Per-kind icon for unnamed Overpass POIs (display labels from
/// `poiKindFromTags`).
const Map<String, String> poiKindIcons = {
  'Restaurant': 'restaurant',
  'Cafe': 'local_cafe',
  'Fast food': 'fastfood',
  'Fuel': 'local_gas_station',
  'Hospital': 'local_hospital',
  'Pharmacy': 'local_pharmacy',
  'ATM': 'atm',
  'Bank': 'account_balance',
  'School': 'school',
  'Worship': 'church',
  'Hotel': 'hotel',
  'Guest house': 'holiday_village',
  'Attraction': 'attractions',
  'Museum': 'museum',
  'Shop': 'shopping_bag',
  'Bakery': 'bakery_dining',
  'Supermarket': 'local_grocery_store',
  'Clothes': 'checkroom',
  'Place': 'place',
};

/// Per-kind tint paired with [poiKindIcons].
const Map<String, String> poiKindColors = {
  'Restaurant': '#E53935',
  'Cafe': '#E53935',
  'Fast food': '#E53935',
  'Fuel': '#F4511E',
  'Hospital': '#D81B60',
  'Pharmacy': '#00ACC1',
  'ATM': '#F9A825',
  'Bank': '#6D4C41',
  'School': '#1E88E5',
  'Worship': '#5E35B1',
  'Hotel': '#3949AB',
  'Guest house': '#3949AB',
  'Attraction': '#00897B',
  'Museum': '#00897B',
  'Shop': '#8E24AA',
  'Bakery': '#43A047',
  'Supermarket': '#43A047',
  'Clothes': '#8E24AA',
};

final _hexPattern = RegExp(r'^#[0-9A-Fa-f]{6}$');

/// Stable runtime-image name per icon + colour (a style reload wipes the
/// installed images; the name lets `ConvoyMap` re-add them idempotently).
String poiIconImageName(String iconName, String colorHex) =>
    'navora-poi-$iconName-${colorHex.replaceFirst('#', '').toLowerCase()}';

/// Renders a coloured circular POI badge with a white Material glyph.
///
/// Pure pixels (no map I/O). Colour is baked into the image because
/// MapLibre runtime images are not SDF-tinted here.
Future<Uint8List> poiIconPng({
  required String iconName,
  required String colorHex,
  int size = 56,
}) async {
  final color = _parseColor(colorHex);
  final icon = categoryIconData(iconName);
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  final w = size.toDouble();
  final center = ui.Offset(w / 2, w / 2);
  final radius = w * 0.48;
  // White ring for contrast on both light and dark basemaps.
  canvas.drawCircle(
    center,
    radius,
    ui.Paint()..color = const ui.Color(0xFFFFFFFF),
  );
  canvas.drawCircle(
    center,
    radius * 0.84,
    ui.Paint()..color = color,
  );
  final painter = TextPainter(
    textDirection: TextDirection.ltr,
    text: TextSpan(
      text: String.fromCharCode(icon.codePoint),
      style: TextStyle(
        fontSize: w * 0.52,
        fontFamily: icon.fontFamily,
        package: icon.fontPackage,
        color: const ui.Color(0xFFFFFFFF),
      ),
    ),
  )..layout();
  painter.paint(
    canvas,
    ui.Offset(center.dx - painter.width / 2, center.dy - painter.height / 2),
  );
  final image = await recorder.endRecording().toImage(size, size);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return bytes!.buffer.asUint8List();
}

ui.Color _parseColor(String hex) {
  final raw = hex.startsWith('#') ? hex.substring(1) : hex;
  final value = int.tryParse(raw, radix: 16);
  if (raw.length != 6 || value == null) {
    return const ui.Color(0xFF5F6368);
  }
  return ui.Color(0xFF000000 | value);
}
