import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_test/flutter_test.dart';

/// Strip where every slice carries a white notch at a different place, so the
/// render changes when the stack rotates (a solid block would look identical at
/// every angle).
Future<ui.Image> _notchedStrip({int slices = 8, int w = 10, int h = 10}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final slab = Paint()..color = const Color(0xFF2255AA);
  final notch = Paint()..color = const Color(0xFFFFFFFF);

  for (var i = 0; i < slices; i++) {
    canvas.drawRect(
      Rect.fromLTWH(i * w.toDouble(), 0, w.toDouble(), h.toDouble()),
      slab,
    );
    canvas.drawRect(
      Rect.fromLTWH(i * w + (i % 8).toDouble(), 2, 2, 2),
      notch,
    );
  }

  final picture = recorder.endRecording();
  final image = await picture.toImage(slices * w, h);
  picture.dispose();
  return image;
}

/// Bounding box of the non-transparent pixels of a captured frame.
Rect _opaqueBounds(Uint8List bytes, int width, int height) {
  var minX = width;
  var minY = height;
  var maxX = -1;
  var maxY = -1;

  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      if (bytes[(y * width + x) * 4 + 3] > 8) {
        if (x < minX) minX = x;
        if (x > maxX) maxX = x;
        if (y < minY) minY = y;
        if (y > maxY) maxY = y;
      }
    }
  }
  return Rect.fromLTRB(
    minX.toDouble(),
    minY.toDouble(),
    maxX.toDouble(),
    maxY.toDouble(),
  );
}

Future<Uint8List> _capture(WidgetTester tester, GlobalKey key) async {
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await tester.runAsync(() => boundary.toImage());
  final data = await tester.runAsync(
    () => image!.toByteData(format: ui.ImageByteFormat.rawRgba),
  );
  return data!.buffer.asUint8List();
}

Widget _host(GlobalKey key, Widget child) {
  return Directionality(
    textDirection: TextDirection.ltr,
    child: Center(
      child: RepaintBoundary(
        key: key,
        child: SizedBox(width: 200, height: 200, child: child),
      ),
    ),
  );
}

