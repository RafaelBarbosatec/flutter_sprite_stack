import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_sprite_stack_gpu/src/cutout_uniform.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const window = SpriteStackCutoutWindow(
    center: ui.Offset(101, 49),
    radius: 80,
    depth: 100,
  );

  test('packs the soft cutout as before', () {
    final cutout = SpriteStackSceneCutout(
      radius: 80,
      feather: 0.45,
      fadeOpacity: 0.22,
    );
    final u = cutoutUniform(window: window, cutout: cutout);

    expect(u.length, kCutoutUniformFloats);
    expect(u[0], 101);
    expect(u[1], 49);
    expect(u[2], 80);
    expect(u[3], closeTo(0.55, 1e-6));
    expect(u[4], closeTo(0.22, 1e-6));
    expect(u[5], 0); // hole
    expect(u[6], 0); // soft
    expect(u[7], 1); // unused by the soft path
  });

  test('pixel style sends the dither flag, the cell and a snapped centre', () {
    final cutout = SpriteStackSceneCutout(
      radius: 80,
      feather: 0.55,
      style: SpriteStackCutoutStyle.pixel,
      pixelSize: 3.6,
    );
    final u = cutoutUniform(window: window, cutout: cutout);

    expect(u[6], 1);
    expect(u[7], 4, reason: 'the cell is rounded to whole device pixels');
    // 101 -> 100 and 49 -> 48: the centre lands on a cell centre, like the
    // core painter's snap.
    expect(u[0], 100);
    expect(u[1], 48);
  });

  test('fade ignores the style', () {
    final cutout = SpriteStackSceneCutout(
      radius: 80,
      mode: SpriteStackCutoutMode.fade,
      style: SpriteStackCutoutStyle.pixel,
      pixelSize: 4,
      fadeOpacity: 0.3,
    );
    final u = cutoutUniform(window: window, cutout: cutout);

    expect(u[5], 1);
    expect(u[6], 0);
    expect(u[4], closeTo(0.3, 1e-6));
    expect(u[0], 101, reason: 'the fade does not dither, so nothing snaps');
  });

  test('is neutral without a cutout', () {
    final u = cutoutUniform();

    expect(u[0], 0);
    expect(u[1], 0);
    expect(u[2], 1);
    expect(u[3], 1);
    expect(u[4], 1);
    expect(u[5], 0);
    expect(u[6], 0);
    expect(u[7], 1);
  });

  test('both shaders declare the block the packer fills', () {
    for (final path in ['shaders/slice.frag', 'shaders/ink.frag']) {
      final source = File(path).readAsStringSync();
      final start = source.indexOf('uniform Cutout {');
      expect(start, greaterThanOrEqualTo(0), reason: path);
      final end = source.indexOf('}', start);
      final block = source.substring(start, end);
      final floats = RegExp(r'^\s*(vec2|float)\s+\w+;', multiLine: true)
          .allMatches(block)
          .map((m) => m.group(1) == 'vec2' ? 2 : 1)
          .fold<int>(0, (sum, count) => sum + count);
      expect(floats, kCutoutUniformFloats, reason: path);
    }
  });
}
