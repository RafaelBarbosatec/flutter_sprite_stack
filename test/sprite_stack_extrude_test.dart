import 'dart:typed_data';
import 'dart:ui' show Color, Offset, Rect;

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SpriteStackPlan', () {
    test('rect is solid everywhere', () {
      final plan = SpriteStackPlan.rect(width: 8, depth: 4);

      expect(plan.width, 8);
      expect(plan.depth, 4);
      expect(plan.solidCount, 32);
      expect(plan.isSolid(0, 0), isTrue);
      expect(plan.isSolid(7, 3), isTrue);
      expect(plan.isSolid(8, 0), isFalse);
      expect(plan.isSolid(0, 4), isFalse);
    });

    test('ellipse fills the middle and leaves the corners empty', () {
      final plan = SpriteStackPlan.ellipse(width: 10, depth: 6);

      expect(plan.width, 10);
      expect(plan.depth, 6);
      expect(plan.isSolid(5, 3), isTrue);
      expect(plan.isSolid(0, 0), isFalse);
      expect(plan.isSolid(9, 0), isFalse);
      expect(plan.isSolid(0, 5), isFalse);
      expect(plan.isSolid(9, 5), isFalse);
      expect(plan.solidCount, lessThan(60));
      expect(plan.solidCount, greaterThan(30));
    });

    test('circle is an ellipse with equal sides', () {
      final plan = SpriteStackPlan.circle(diameter: 8);

      expect(plan.width, 8);
      expect(plan.depth, 8);
      expect(plan.isSolid(4, 4), isTrue);
      expect(plan.isSolid(0, 0), isFalse);
    });

    test('path strokes an L and trims to its bounds', () {
      final plan = SpriteStackPlan.path(
        const [Offset(0, 0), Offset(0, 40), Offset(50, 40)],
        width: 8,
      );

      // 50 + 2 * radius wide, 40 + 2 * radius deep.
      expect(plan.width, 58);
      expect(plan.depth, 48);

      // Vertical arm around x = 0, horizontal arm around y = 40.
      expect(plan.isSolid(4, 20), isTrue);
      expect(plan.isSolid(4, 40), isTrue);
      expect(plan.isSolid(40, 40), isTrue);
      expect(plan.isSolid(40, 20), isFalse);
      expect(plan.isSolid(20, 10), isFalse);
    });

    test('closed path leaves the inside empty', () {
      final plan = SpriteStackPlan.path(
        const [
          Offset(0, 0),
          Offset(30, 0),
          Offset(30, 20),
          Offset(0, 20),
        ],
        width: 6,
        closed: true,
      );

      // The mask is trimmed by 3 cells (half the stroke) on every side, so
      // original (0, 0) is cell (3, 3) and original (30, 20) is cell (33, 23).
      expect(plan.width, 36);
      expect(plan.depth, 26);
      expect(plan.isSolid(18, 13), isFalse, reason: 'the middle is a hole');
      expect(plan.isSolid(18, 1), isTrue, reason: 'the far wall is solid');
      expect(plan.isSolid(18, 24), isTrue, reason: 'the near wall is solid');
      expect(plan.isSolid(1, 13), isTrue, reason: 'the left wall is solid');
      expect(plan.isSolid(34, 13), isTrue, reason: 'the right wall is solid');
    });

    test('polygon fills its inside', () {
      final plan = SpriteStackPlan.polygon(const [
        Offset(0, 0),
        Offset(20, 0),
        Offset(20, 10),
        Offset(0, 10),
      ]);

      expect(plan.width, 20);
      expect(plan.depth, 10);
      expect(plan.solidCount, 200);
      expect(plan.isSolid(0, 0), isTrue);
      expect(plan.isSolid(19, 9), isTrue);
    });

    test('polygon is hollow outside a triangle', () {
      final plan = SpriteStackPlan.polygon(const [
        Offset(0, 0),
        Offset(20, 0),
        Offset(0, 20),
      ]);

      expect(plan.isSolid(2, 2), isTrue);
      expect(plan.isSolid(18, 18), isFalse);
      expect(plan.solidCount, lessThan(400));
    });

    test('fromMask validates its dimensions', () {
      expect(
        () => SpriteStackPlan.fromMask(Uint8List(4), width: 0, depth: 4),
        throwsArgumentError,
      );
      expect(
        () => SpriteStackPlan.fromMask(Uint8List(4), width: 2, depth: 0),
        throwsArgumentError,
      );
      expect(
        () => SpriteStackPlan.fromMask(Uint8List(3), width: 2, depth: 2),
        throwsArgumentError,
      );
    });

    test('path and polygon validate their arguments', () {
      expect(
        () => SpriteStackPlan.path(const [Offset(0, 0)], width: 4),
        throwsArgumentError,
      );
      expect(
        () => SpriteStackPlan.path(
          const [Offset(0, 0), Offset(10, 0)],
          width: 0,
        ),
        throwsArgumentError,
      );
      expect(
        () => SpriteStackPlan.path(
          const [Offset(0, 0), Offset(10, 0)],
          width: 4,
          closed: true,
        ),
        throwsArgumentError,
      );
      expect(
        () => SpriteStackPlan.polygon(const [Offset(0, 0), Offset(4, 0)]),
        throwsArgumentError,
      );
    });
  });

  group('SpriteStackMaterial', () {
    test('derives a lighter top and darker sides from one colour', () {
      const material = SpriteStackMaterial(front: Color(0xFF808080));

      expect(material.topColor, isNot(material.front));
      expect(material.sideColor, isNot(material.front));
      expect(material.backColor, isNot(material.front));

      // Lighter top, darker side, darkest back — the front keeps its alpha.
      expect(material.topColor.r, greaterThan(material.front.r));
      expect(material.sideColor.r, lessThan(material.front.r));
      expect(material.backColor.r, lessThan(material.sideColor.r));
      expect(material.topColor.a, material.front.a);
    });

    test('explicit faces win over the derived ones', () {
      const material = SpriteStackMaterial(
        front: Color(0xFF808080),
        top: Color(0xFF00FF00),
        side: Color(0xFF0000FF),
        back: Color(0xFFFF0000),
      );

      expect(material.topColor, const Color(0xFF00FF00));
      expect(material.sideColor, const Color(0xFF0000FF));
      expect(material.backColor, const Color(0xFFFF0000));
    });
  });

  group('SpriteStack.box', () {
    test('splits the strip into height slices of width x depth', () async {
      final stack = await SpriteStack.box(
        width: 6,
        depth: 4,
        height: 3,
        material: const SpriteStackMaterial(front: Color(0xFFB07A4A)),
      );

      expect(stack.sliceCount, 3);
      expect(stack.sliceWidth, 6);
      expect(stack.sliceHeight, 4);
      expect(stack.frameCount, 1);
      expect(stack.rgbaPixels!.length, 3 * 6 * 4 * 4);

      stack.dispose();
    });

    test('paints front, side, back and top faces', () async {
      const material = SpriteStackMaterial(
        front: Color(0xFFB07A4A),
        top: Color(0xFF00FF00),
        side: Color(0xFF0000FF),
        back: Color(0xFFFF0000),
      );
      final stack = await SpriteStack.box(
        width: 6,
        depth: 4,
        height: 3,
        material: material,
      );

      // The near row of a body slice is the face looking at the camera.
      expect(
        _pixel(stack, slice: 0, x: 2, y: 3),
        const Color(0xFFB07A4A),
      );
      // Left and right edges are the sides.
      expect(
        _pixel(stack, slice: 0, x: 0, y: 1),
        const Color(0xFF0000FF),
      );
      expect(
        _pixel(stack, slice: 0, x: 5, y: 1),
        const Color(0xFF0000FF),
      );
      // The far row is the back.
      expect(
        _pixel(stack, slice: 0, x: 2, y: 0),
        const Color(0xFFFF0000),
      );
      // Inside the shape a cell takes the nearest face's colour: one step
      // behind the front row that is the front, closer to the back it is the
      // back. Nothing leaks a different colour at grazing angles.
      expect(
        _pixel(stack, slice: 0, x: 2, y: 2),
        const Color(0xFFB07A4A),
      );
      expect(
        _pixel(stack, slice: 0, x: 2, y: 1),
        const Color(0xFFFF0000),
      );
      // The whole top slice is the top face.
      expect(
        _pixel(stack, slice: 2, x: 2, y: 1),
        const Color(0xFF00FF00),
      );
      expect(
        _pixel(stack, slice: 2, x: 0, y: 0),
        const Color(0xFF00FF00),
      );

      stack.dispose();
    });

    test('leaves the cells the plan does not cover transparent', () async {
      // A 3 x 3 plan with the centre missing.
      final mask =
          Uint8List.fromList([255, 255, 255, 255, 0, 255, 255, 255, 255]);
      final plan = SpriteStackPlan.fromMask(mask, width: 3, depth: 3);
      final stack = await SpriteStack.extrude(
        plan,
        height: 2,
        material: const SpriteStackMaterial(front: Color(0xFFB07A4A)),
      );

      expect(_pixel(stack, slice: 0, x: 1, y: 1).a, 0);
      expect(_pixel(stack, slice: 1, x: 1, y: 1).a, 0);
      expect(_pixel(stack, slice: 0, x: 0, y: 1).a, 1);
      expect(
        stack.footprintMaskFor()![1 * 3 + 1],
        0,
        reason: 'the hole is in the ground shadow too',
      );
      expect(stack.footprintMaskFor()![1 * 3 + 0], 255);

      stack.dispose();
    });

    test('a single slice is all top face', () async {
      const material = SpriteStackMaterial(
        front: Color(0xFFB07A4A),
        top: Color(0xFF00FF00),
      );
      final stack = await SpriteStack.box(
        width: 4,
        depth: 2,
        height: 1,
        material: material,
      );

      expect(_pixel(stack, slice: 0, x: 1, y: 1), const Color(0xFF00FF00));
      expect(_pixel(stack, slice: 0, x: 1, y: 0), const Color(0xFF00FF00));

      stack.dispose();
    });

    test('frontPaint sees the column and the slice, topPaint the plan cell',
        () async {
      final stack = await SpriteStack.box(
        width: 4,
        depth: 2,
        height: 3,
        material: SpriteStackMaterial(
          front: const Color(0xFF000000),
          frontPaint: (x, z) => Color(0xFF000000 | (x << 16) | (z << 8)),
          topPaint: (x, y) => Color(0xFF000000 | (x << 16) | (y << 8)),
        ),
      );

      // Slice 1, near row, column 2.
      expect(
        _pixel(stack, slice: 1, x: 2, y: 1),
        const Color(0xFF020100),
      );
      // Slice 0, near row, column 3.
      expect(
        _pixel(stack, slice: 0, x: 3, y: 1),
        const Color(0xFF030000),
      );
      // Top slice, plan cell (2, 1).
      expect(
        _pixel(stack, slice: 2, x: 2, y: 1),
        const Color(0xFF020100),
      );

      stack.dispose();
    });

    test('sidePaint and backPaint see the plan axis and the slice', () async {
      final stack = await SpriteStack.box(
        width: 4,
        depth: 3,
        height: 3,
        material: SpriteStackMaterial(
          front: const Color(0xFF000000),
          sidePaint: (u, z) => Color(0xFF000000 | (u << 16) | (z << 8)),
          backPaint: (u, z) => Color(0xFF000000 | (u << 16) | (z << 8)),
        ),
      );

      // Side: slice 1, column 0, plan row 1 -> sidePaint(y: 1, z: 1).
      expect(_pixel(stack, slice: 1, x: 0, y: 1), const Color(0xFF010100));
      // Back: slice 1, plan cell (2, 0) -> backPaint(x: 2, z: 1).
      expect(_pixel(stack, slice: 1, x: 2, y: 0), const Color(0xFF020100));

      stack.dispose();
    });

    test('footprint and volume follow the plan', () async {
      final stack = await SpriteStack.box(
        width: 5,
        depth: 3,
        height: 4,
        material: const SpriteStackMaterial(front: Color(0xFFB07A4A)),
      );

      expect(stack.footprintFor(), const Rect.fromLTRB(0, 0, 5, 3));

      final volume = SpriteStackVolume.fromPixels(
        stack.rgbaPixels!,
        sliceWidth: stack.sliceWidth,
        sliceHeight: stack.sliceHeight,
        sliceCount: stack.sliceCount,
      );
      expect(volume.width, 5);
      expect(volume.depth, 3);
      expect(volume.height, 4);
      expect(volume.solidVoxelCount, 5 * 3 * 4);

      stack.dispose();
    });

    test('rejects a non-positive height or an empty plan', () async {
      const material = SpriteStackMaterial(front: Color(0xFFB07A4A));

      await expectLater(
        SpriteStack.box(width: 4, depth: 2, height: 0, material: material),
        throwsArgumentError,
      );
      await expectLater(
        SpriteStack.extrude(
          SpriteStackPlan.fromMask(Uint8List(4), width: 2, depth: 2),
          height: 2,
          material: material,
        ),
        throwsArgumentError,
      );
    });
  });

  group('SpriteStack.cylinder', () {
    test('rounds the footprint and keeps the corners empty', () async {
      final stack = await SpriteStack.cylinder(
        width: 8,
        depth: 8,
        height: 2,
        material: const SpriteStackMaterial(front: Color(0xFFB07A4A)),
      );

      expect(stack.sliceWidth, 8);
      expect(stack.sliceHeight, 8);
      expect(_pixel(stack, slice: 1, x: 0, y: 0).a, 0);
      expect(_pixel(stack, slice: 1, x: 7, y: 7).a, 0);
      expect(_pixel(stack, slice: 1, x: 4, y: 4).a, 1);
      expect(_pixel(stack, slice: 0, x: 4, y: 6).a, 1);

      stack.dispose();
    });
  });

  group('SpriteStack.fromPixels', () {
    test('keeps the pixels it was given', () async {
      final pixels = Uint8List(4 * 2 * 4);
      for (var i = 0; i < pixels.length; i += 4) {
        pixels[i] = 10;
        pixels[i + 1] = 20;
        pixels[i + 2] = 30;
        pixels[i + 3] = 255;
      }

      final stack = await SpriteStack.fromPixels(
        pixels,
        width: 4,
        height: 2,
        sliceCount: 2,
      );

      expect(stack.sliceCount, 2);
      expect(stack.sliceWidth, 2);
      expect(stack.sliceHeight, 2);
      expect(identical(stack.rgbaPixels, pixels), isTrue);
      expect(_pixel(stack, slice: 0, x: 0, y: 0), const Color(0xFF0A141E));

      stack.dispose();
    });

    test('validates the buffer and the slice count', () async {
      await expectLater(
        SpriteStack.fromPixels(
          Uint8List(8),
          width: 4,
          height: 2,
          sliceCount: 2,
        ),
        throwsArgumentError,
      );
      await expectLater(
        SpriteStack.fromPixels(
          Uint8List(4 * 2 * 4),
          width: 4,
          height: 2,
          sliceCount: 3,
        ),
        throwsArgumentError,
      );
    });
  });
}

/// The colour of one pixel of the strip, in stack coordinates.
Color _pixel(
  SpriteStack stack, {
  required int slice,
  required int x,
  required int y,
  int frame = 0,
}) {
  final pixels = stack.rgbaPixels!;
  final stripWidth = stack.sliceCount * stack.sliceWidth;
  final at = ((frame * stack.sliceHeight + y) * stripWidth +
          slice * stack.sliceWidth +
          x) *
      4;
  return Color.fromARGB(
    pixels[at + 3],
    pixels[at],
    pixels[at + 1],
    pixels[at + 2],
  );
}
