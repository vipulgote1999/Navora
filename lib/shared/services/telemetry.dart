import 'package:flutter/foundation.dart';

/// Telemetry event sink: receives `(name, fields)` pairs.
///
/// Defaults to a [debugPrint] logger; tests override [sink] to capture
/// events. [event] never throws — a failing sink is swallowed so
/// instrumentation can never break user flows.
typedef TelemetrySink = void Function(
  String name,
  Map<String, Object?> fields,
);

abstract class Telemetry {
  static TelemetrySink sink = debugSink;

  static void debugSink(String name, Map<String, Object?> fields) {
    debugPrint('telemetry $name $fields');
  }

  static void event(String name, [Map<String, Object?> fields = const {}]) {
    try {
      sink(name, fields);
    } catch (_) {
      // Instrumentation must never break the app.
    }
  }
}
