import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SpriteStackGroup placement', () {
    test('a child lands at its offset from the parent ground slice', () async {
      final parent = await _stack(colors: [0x00000000], width: 4, height: 4);
      final child = await _stack(colors: [0xFFFF0000], width: 2, height: 2);
      final group = SpriteStackGroup(parent, children: [
        SpriteStackChild(stack: child, offset: const Offset(3, 2)),
      ]);

      final pixels = await _renderGroup(
        group,
        position: const ui.Offset(20, 20),
        pitch: math.pi / 2,
      );

      final ink = _inkRect(pixels, 40, 40)!;
      // Parent ground slice centre is (20, 18); the child sits at +3, +2.
      expect(ink.center.dx, closeTo(23, 0.6));
      expect(ink.center.dy, closeTo(20, 0.6));
      expect(ink.width, closeTo(2, 0.6));
      expect(ink.height, closeTo(2, 0.6));
    });

    test('elevation lifts the child by the group spacing', () async {
      final parent = await _stack(colors: [0x00000000], width: 4, height: 4);
      final child = await _stack(colors: [0xFFFF0000], width: 2, height: 2);
      final group = SpriteStackGroup(parent, children: [
        SpriteStackChild(stack: child, elevation: 2),
      ]);

      final pixels = await _renderGroup(
        group,
        position: const ui.Offset(20, 20),
        pitch: math.pi / 2,
        spacing: 2,
      );

      final ink = _inkRect(pixels, 40, 40)!;
      // 2 slices of spacing 2 is 4 px above the parent ground slice.
      expect(ink.center.dx, closeTo(20, 0.6));
      expect(ink.center.dy, closeTo(14, 0.6));
    });

    test('a child yaw rotates the child, not the parent', () async {
      final parent = await _stack(colors: [0x00000000], width: 4, height: 4);
      final child = await _stack(colors: [0xFFFF0000], width: 4, height: 2);
      final group = SpriteStackGroup(parent, children: [
        SpriteStackChild(stack: child),
      ]);

      final upright = _inkRect(
        await _renderGroup(
          group,
          position: const ui.Offset(20, 20),
          pitch: math.pi / 2,
        ),
        40,
        40,
      )!;
      expect(upright.width, closeTo(4, 0.6));
      expect(upright.height, closeTo(2, 0.6));

      group.children.single.yaw = math.pi / 2;
      final turned = _inkRect(
        await _renderGroup(
          group,
          position: const ui.Offset(20, 20),
          pitch: math.pi / 2,
        ),
        40,
        40,
      )!;
      expect(turned.width, closeTo(2, 0.6));
      expect(turned.height, closeTo(4, 0.6));
    });

    test('child scale multiplies the parent scale', () async {
      final parent = await _stack(colors: [0x00000000], width: 4, height: 4);
      final child = await _stack(colors: [0xFFFF0000], width: 2, height: 2);
      final group = SpriteStackGroup(parent, children: [
        SpriteStackChild(stack: child, scale: 2),
      ]);

      final pixels = await _renderGroup(
        group,
        position: const ui.Offset(20, 20),
        pitch: math.pi / 2,
      );

      final ink = _inkRect(pixels, 40, 40)!;
      expect(ink.width, closeTo(4, 0.8));
      expect(ink.height, closeTo(4, 0.8));
    });

    test('a hidden child leaves no ink', () async {
      final parent = await _stack(colors: [0x00000000], width: 4, height: 4);
      final child = await _stack(colors: [0xFFFF0000], width: 2, height: 2);
      final group = SpriteStackGroup(parent, children: [
        SpriteStackChild(stack: child, visible: false),
      ]);

      final pixels = await _renderGroup(
        group,
        position: const ui.Offset(20, 20),
        pitch: math.pi / 2,
      );
      expect(_inkRect(pixels, 40, 40), isNull);
    });
  });

  group('SpriteStackGroup occlusion', () {
    test('the group outlines the child along with the parent', () async {
      final parent = await _stack(colors: [0x00000000], width: 4, height: 4);
      final child = await _stack(colors: [0xFFFF0000], width: 2, height: 2);
      final group = SpriteStackGroup(parent, children: [
        SpriteStackChild(stack: child),
      ]);

      final pixels = await _renderGroup(
        group,
        position: const ui.Offset(20, 20),
        pitch: math.pi / 2,
        outline: true,
      );

      // One ink ring around the 2x2 body: 4x4 in total. With no offset the
      // child sits on the parent ground slice centre, (20, 18).
      final ink = _inkRect(pixels, 40, 40)!;
      expect(ink.width, closeTo(4, 0.6));
      expect(ink.height, closeTo(4, 0.6));
      expect(_argbAt(pixels, 40, 20, 18), 0xFFFF0000);
      expect(_argbAt(pixels, 40, 21, 17), 0xFF181C24);
    });

    test('a tall child behind the body still shows above the low slices',
        () async {
      // The chassis: a 4x4 slab two slices tall. The child: a 2x2 column five
      // slices tall, one pixel behind the body's ground centre. Layer by
      // layer the body would cover the child's foot; slice by slice the
      // child's higher slices paint over the body, as they would in one strip.
      final parent = await _stack(
        colors: [0xFF00FF00, 0xFF00FF00],
        width: 4,
        height: 4,
      );
      final child = await _stack(
        colors: [
          0xFFFF0000,
          0xFFFF0000,
          0xFFFF0000,
          0xFFFF0000,
          0xFFFF0000,
        ],
        width: 2,
        height: 2,
      );
      final group = SpriteStackGroup(parent, children: [
        SpriteStackChild(stack: child, offset: const Offset(0, -1)),
      ]);

      final pixels = await _renderGroup(
        group,
        position: const ui.Offset(20, 20),
        pitch: math.pi / 2,
      );

      // Row 15 is where the body's top slice and the child's second slice
      // meet: the child is higher, so it wins.
      expect(_argbAt(pixels, 40, 20, 15), 0xFFFF0000);
      // The child's column also clears the body above its top slice.
      expect(_argbAt(pixels, 40, 20, 12), 0xFFFF0000);
      // The body is untouched below.
      expect(_argbAt(pixels, 40, 20, 18), 0xFF00FF00);
    });

    test('a child on top of the body wins where they overlap', () async {
      final parent = await _stack(colors: [0xFF00FF00], width: 4, height: 4);
      final child = await _stack(
        colors: [0xFFFF0000, 0xFFFF0000],
        width: 2,
        height: 2,
      );
      final group = SpriteStackGroup(parent, children: [
        SpriteStackChild(stack: child, elevation: 1),
      ]);

      final pixels = await _renderGroup(
        group,
        position: const ui.Offset(20, 20),
        pitch: math.pi / 2,
      );

      // Both slices of the child are above the body's single slice: the
      // child's ground slice covers row 16, one row above the body's bottom.
      expect(_argbAt(pixels, 40, 20, 16), 0xFFFF0000);
      expect(_argbAt(pixels, 40, 20, 18), 0xFF00FF00);
    });
  });

  group('SpriteStackGroup children list', () {
    test('a child can be found by its name', () async {
      final parent = await _stack(colors: [0x00000000], width: 4, height: 4);
      final child = await _stack(colors: [0xFFFF0000], width: 2, height: 2);
      final group = SpriteStackGroup(parent, children: [
        SpriteStackChild(name: 'wheelFL', stack: child),
      ]);

      expect(group.child('wheelFL'), same(group.children.first));
      expect(group.child('wheelFR'), isNull);
    });

    test('children added or removed at runtime are drawn or dropped', () async {
      final parent = await _stack(colors: [0x00000000], width: 4, height: 4);
      final child = await _stack(colors: [0xFFFF0000], width: 2, height: 2);
      final group = SpriteStackGroup(parent);

      // No children: nothing to see over the transparent parent.
      expect(
        _inkRect(
          await _renderGroup(
            group,
            position: const ui.Offset(20, 20),
            pitch: math.pi / 2,
          ),
          40,
          40,
        ),
        isNull,
      );

      final wheel = SpriteStackChild(name: 'wheel', stack: child);
      group.children.add(wheel);
      expect(
        _inkRect(
          await _renderGroup(
            group,
            position: const ui.Offset(20, 20),
            pitch: math.pi / 2,
          ),
          40,
          40,
        ),
        isNotNull,
      );

      group.children.remove(wheel);
      expect(
        _inkRect(
          await _renderGroup(
            group,
            position: const ui.Offset(20, 20),
            pitch: math.pi / 2,
          ),
          40,
          40,
        ),
        isNull,
      );
    });
  });

  group('SpriteStackGroup bounds', () {
    test('bounds cover the parent and every visible child', () async {
      final parent = await _stack(colors: [0xFF00FF00], width: 4, height: 4);
      final child = await _stack(colors: [0xFFFF0000], width: 2, height: 2);
      final group = SpriteStackGroup(parent, children: [
        SpriteStackChild(stack: child, offset: const Offset(3, 2)),
      ]);

      final bounds = group.boundsFor(
        pitch: math.pi / 2,
        outline: false,
        shadow: false,
      );

      // Parent box is 4x4 with its bottom at the anchor, the child reaches
      // 2 px further right and 1 px below.
      expect(bounds.size.width, closeTo(6, 0.01));
      expect(bounds.size.height, closeTo(5, 0.01));
      expect(bounds.ground.dx, closeTo(2, 0.01));
      expect(bounds.ground.dy, closeTo(4, 0.01));
    });

    test('the outline grows the bounds by one art pixel', () async {
      final parent = await _stack(colors: [0xFF00FF00], width: 4, height: 4);
      final group = SpriteStackGroup(parent);

      final withOutline = group.boundsFor(
        pitch: math.pi / 2,
        scale: 2,
        shadow: false,
      );
      final without = group.boundsFor(
        pitch: math.pi / 2,
        scale: 2,
        outline: false,
        shadow: false,
      );

      expect(
        withOutline.size.width - without.size.width,
        closeTo(4, 0.01), // 1 art px * scale on each side
      );
    });

    test('a hidden child does not widen the bounds', () async {
      final parent = await _stack(colors: [0xFF00FF00], width: 4, height: 4);
      final child = await _stack(colors: [0xFFFF0000], width: 2, height: 2);
      final group = SpriteStackGroup(parent, children: [
        SpriteStackChild(
          stack: child,
          offset: const Offset(30, 2),
          visible: false,
        ),
      ]);

      final bounds = group.boundsFor(
        pitch: math.pi / 2,
        outline: false,
        shadow: false,
      );

      expect(bounds.size.width, closeTo(4, 0.01));
      expect(bounds.size.height, closeTo(4, 0.01));
    });
  });

  group('SpriteStackGroup fallback', () {
    test('draws stacks without raw pixels one after the other', () async {
      final parent = await _plainStack(0xFF00FF00, width: 4, height: 4);
      final child = await _plainStack(0xFFFF0000, width: 2, height: 2);
      final group = SpriteStackGroup(parent, children: [
        SpriteStackChild(stack: child),
      ]);

      final pixels = await _renderGroup(
        group,
        position: const ui.Offset(20, 20),
        pitch: math.pi / 2,
      );

      // fromImage stacks cannot merge, so the child is drawn over the parent.
      expect(_inkRect(pixels, 40, 40), isNotNull);
      expect(_argbAt(pixels, 40, 20, 18), 0xFFFF0000);
    });
  });
}