void main() {
  testWidgets('centres the body in its box', (tester) async {
    final image = await tester.runAsync(() => _notchedStrip());
    final stack = SpriteStack.fromImage(image!, sliceCount: 8);
    addTearDown(stack.dispose);

    final key = GlobalKey();
    await tester.pumpWidget(
      _host(
        key,
        SpriteStackWidget(
            stack: stack, scale: 4, shadow: SpriteStackShadowMode.none),
      ),
    );
    await tester.pump();
    // Give the silhouette measurement (a real `toImage`) a chance to land.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 60)),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);

    final bounds = _opaqueBounds(await _capture(tester, key), 200, 200);
    expect(bounds.isEmpty, isFalse, reason: 'nothing was painted');
    expect(bounds.center.dy, closeTo(100, 8));
    expect(bounds.center.dx, closeTo(100, 8));
  });

  testWidgets('spin rotates the stack, and zero spin keeps it still',
      (tester) async {
    final image = await tester.runAsync(() => _notchedStrip());
    final stack = SpriteStack.fromImage(image!, sliceCount: 8);
    addTearDown(stack.dispose);

    final spinning = GlobalKey();
    await tester.pumpWidget(
      _host(
        spinning,
        SpriteStackWidget(
            stack: stack,
            scale: 4,
            spin: 2,
            shadow: SpriteStackShadowMode.none),
      ),
    );
    await tester.pump();
    final first = await _capture(tester, spinning);

    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    final second = await _capture(tester, spinning);

    expect(first, isNot(equals(second)), reason: 'the stack did not spin');

    final still = GlobalKey();
    await tester.pumpWidget(
      _host(
        still,
        SpriteStackWidget(
            stack: stack, scale: 4, shadow: SpriteStackShadowMode.none),
      ),
    );
    await tester.pump();
    final before = await _capture(tester, still);
    await tester.pump(const Duration(milliseconds: 400));
    final after = await _capture(tester, still);

    expect(before, equals(after), reason: 'a still stack should not change');
  });

  testWidgets('spin can pause and resume on the same widget state',
      (tester) async {
    final image = await tester.runAsync(() => _notchedStrip());
    final stack = SpriteStack.fromImage(image!, sliceCount: 8);
    addTearDown(stack.dispose);
    final key = GlobalKey();
    Future<void> spin(double speed) async {
      await tester.pumpWidget(_host(
          key,
          SpriteStackWidget(
            stack: stack,
            scale: 4,
            spin: speed,
            shadow: SpriteStackShadowMode.none,
          )));
      await tester.pump();
      expect(tester.takeException(), isNull);
    }

    await spin(2);
    await tester.pump(const Duration(milliseconds: 300));
    await spin(0);
    final paused = await _capture(tester, key);
    await tester.pump(const Duration(seconds: 1));
    expect(await _capture(tester, key), equals(paused));
    await spin(2);
    expect(await _capture(tester, key), equals(paused));
    await tester.pump(const Duration(milliseconds: 400));
    expect(await _capture(tester, key), isNot(equals(paused)));
  });

  testWidgets('center: false keeps the natural bottom anchor', (tester) async {
    final image = await tester.runAsync(() => _notchedStrip());
    final stack = SpriteStack.fromImage(image!, sliceCount: 8);
    addTearDown(stack.dispose);

    final key = GlobalKey();
    await tester.pumpWidget(
      _host(
        key,
        SpriteStackWidget(
          stack: stack,
          scale: 4,
          shadow: SpriteStackShadowMode.none,
          center: false,
        ),
      ),
    );
    await tester.pump();

    final bounds = _opaqueBounds(await _capture(tester, key), 200, 200);
    expect(bounds.bottom, closeTo(200, 2));
  });

  testWidgets('swapping in a new stack of the same body does not lift it',
      (tester) async {
    // A strip with transparent padding above a short body: the slice-box
    // height (`heightFor`) is much bigger than the painted body, so falling
    // back to it moves the lift for as long as the new stack is unmeasured.
    Future<ui.Image> paddedStrip() async {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      final paint = Paint()..color = const Color(0xFF2255AA);
      for (var i = 0; i < 6; i++) {
        canvas.drawRect(Rect.fromLTWH(i * 10.0, 14, 10, 6), paint);
      }
      final picture = recorder.endRecording();
      final image = await picture.toImage(60, 20);
      picture.dispose();
      return image;
    }

    final imageA = await tester.runAsync(paddedStrip);
    final imageB = await tester.runAsync(paddedStrip);
    final stackA = SpriteStack.fromImage(imageA!, sliceCount: 6);
    final stackB = SpriteStack.fromImage(imageB!, sliceCount: 6);
    addTearDown(stackA.dispose);
    addTearDown(stackB.dispose);

    SpriteStackPainter painterOf(GlobalKey key) => tester
        .widget<CustomPaint>(
          find.descendant(
              of: find.byKey(key), matching: find.byType(CustomPaint)),
        )
        .painter! as SpriteStackPainter;

    final key = GlobalKey();
    await tester.pumpWidget(
      _host(
          key,
          SpriteStackWidget(
              stack: stackA, scale: 4, shadow: SpriteStackShadowMode.none)),
    );
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 60)),
    );
    await tester.pump();

    final settled = painterOf(key).offset;

    // A palette swap hands the widget a brand new stack instance (the
    // recoloured copy). Its height has not been measured yet.
    await tester.pumpWidget(
      _host(
          key,
          SpriteStackWidget(
              stack: stackB, scale: 4, shadow: SpriteStackShadowMode.none)),
    );
    await tester.pump();
    final whileMeasuring = painterOf(key).offset;

    expect(
      whileMeasuring,
      settled,
      reason: 'the body must not jump while the new stack is measured',
    );

    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 60)),
    );
    await tester.pump();
    expect(painterOf(key).offset, settled);
    expect(tester.takeException(), isNull);
  });
}
