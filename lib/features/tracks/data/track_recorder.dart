import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/features/sensors/barometer.dart';
import 'package:navora/features/tracks/data/track_models.dart';

/// Result of [TrackRecorder.stop].
class TrackStopResult {
  /// The saved track, or null when the recording was too short.
  final Track? track;

  /// True when stop discarded the recording (< 2 points — the empty guard).
  final bool tooShort;

  const TrackStopResult({this.track, this.tooShort = false});

  bool get saved => track != null;
}

/// Records a driving track from position callbacks.
///
/// It NEVER subscribes to the geolocator stream (audit §6.13): the existing
/// [TrackingController] pipeline already owns the single position
/// subscription and calls [recordPosition] with each throttled fix. That keeps
/// one listener, one battery cost and one write budget.
///
/// Stats are honest: distance from consecutive accepted points, duration from
/// the timestamps of the accepted points only (paused time excluded), max
/// speed from reported fixes (never invented), no elevation unless the source
/// carries it.
class TrackRecorder extends ChangeNotifier {
  TrackRecorder({
    DateTime Function()? clock,
    this.minInterval = const Duration(seconds: 1),
    this.minDistanceM = 5,
  }) : _clock = clock ?? DateTime.now;

  /// Minimum time between accepted points (GPS jitter gate).
  final Duration minInterval;

  /// Minimum distance between accepted points (stationary jitter gate).
  final double minDistanceM;

  final DateTime Function() _clock;

  final List<TrackPoint> _points = [];
  bool _recording = false;
  bool _paused = false;
  String? _tripId;
  String? _name;
  DateTime? _segmentAnchor;
  double _distanceM = 0;
  int _activeMs = 0;
  double _maxSpeedMps = 0;

  /// Elevation profile state: reference for the noise gate, running gain/loss
  /// and whether any elevation was ever supplied (null stats when not).
  double? _elevationReferenceM;
  double _ascentM = 0;
  double _descentM = 0;
  bool _hasElevation = false;

  bool get isRecording => _recording;
  bool get isPaused => _paused;
  bool get isActive => _recording && !_paused;
  String? get tripId => _tripId;
  String? get name => _name;
  List<TrackPoint> get points => List.unmodifiable(_points);
  double get distanceM => _distanceM;

  DateTime? get startedAt => _points.isEmpty ? null : _points.first.time;
  DateTime? get endedAt => _points.isEmpty ? null : _points.last.time;

  TrackStats get stats {
    final seconds = (_activeMs / 1000).round();
    return TrackStats(
      distanceM: _distanceM,
      durationS: seconds,
      avgSpeedMps: seconds > 0 ? _distanceM / seconds : 0,
      maxSpeedMps: _maxSpeedMps,
      ascentM: _hasElevation ? _ascentM : null,
      descentM: _hasElevation ? _descentM : null,
    );
  }

  /// Starts a recording. Idempotent: a second call while recording is a no-op
  /// (there is no second listener to create anyway).
  void start({String? tripId, String? name}) {
    if (_recording) return;
    _recording = true;
    _paused = false;
    _tripId = tripId;
    _name = name;
    _points.clear();
    _segmentAnchor = null;
    _distanceM = 0;
    _activeMs = 0;
    _maxSpeedMps = 0;
    notifyListeners();
  }

  /// Pauses recording: samples are ignored and paused time is not counted.
  void pause() {
    if (!_recording || _paused) return;
    _paused = true;
    _segmentAnchor = null;
    notifyListeners();
  }

  /// Resumes after [pause]. The gap spent paused never counts as duration.
  void resume() {
    if (!_recording || !_paused) return;
    _paused = false;
    _segmentAnchor = _clock();
    notifyListeners();
  }

  /// Appends a throttled point from the existing position pipeline.
  ///
  /// A point is accepted when it moved at least [minDistanceM] or at least
  /// [minInterval] elapsed since the last accepted point; otherwise it is GPS
  /// jitter and dropped.
  void recordPosition({
    required double lat,
    required double lng,
    DateTime? time,
    double? speedMps,
    double? elevationM,
  }) {
    if (!_recording || _paused) return;
    final at = time ?? _clock();
    final last = _points.isEmpty ? null : _points.last;
    if (last != null) {
      final lastTime = last.time;
      final dt = lastTime == null ? minInterval : at.difference(lastTime);
      const distance = Distance();
      final moved = distance.as(
        LengthUnit.Meter,
        last.latLng,
        LatLng(lat, lng),
      );
      if (dt < minInterval && moved < minDistanceM) return;
      _distanceM += moved;
      final anchor = _segmentAnchor;
      if (anchor != null && at.isAfter(anchor)) {
        _activeMs += at.difference(anchor).inMilliseconds;
      }
    }
    _segmentAnchor = at;
    if (speedMps != null && speedMps > _maxSpeedMps) _maxSpeedMps = speedMps;
    // Elevation profile (barometer absolute altitude / GPS altitude): only
    // when supplied. Null keeps ascent/descent unknown — never fabricated.
    if (elevationM != null && elevationM.isFinite) {
      _hasElevation = true;
      final reference = _elevationReferenceM;
      if (reference == null) {
        _elevationReferenceM = elevationM;
      } else {
        final delta = elevationM - reference;
        if (delta >= elevationNoiseThresholdM) {
          _ascentM += delta;
          _elevationReferenceM = elevationM;
        } else if (delta <= -elevationNoiseThresholdM) {
          _descentM += -delta;
          _elevationReferenceM = elevationM;
        }
      }
    }
    _points.add(
      TrackPoint(
        lat: lat,
        lng: lng,
        time: at,
        speedMps: speedMps,
        elevationM: elevationM,
      ),
    );
    notifyListeners();
  }

  /// Stops and returns the finished track, or a [TrackStopResult.tooShort]
  /// result when fewer than 2 points were recorded (empty guard).
  TrackStopResult stop() {
    if (!_recording) return const TrackStopResult(tooShort: true);
    if (_points.length < 2) {
      _reset();
      notifyListeners();
      return const TrackStopResult(tooShort: true);
    }
    final first = _points.first.time ?? _clock();
    final last = _points.last.time ?? _clock();
    final track = Track(
      id: 'track_${_clock().microsecondsSinceEpoch}',
      name: _name ?? 'Track ${_dateLabel(first)}',
      tripId: _tripId,
      startedAt: first,
      endedAt: last,
      points: List<TrackPoint>.unmodifiable(_points),
      stats: stats,
    );
    _reset();
    notifyListeners();
    return TrackStopResult(track: track);
  }

  void _reset() {
    _recording = false;
    _paused = false;
    _tripId = null;
    _name = null;
    _points.clear();
    _segmentAnchor = null;
    _distanceM = 0;
    _activeMs = 0;
    _maxSpeedMps = 0;
    _elevationReferenceM = null;
    _ascentM = 0;
    _descentM = 0;
    _hasElevation = false;
  }

  static String _dateLabel(DateTime at) {
    final local = at.toLocal();
    String two(int value) => value.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)}';
  }
}
