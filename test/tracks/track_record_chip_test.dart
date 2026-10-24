import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:navora/features/tracks/providers/track_providers.dart';
import 'package:navora/features/tracks/ui/track_record_chip.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('chip starts, stops and persists the track, then shows the '
      'polyline', (t) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(body: Stack(children: [TrackRecordChip()])),
        ),
      ),
    );

    expect(find.bySemanticsLabel('Start track recording'), findsOneWidget);
    await t.tap(find.bySemanticsLabel('Start track recording'));
    await t.pumpAndSettle();
    expect(container.read(trackRecorderProvider).isRecording, isTrue);

    // The same callback MapShell feeds from the existing GPS pipeline.
    final recorder = container.read(trackRecorderProvider);
    recorder.recordPosition(lat: 18.6500, lng: 73.9400, speedMps: 6);
    recorder.recordPosition(lat: 18.6600, lng: 73.9500, speedMps: 9);
    await t.pumpAndSettle();

    expect(find.bySemanticsLabel('Stop track recording'), findsOneWidget);
    await t.tap(find.bySemanticsLabel('Stop track recording'));
    await t.pumpAndSettle();

    expect(recorder.isRecording, isFalse);
    final stored = await container.read(trackStoreProvider).load();
    expect(stored, hasLength(1));
    expect(stored.single.stats.distanceM, greaterThan(1000));
    expect(container.read(trackOverlayProvider), hasLength(2));
    expect(find.textContaining('Track saved'), findsOneWidget);
  });

  testWidgets('stopping a too-short recording discards it honestly', (t) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(body: Stack(children: [TrackRecordChip()])),
        ),
      ),
    );
    await t.tap(find.bySemanticsLabel('Start track recording'));
    await t.pumpAndSettle();
    await t.tap(find.bySemanticsLabel('Stop track recording'));
    await t.pumpAndSettle();

    expect(find.textContaining('Too short'), findsOneWidget);
    expect(await container.read(trackStoreProvider).load(), isEmpty);
  });
}
