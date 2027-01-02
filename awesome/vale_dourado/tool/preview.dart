import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:vale_dourado/main.dart';
import 'package:vale_dourado/orbit.dart';

Future<void> main() async {
  final key = GlobalKey();
  final orbit = Orbit();
  runApp(
    RepaintBoundary(
      key: key,
      child: Diorama(orbit: orbit),
    ),
  );
  Future<void> shot(String name) async {
    await Future<void>.delayed(const Duration(milliseconds: 500));
    await WidgetsBinding.instance.endOfFrame;
    final surface =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await surface.toImage(pixelRatio: 1200 / surface.size.width);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await File('build/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  }

  for (int i = 0; i < 100 && orbit.dirty; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  if (const bool.fromEnvironment('WALK')) {
    final box =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final size = box.size;
    void send(PointerEvent e) => GestureBinding.instance.handlePointerEvent(e);
    final start = Offset(size.width / 2 + 20, size.height - 32);
    send(PointerDownEvent(pointer: 1, position: start));
    send(PointerUpEvent(pointer: 1, position: start));
    await shot('nina');
    final pad = Offset(38, size.height - 80);
    send(PointerDownEvent(pointer: 2, position: pad));
    await shot('step');
    send(PointerUpEvent(pointer: 2, position: pad));
    await shot('rest');
    exit(0);
  }
  await shot('valley');
  for (int i = 0; i < 96; i++) {
    orbit.drag(const Offset(8, 0), const Size(768, 512));
    await WidgetsBinding.instance.endOfFrame;
  }
  orbit
    ..yaw = 3.58
    ..pitch = .64
    ..zoom = .52
    ..dirty = true;
  await shot('reverse');
  orbit
    ..yaw = .57
    ..target = const Offset(211, -196)
    ..zoom = 2
    ..dirty = true;
  await shot('station');
  exit(0);
}
