import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navora/app.dart';
import 'package:navora/features/home/map/map_tiles.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/home/widgets/convoy_map.dart';
import 'package:navora/features/home/widgets/offline_banner.dart';

void main() {
  test('networkStatusFromConnectivity is honest about none/empty', () {
    expect(
      networkStatusFromConnectivity(const [ConnectivityResult.none]),
      NetworkStatus.offline,
    );
    expect(networkStatusFromConnectivity(const []), NetworkStatus.offline);
    expect(
      networkStatusFromConnectivity(const [ConnectivityResult.wifi]),
      NetworkStatus.online,
    );
    expect(
      networkStatusFromConnectivity(
        const [ConnectivityResult.none, ConnectivityResult.mobile],
      ),
      NetworkStatus.online,
    );
  });

  Future<StreamController<NetworkStatus>> pumpBanner(
    WidgetTester t, {
    VoidCallback? onRetry,
  }) async {
    final controller = StreamController<NetworkStatus>.broadcast();
    addTearDown(controller.close);
    final container = ProviderContainer(
      overrides: [
        networkStatusProvider.overrideWith((ref) => controller.stream),
      ],
    );
    addTearDown(container.dispose);
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(body: OfflineBanner(onRetry: onRetry)),
        ),
      ),
    );
    return controller;
  }

  testWidgets('offline shows the banner with a 48dp Retry and live-region '
      'Semantics', (t) async {
    var retries = 0;
    final controller = await pumpBanner(t, onRetry: () => retries++);
    controller.add(NetworkStatus.offline);
    await t.pumpAndSettle();

    expect(find.text(offlineBannerMessage), findsOneWidget);
    expect(find.text('Offline'), findsNothing); // exact honest copy only

    final live = t.getSemantics(find.bySemanticsLabel(offlineBannerMessage));
    expect(live.flagsCollection.isLiveRegion, isTrue);

    final retry = find.bySemanticsLabel('Retry');
    expect(retry, findsOneWidget);
    final size = t.getSize(retry);
    expect(size.width, greaterThanOrEqualTo(48));
    expect(size.height, greaterThanOrEqualTo(48));

    await t.tap(find.byKey(const Key('offline-retry')));
    await t.pump();
    expect(retries, 1);
  });

  testWidgets('reconnect hides the banner, repeated offline events do not '
      'stack banners', (t) async {
    final controller = await pumpBanner(t);
    controller.add(NetworkStatus.offline);
    await t.pumpAndSettle();
    expect(find.byType(OfflineBanner), findsOneWidget);
    expect(find.text(offlineBannerMessage), findsOneWidget);

    // A second offline event must not add another banner.
    controller.add(NetworkStatus.offline);
    await t.pumpAndSettle();
    expect(find.text(offlineBannerMessage), findsOneWidget);

    controller.add(NetworkStatus.online);
    await t.pumpAndSettle();
    expect(find.text(offlineBannerMessage), findsNothing);
    expect(find.byKey(const Key('offline-retry')), findsNothing);
  });

  testWidgets('the map shell keeps the map canvas while offline (no blank '
      'screen, no style reload)', (t) async {
    final controller = StreamController<NetworkStatus>.broadcast();
    addTearDown(controller.close);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          mapNativeProvider.overrideWith((ref) => false),
          networkStatusProvider.overrideWith((ref) => controller.stream),
        ],
        child: const NavoraApp(),
      ),
    );
    await t.pump();
    final container = ProviderScope.containerOf(
      t.element(find.byType(ConvoyMap)),
    );
    expect(container.read(mapStyleProvider), MapStyle.standard);
    expect(find.byType(ConvoyMap), findsOneWidget);

    controller.add(NetworkStatus.offline);
    await t.pumpAndSettle();

    // Offline is honest but not destructive: the map canvas stays.
    expect(find.byType(ConvoyMap), findsOneWidget);
    expect(find.text(offlineBannerMessage), findsOneWidget);
    expect(
      find.textContaining('© OpenStreetMap'),
      findsOneWidget,
    );
    // Connectivity transitions never reload the base-map style (guard 7).
    expect(container.read(mapStyleProvider), MapStyle.standard);

    controller.add(NetworkStatus.online);
    await t.pumpAndSettle();
    expect(find.text(offlineBannerMessage), findsNothing);
    expect(find.byType(ConvoyMap), findsOneWidget);
    expect(container.read(mapStyleProvider), MapStyle.standard);

    // Flush attribution popup timers so teardown is clean.
    await t.pump(const Duration(seconds: 6));
  });
}
