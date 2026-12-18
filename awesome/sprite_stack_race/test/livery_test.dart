import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sprite_stack_race/garage/car_spec.dart';
import 'package:sprite_stack_race/garage/livery.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the hue swap repaints the body and leaves the rest alone', () async {
    // Red pixel, white pixel, transparent pixel, green pixel.
    final source = await _image([
      255, 0, 0, 255, //
      255, 255, 255, 255, //
      0, 0, 0, 0, //
      0, 255, 0, 255, //
    ], 4, 1);
    final stack = SpriteStack.fromImage(source, sliceCount: 1);

    final painted = await applyLivery(
      stack,
      fromHue: 0, // red art
      toHue: 212, // blue paint
      window: 30,
    );
    final pixels = await _pixels(painted.image);

    // Red -> blue, keeping its own shade.
    expect(pixels[0], lessThan(40));
    expect(pixels[1], inInclusiveRange(110, 130));
    expect(pixels[2], greaterThan(240));

    // White (no saturation), transparent and green (outside the window) are
    // untouched.
    expect(pixels.sublist(4, 8), [255, 255, 255, 255]);
    expect(pixels.sublist(8, 12), [0, 0, 0, 0]);
    expect(pixels.sublist(12, 16), [0, 255, 0, 255]);

    painted.dispose();
    stack.dispose();
  });

  test('the exact palette swaps only the marked colours', () async {
    final source = await _image([
      255, 0, 255, 255, // marker magenta
      10, 20, 30, 255, // something else
    ], 2, 1);
    final stack = SpriteStack.fromImage(source, sliceCount: 1);

    final painted = await applyPalette(stack, {
      0xFFFF00FF: 0xFF00C853, // marker -> green livery
    });
    final pixels = await _pixels(painted.image);

    expect(pixels.sublist(0, 4), [0x00, 0xC8, 0x53, 255]);
    expect(pixels.sublist(4, 8), [10, 20, 30, 255]);

    painted.dispose();
    stack.dispose();
  });

  test('the garage hides the paint the car already wears', () {
    // The F1 is red, the Cometa's trim is green and the Cobra is blue: each
    // card would otherwise show its own colour twice (Original + a chip).
    expect(
      liveryOptionsFor(0).map((livery) => livery.name),
      isNot(contains('Vermelho')),
    );
    expect(
      liveryOptionsFor(130).map((livery) => livery.name),
      isNot(contains('Verde')),
    );
    expect(
      liveryOptionsFor(212).map((livery) => livery.name),
      isNot(contains('Azul')),
    );
    // A hue a few degrees off still counts, across the 0/360 seam.
    expect(
      liveryOptionsFor(350).map((livery) => livery.name),
      isNot(contains('Vermelho')),
    );
    // The other paints stay, and a neutral grey car keeps all of them.
    expect(liveryOptionsFor(0).length, liveryOptions.length - 1);
    expect(liveryOptionsFor(60).length, liveryOptions.length);
  });

  test('a paint lives inside the CarSpec that carries it', () {
    const azul = Livery(name: 'Azul', hue: 212);
    final painted = CarSpec.f1.withLivery(azul);

    expect(painted.id, CarSpec.f1.id);
    expect(painted.slices, CarSpec.f1.slices);
    expect(painted.livery, azul);
    expect(CarSpec.f1.livery, isNull);
    expect(painted.withLivery(null).livery, isNull);
  });
}

Future<ui.Image> _image(List<int> rgba, int width, int height) {
  final completer = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    Uint8List.fromList(rgba),
    width,
    height,
    ui.PixelFormat.rgba8888,
    completer.complete,
  );
  return completer.future;
}

Future<List<int>> _pixels(ui.Image image) async {
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  return data!.buffer
      .asUint8List(data.offsetInBytes, data.lengthInBytes)
      .toList();
}
