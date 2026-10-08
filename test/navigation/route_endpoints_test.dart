import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/features/navigation/route_providers.dart';

/// Captures the [WidgetRef] of a [Consumer] mounted on [container].
Future<WidgetRef> _widgetRef(WidgetTester t, ProviderContainer c) async {
  WidgetRef? captured;
  await t.pumpWidget(
    UncontrolledProviderScope(
      container: c,
      child: Consumer(
        builder: (context, ref, _) {
          captured = ref;
          return const SizedBox();
        },
      ),
    ),
  );
  return captured!;
}

void main() {
  testWidgets('setRouteEndpoints resets selection and clears notice',
      (t) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final ref = await _widgetRef(t, container);
    ref.read(selectedRouteIndexProvider.notifier).state = 2;
    ref.read(routeNoticeProvider.notifier).state = 'Arrived ✓';
    setRouteEndpoints(
      ref,
      const LatLng(18.65, 73.94),
      const LatLng(18.52, 73.85),
    );
    expect(container.read(selectedRouteIndexProvider), 0);
    expect(container.read(routeNoticeProvider), isNull);
  });

  testWidgets('clearRoute exits navigation and clears endpoints', (t) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final ref = await _widgetRef(t, container);
    ref.read(navigatingProvider.notifier).state = true;
    ref
      ..read(routeOriginProvider.notifier).state =
          const LatLng(18.65, 73.94)
      ..read(routeDestinationProvider.notifier).state =
          const LatLng(18.52, 73.85);
    clearRoute(ref);
    expect(container.read(navigatingProvider), isFalse);
    expect(container.read(routeOriginProvider), isNull);
    expect(container.read(routeDestinationProvider), isNull);
  });
}
