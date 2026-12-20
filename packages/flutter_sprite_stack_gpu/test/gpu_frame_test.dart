import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_sprite_stack_gpu/flutter_sprite_stack_gpu.dart';
import 'package:flutter_test/flutter_test.dart';

Future<ui.Image> _image(Color color) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawRect(
    const Rect.fromLTWH(0, 0, 4, 4),
    Paint()..color = color,
  );
  return recorder.endRecording().toImage(4, 4);
}

Widget _wrap(Widget child) => Directionality(
      textDirection: TextDirection.ltr,
      child: Center(child: SizedBox(width: 16, height: 16, child: child)),
    );

void main() {
  testWidgets('paints the frame it is given', (tester) async {
    final frame = await _image(const Color(0xFFFF0000));
    await tester.pumpWidget(_wrap(SpriteStackGpuFrame(image: frame)));

    expect(find.byType(CustomPaint), findsOneWidget);
    expect(frame.debugDisposed, isFalse);
  });

  testWidgets('frees the frame it replaces once it has been painted',
      (tester) async {
    final first = await _image(const Color(0xFFFF0000));
    final second = await _image(const Color(0xFF00FF00));

    await tester.pumpWidget(_wrap(SpriteStackGpuFrame(image: first)));
    await tester.pumpWidget(_wrap(SpriteStackGpuFrame(image: second)));

    expect(first.debugDisposed, isTrue);
    expect(second.debugDisposed, isFalse);
  });

  testWidgets('frees the last frame when it goes away', (tester) async {
    final frame = await _image(const Color(0xFFFF0000));
    await tester.pumpWidget(_wrap(SpriteStackGpuFrame(image: frame)));
    expect(frame.debugDisposed, isFalse);

    await tester.pumpWidget(_wrap(const SizedBox.expand()));
    expect(frame.debugDisposed, isTrue);
  });

  testWidgets('shows the placeholder while there is no frame', (tester) async {
    await tester.pumpWidget(
      _wrap(
        const SpriteStackGpuFrame(
          image: null,
          placeholder: Text('waiting'),
        ),
      ),
    );
    expect(find.text('waiting'), findsOneWidget);
    expect(find.byType(CustomPaint), findsNothing);
  });

  testWidgets('keeps the image when the same frame is passed again',
      (tester) async {
    final frame = await _image(const Color(0xFFFF0000));
    await tester.pumpWidget(_wrap(SpriteStackGpuFrame(image: frame)));
    await tester.pumpWidget(_wrap(SpriteStackGpuFrame(image: frame)));
    expect(frame.debugDisposed, isFalse);
  });
}
