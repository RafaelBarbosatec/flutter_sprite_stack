import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sprite_stack_race/race/start_lights.dart';

void main() {
  test('waits for start(), lights up one by one, then goes out', () {
    final status = ValueNotifier<StartLightsStatus>(
      const StartLightsStatus(StartLightsPhase.counting),
    );
    var goes = 0;
    final lights = StartLights(status: status, onGo: () => goes++);

    // The clock does not run until the game is ready.
    lights.update(2);
    expect(goes, 0);
    expect(status.value.lit, 0);

    lights.start();
    lights.update(0.1);
    expect(goes, 0);

    // Five lights at 0.6 s each: all red, race not started yet.
    for (var i = 0; i < 30; i++) {
      lights.update(0.1);
    }
    expect(status.value.phase, StartLightsPhase.counting);
    expect(status.value.lit, StartLights.lightCount);
    expect(goes, 0);

    // The 1.2 s hold ends and the lights go out exactly once.
    for (var i = 0; i < 12; i++) {
      lights.update(0.1);
    }
    expect(goes, 1);
    expect(status.value.phase, StartLightsPhase.go);

    // "GO" stays up for goHold, then the overlay hides.
    for (var i = 0; i < 11; i++) {
      lights.update(0.1);
    }
    expect(status.value.phase, StartLightsPhase.off);
    expect(lights.finished, isTrue);
    expect(goes, 1);
  });

  test('start() is idempotent', () {
    final status = ValueNotifier<StartLightsStatus>(
      const StartLightsStatus(StartLightsPhase.counting),
    );
    var goes = 0;
    final lights = StartLights(status: status, onGo: () => goes++);

    lights
      ..start()
      ..start();
    for (var i = 0; i < 50; i++) {
      lights.update(0.1);
    }

    expect(goes, 1);
  });
}
