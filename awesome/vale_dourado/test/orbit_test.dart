import 'dart:math';
import 'dart:ui';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vale_dourado/orbit.dart';

void main() {
  const view = Size(768, 512);
  test('Uma largura de arraste completa uma órbita', () {
    final orbit = Orbit();
    for (int i = 0; i < 96; i++) {
      orbit.drag(const Offset(8, 0), view);
    }
    expect(orbit.yaw, closeTo(2 * pi, 1e-8));
    expect(orbit.target, Offset.zero);
  });
  test('Pan respeita rotação, zoom e inclinação', () {
    final orbit = Orbit()
      ..yaw = pi / 2
      ..zoom = 2;
    orbit.drag(const Offset(40, 10), view, pan: true);
    expect(orbit.target.dx, closeTo(-10, .01));
    expect(orbit.target.dy, closeTo(-20, .01));
  });
  test('Limites e retorno à composição inicial', () {
    final orbit = Orbit()
      ..magnify(500)
      ..drag(const Offset(30, -1800), view);
    expect(orbit.zoom, 4);
    expect(orbit.pitch, greaterThan(0));
    orbit.reset();
    expect(orbit.scale(view), 1);
    expect(orbit.pitch, pi / 6);
    expect(orbit.yaw, 0);
  });
  test('Todo objeto tem um modelo e a composição tem dois vagões', () {
    final plan = jsonDecode(File('assets/village.json').readAsStringSync());
    final ids = (plan['objects'] as List).map((item) => item['stack']);
    expect(ids.toSet(), (plan['stacks'] as Map).keys.toSet());
    expect(ids.where((id) => id == 'train'), hasLength(2));
  });
}
