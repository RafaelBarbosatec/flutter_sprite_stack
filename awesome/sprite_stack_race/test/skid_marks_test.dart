import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:bonfire/bonfire.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sprite_stack_race/race/fx/skid_marks.dart';
import 'package:sprite_stack_race/race/track/track.dart';

Future<Uint8List> _render(SkidMarks marks, int width, int height) async {
  final recorder = ui.PictureRecorder();
  marks.render(ui.Canvas(recorder));
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  picture.dispose();
  return data!.buffer.asUint8List();
}

int _alphaAt(Uint8List pixels, int width, int x, int y) =>
    pixels[(y * width + x) * 4 + 3];

void main() {
  test('the trail stops growing at the cap', () {
    final marks = SkidMarks(Track());
    for (var i = 0; i < SkidMarks.capacity * 2; i++) {
      marks.addMark(Vector2(i.toDouble(), 0), Vector2(i + 1.0, 0));
    }

    expect(marks.markCount, SkidMarks.capacity);
  });

  testWidgets('once full, the oldest mark is the one that goes',
      (tester) async {
    await tester.runAsync(() async {
      final marks = SkidMarks(Track());
      // One mark every 10 px along y = 50, so pixel sampling never mixes two
      // neighbours (the stroke is 3 px wide with round caps).
      for (var i = 0; i < SkidMarks.capacity; i++) {
        final x = i * 10.0;
        marks.addMark(Vector2(x, 50), Vector2(x + 1, 50));
      }

      var pixels = await _render(marks, 200, 100);
      expect(_alphaAt(pixels, 200, 0, 50), greaterThan(0),
          reason: 'the first mark is on the track while the buffer is not '
              'full yet');
      expect(_alphaAt(pixels, 200, 10, 50), greaterThan(0));

      // One more mark recycles the slot of the first one — and the render now
      // has to walk the ring as two runs.
      marks.addMark(Vector2(150, 80), Vector2(151, 80));

      pixels = await _render(marks, 200, 100);
      expect(_alphaAt(pixels, 200, 0, 50), 0,
          reason: 'the oldest mark must be recycled, not kept forever');
      expect(_alphaAt(pixels, 200, 10, 50), greaterThan(0),
          reason: 'the next mark survives');
      expect(_alphaAt(pixels, 200, 150, 80), greaterThan(0),
          reason: 'the new mark is drawn');
    });
  });
}
