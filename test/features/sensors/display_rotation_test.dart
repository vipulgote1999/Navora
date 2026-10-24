import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navora/features/sensors/display_rotation.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel(DisplayRotationChannel.channelName);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('maps the platform rotation to quarter turns', () async {
    for (final pair in <int, int>{0: 0, 1: 1, 2: 2, 3: 3}.entries) {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, DisplayRotationChannel.methodGetRotation);
        return pair.key;
      });
      expect(await const DisplayRotationChannel().readQuarterTurns(), pair.value);
    }
  });

  test('normalises out-of-range values', () async {
    messenger.setMockMethodCallHandler(channel, (call) async => 5);
    expect(await const DisplayRotationChannel().readQuarterTurns(), 1);
  });

  test('missing host / errors degrade to portrait (0), never throw', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(code: 'UNAVAILABLE');
    });
    expect(await const DisplayRotationChannel().readQuarterTurns(), 0);

    messenger.setMockMethodCallHandler(channel, null); // plugin absent
    expect(await const DisplayRotationChannel().readQuarterTurns(), 0);
  });
}
