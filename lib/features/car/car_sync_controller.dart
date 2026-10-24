import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/navigation/route_models.dart';
import 'package:navora/features/navigation/route_progress.dart';
import 'package:navora/features/navigation/route_providers.dart';
import 'package:navora/features/trips/providers/trip_providers.dart';
import 'package:navora/shared/services/telemetry.dart';

import 'car_channel.dart';
import 'car_navigation_snapshot.dart';

/// Mirrors the phone's live guidance state into the native Android Auto face.
///
/// Dart is the brain: this controller only *reads* [navigatingProvider],
/// [routesProvider] and [myPositionProvider] (audit §6.3 - it must never set
/// navigation) and pushes a validated [CarNavigationSnapshot] through
/// [CarChannel]. It also owns the navigation foreground service lifecycle
/// (started with the first push, stopped on exit) and mirrors the trip list.
///
/// Cadence: at most one push per [minInterval] (>= 2 s) AND only when the fix
/// moved at least [minMoveM] metres or the current step changed. This keeps
/// the head unit live without streaming un-throttled fixes (audit §6.13 - the
/// controller subscribes to the existing providers, it never starts a second
/// position listener).
///
/// Every platform failure is swallowed and telemetry-counted: a broken or
/// absent car host can never break phone navigation.
class CarSyncController {
  CarSyncController({
    CarChannel? channel,
    DateTime Function()? clock,
    this.minInterval = const Duration(seconds: 2),
    this.minMoveM = 20,
  })  : _channel = channel ?? CarChannel(),
        _clock = clock ?? DateTime.now;

  final CarChannel _channel;
  final DateTime Function() _clock;
  final Duration minInterval;
  final double minMoveM;

  ProviderContainer? _container;
  final List<ProviderSubscription<dynamic>> _subscriptions = [];
  bool _syncScheduled = false;
  bool _tripsScheduled = false;
  bool _evaluating = false;
  bool _evaluationRequested = false;

  DateTime? _lastPushAt;
  LatLng? _lastPushedPos;
  int _lastStepIndex = 0;
  bool _serviceActive = false;
  List<String> _lastPushedTrips = const [];

  /// True once [attach] wired the provider listeners.
  bool get isAttached => _container != null;

  /// True while the navigation foreground service was started by this
  /// controller and has not been stopped yet.
  bool get isServiceActive => _serviceActive;

  /// Subscribes to the existing guidance/tracking providers. Idempotent.
  void attach(ProviderContainer container) {
    if (_container != null) return;
    _container = container;
    _subscriptions.addAll([
      container.listen(navigatingProvider, (_, _) => _scheduleSync()),
      container.listen(myPositionProvider, (_, _) => _scheduleSync()),
      container.listen(routesProvider, (_, _) => _scheduleSync()),
      container.listen(selectedRouteIndexProvider, (_, _) => _scheduleSync()),
      container.listen(routeDestinationProvider, (_, _) => _scheduleSync()),
      container.listen(searchFocusProvider, (_, _) => _scheduleSync()),
      container.listen(watchTripsProvider, (_, _) => _scheduleTrips()),
    ]);
    _scheduleSync();
    _scheduleTrips();
  }

  /// Cancels the subscriptions. Never touches the car/trip state (the app is
  /// going away, not ending navigation).
  void detach() {
    for (final subscription in _subscriptions) {
      subscription.close();
    }
    _subscriptions.clear();
    _container = null;
  }

  void _scheduleSync() {
    if (!isAttached || _syncScheduled) return;
    _syncScheduled = true;
    scheduleMicrotask(() {
      _syncScheduled = false;
      unawaited(syncNow());
    });
  }

  void _scheduleTrips() {
    if (!isAttached || _tripsScheduled) return;
    _tripsScheduled = true;
    scheduleMicrotask(() {
      _tripsScheduled = false;
      unawaited(_syncTrips());
    });
  }

  /// Evaluates the current state and pushes if the throttle allows it.
  ///
  /// Serialized: a listener storm coalesces into one in-flight evaluation.
  Future<void> syncNow() async {
    if (_evaluating) {
      _evaluationRequested = true;
      return;
    }
    _evaluating = true;
    try {
      await _evaluateNavigation();
    } finally {
      _evaluating = false;
    }
    if (_evaluationRequested) {
      _evaluationRequested = false;
      await syncNow();
    }
  }

  Future<void> _evaluateNavigation() async {
    final container = _container;
    if (container == null) return;
    if (!container.read(navigatingProvider)) {
      await _exitCarFace();
      return;
    }
    final view = _navView(container);
    if (view == null) return; // No route yet: nothing truthful to mirror.

    final now = _clock();
    final lastPushAt = _lastPushAt;
    if (lastPushAt != null) {
      if (now.difference(lastPushAt) < minInterval) return;
      final moved = _distanceMovedM(view.position);
      final stepChanged = view.stepIndex != _lastStepIndex;
      if (moved < minMoveM && !stepChanged) return;
    }
    _lastPushAt = now;
    _lastPushedPos = view.position;
    _lastStepIndex = view.stepIndex;

    await _startServiceIfNeeded();
    final ok = await _call(
      'navigation_push',
      () => _channel.updateNavigation(view.snapshot),
    );
    Telemetry.event('car_sync', {
      'event': ok == true
          ? 'navigation_pushed'
          : (ok == false ? 'navigation_push_unavailable' : 'navigation_push_failed'),
      'destination': view.snapshot.destination,
      'step': view.stepIndex,
      'distanceM': view.snapshot.distanceM,
    });
  }