/// A strip of [colors.length] solid slices, one colour per slice.
Future<SpriteStack> _stack({
  required List<int> colors,
  required int width,
  required int height,
}) async {
  final sliceCount = colors.length;
  final imageWidth = width * sliceCount;
  final pixels = Uint8List(imageWidth * height * 4);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < imageWidth; x++) {
      _writeColor(pixels, (y * imageWidth + x) * 4, colors[x ~/ width]);
    }
  }
  final image = await _decode(pixels, imageWidth, height);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  final stack = await SpriteStack.decode(
    png!.buffer.asUint8List(),
    sliceCount: sliceCount,
  );
  image.dispose();
  return stack;
}

/// A single-slice stack built with `fromImage`: it keeps no raw pixels.
Future<SpriteStack> _plainStack(
  int color, {
  required int width,
  required int height,
}) async {
  final pixels = Uint8List(width * height * 4);
  for (var i = 0; i < width * height; i++) {
    _writeColor(pixels, i * 4, color);
  }
  final image = await _decode(pixels, width, height);
  final stack = SpriteStack.fromImage(image, sliceCount: 1);
  return stack;
}

Future<Uint8List> _renderGroup(
  SpriteStackGroup group, {
  required ui.Offset position,
  required double pitch,
  double yaw = 0,
  double scale = 1,
  double spacing = 1,
  bool outline = false,
  bool shadow = false,
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  group.render(
    canvas,
    position: position,
    yaw: yaw,
    pitch: pitch,
    scale: scale,
    spacing: spacing,
    outline: outline,
    shadow: shadow,
    pixelSnap: false,
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(40, 40);
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  picture.dispose();
  return data!.buffer.asUint8List();
}

void _writeColor(Uint8List pixels, int offset, int argb) {
  pixels[offset] = (argb >> 16) & 0xFF;
  pixels[offset + 1] = (argb >> 8) & 0xFF;
  pixels[offset + 2] = argb & 0xFF;
  pixels[offset + 3] = (argb >> 24) & 0xFF;
}

Future<ui.Image> _decode(Uint8List pixels, int width, int height) {
  final completer = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    pixels,
    width,
    height,
    ui.PixelFormat.rgba8888,
    completer.complete,
  );
  return completer.future;
}

/// Bounding box of every non-transparent pixel, or `null` when empty.
ui.Rect? _inkRect(Uint8List pixels, int width, int height) {
  var minX = width;
  var minY = height;
  var maxX = -1;
  var maxY = -1;
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      if (pixels[(y * width + x) * 4 + 3] == 0) continue;
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
    }
  }
  if (maxX < minX) return null;
  return ui.Rect.fromLTRB(
    minX.toDouble(),
    minY.toDouble(),
    maxX + 1.0,
    maxY + 1.0,
  );
}

int _argbAt(Uint8List pixels, int width, int x, int y) {
  final at = (y * width + x) * 4;
  return (pixels[at + 3] << 24) |
      (pixels[at] << 16) |
      (pixels[at + 1] << 8) |
      pixels[at + 2];
}
