import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _read(String path) => File(path).readAsStringSync();

void main() {
  test('map shell feeds the SAME throttled fix pipeline into the recorder — '
      'never a second geolocator listener (audit §6.13)', () {
    final source = _read('lib/features/home/map_shell.dart');
    expect(source, contains('recordPosition'));
    expect(source, contains('myPositionProvider'));
    expect(source, isNot(contains('getPositionStream')));
    expect(source, isNot(contains('Geolocator.getPositionStream')));
  });

  test('convoy map draws ONE track line and rebuilds it after a style load '
      '(audit §6.6 / §6.7)', () {
    final source = _read('lib/features/home/widgets/convoy_map.dart');
    expect(source, contains('trackOverlayProvider'));
    expect(source, contains('_syncTrackLine'));
    // One polyline handle, never one annotation per point.
    expect(
      RegExp(r'_trackLine = await c\.addLine').allMatches(source),
      hasLength(1),
    );
    // The handle is invalidated on style load AND on the style-switch reset,
    // so the next sync repaints the line on the new style.
    expect(
      RegExp(r'_trackLine = null;').allMatches(source).length,
      greaterThanOrEqualTo(2),
    );
  });

  test('the guidance exit choke point never stops track recording '
      '(audit §6.9)', () {
    final routes = _read('lib/features/navigation/route_providers.dart');
    expect(routes, contains('void exitNavigationFrom'));
    expect(routes, isNot(contains('trackRecorder')));
    expect(routes, isNot(contains('track_providers')));
  });

  test('the trip sheet surfaces trip memory for the active trip', () {
    final sheet = _read('lib/features/home/widgets/trip_vibe_sheet.dart');
    expect(sheet, contains('Trip memory'));
    expect(sheet, contains('tracksForTrip'));
  });
}