  /// Full exit: clear the car face and stop the foreground service exactly
  /// once per guidance session.
  Future<void> _exitCarFace() async {
    _lastPushAt = null;
    _lastPushedPos = null;
    _lastStepIndex = 0;
    if (!_serviceActive) return;
    _serviceActive = false;
    final cleared = await _call(
      'clear_navigation',
      _channel.clearNavigation,
    );
    final stopped = await _call(
      'service_stop',
      _channel.stopNavigationService,
    );
    Telemetry.event('car_sync', {
      'event': cleared == true && stopped == true
          ? 'navigation_cleared'
          : 'navigation_clear_failed',
    });
  }

  Future<void> _startServiceIfNeeded() async {
    if (_serviceActive) return;
    // Set before awaiting so a concurrent evaluation can never double-start.
    _serviceActive = true;
    final ok = await _call(
      'service_start',
      _channel.startNavigationService,
    );
    Telemetry.event('car_sync', {
      'event': ok == true ? 'service_started' : 'service_unavailable',
    });
  }

  Future<void> _syncTrips() async {
    final container = _container;
    if (container == null) return;
    final trips = container.read(watchTripsProvider).value;
    if (trips == null) return; // Stream still loading: no-op.
    final titles = CarNavigationSnapshot.sanitizeTitles(
      trips.map((trip) => trip.name),
    );
    if (_sameTitles(titles, _lastPushedTrips)) return;
    final ok = await _call(
      'trips_push',
      () => _channel.updateTrips(titles),
    );
    if (ok == true) _lastPushedTrips = titles;
    Telemetry.event('car_sync', {
      'event': ok == true ? 'trips_pushed' : 'trips_unavailable',
      'count': titles.length,
    });
  }

  /// Builds the car-safe snapshot from the providers; null while no route is
  /// loaded (never push a fabricated/partial guidance card).
  _CarNavView? _navView(ProviderContainer container) {
    final routes = container.read(routesProvider).value;
    if (routes == null || routes.isEmpty) return null;
    final selected = container
        .read(selectedRouteIndexProvider)
        .clamp(0, routes.length - 1);
    final route = routes[selected];
    final me = container.read(myPositionProvider);
    final stepIndex =
        me != null && route.steps.isNotEmpty ? nearestStepIndex(route, me) : 0;
    final step = route.steps.isEmpty
        ? null
        : route.steps[stepIndex.clamp(0, route.steps.length - 1)];
    final snapshot = CarNavigationSnapshot(
      destination: _destinationLabel(container),
      maneuverText: step?.instruction ?? '',
      road: _roadForStep(step),
      distanceM: route.distanceM,
      durationS: route.durationS.round(),
      stepM: me != null && step != null
          ? const Distance().as(LengthUnit.Meter, me, step.location)
          : (step?.distanceM ?? 0),
      // W2-4: the same pure progress function as the phone bar, so the head
      // unit mirror can never drift (audit guard 12 - one implementation).
      completionPercent:
          me == null ? 0 : routeCompletionPercent(tripProgress(route, me)),
    );
    if (!snapshot.isValid) return null;
    return _CarNavView(
      snapshot: snapshot,
      position: me,
      stepIndex: stepIndex,
    );
  }

  /// Destination title for the car (shared with the phone search card).
  String _destinationLabel(ProviderContainer container) {
    final focus = container.read(searchFocusProvider);
    if (focus != null && focus.title.trim().isNotEmpty) return focus.title;
    final destination = container.read(routeDestinationProvider);
    if (destination != null) return 'Destination';
    return 'Navigation';
  }

  /// Car `road` field for the current step: highway shield when OSRM gives a
  /// `ref` (e.g. NH48), else the road name parsed from the instruction.
  String _roadForStep(RouteStep? step) {
    if (step == null) return '';
    if (step.ref.isNotEmpty) return step.ref;
    const onto = ' onto ';
    final index = step.instruction.indexOf(onto);
    if (index < 0) return '';
    return step.instruction.substring(index + onto.length).trim();
  }

  double _distanceMovedM(LatLng? current) {
    final last = _lastPushedPos;
    if (last == null) {
      // First push without a fix: the next real fix is always a change.
      return current == null ? 0 : double.infinity;
    }
    if (current == null) return 0;
    return const Distance().as(LengthUnit.Meter, last, current);
  }

  /// Runs one bridge call, swallowing every exception. Returns null when the
  /// call threw (host bug), so callers can log it as a failure.
  Future<bool?> _call(String label, Future<bool> Function() bridgeCall) async {
    try {
      return await bridgeCall();
    } catch (error) {
      Telemetry.event('car_sync', {
        'event': '${label}_failed',
        'error': '${error.runtimeType}',
      });
      return null;
    }
  }

  static bool _sameTitles(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// Internal evaluation result: snapshot + the fix/step it was built from.
class _CarNavView {
  const _CarNavView({
    required this.snapshot,
    required this.position,
    required this.stepIndex,
  });

  final CarNavigationSnapshot snapshot;
  final LatLng? position;
  final int stepIndex;
}
