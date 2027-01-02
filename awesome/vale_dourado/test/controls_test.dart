import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:vale_dourado/walk.dart';

void main() {
  final paths = Paths(
    jsonDecode(File('assets/village.json').readAsStringSync())['objects'],
  );
  test('Trocar A por W sem parar segue o alto da tela', () {
    // Start south of the tracks. The station plaza has a parasol exactly
    // where this change of direction would otherwise hit its corner.
    final w = Walk(paths)..position = const Offset(197, -340);
    for (int i = 0; i < 60; i++) {
      w.tick(1 / 60, const Offset(-1, 0), false);
    }
    final p = w.position;
    final yaw = w.yaw;
    for (int i = 0; i < 6; i++) {
      w.tick(1 / 60, const Offset(0, -1), false);
    }
    final d = w.position - p;
    expect(d.dx * cos(yaw) + d.dy * sin(yaw), closeTo(0, .05));
    expect(-d.dx * sin(yaw) + d.dy * cos(yaw), greaterThan(2));
  });
  test('Controle analógico permite deslocamentos curtos e parada imediata', () {
    final w = Walk(paths)..stick = const Offset(.1, .02);
    w.tick(.05, Offset.zero, false);
    expect(w.position, Walk.spawn);
    w.stick = const Offset(.02, -.5);
    for (int i = 0; i < 30; i++) {
      w.tick(1 / 60, Offset.zero, false);
    }
    final p = w.position;
    expect(p.dx, Walk.spawn.dx);
    expect(p.dy - Walk.spawn.dy, inInclusiveRange(4, 10));
    w.stick = Offset.zero;
    w.tick(.05, Offset.zero, false);
    expect(w.position, p);
  });
  test('Girar durante o movimento atualiza a direção no mesmo quadro', () {
    final w = Walk(paths);
    w.tick(.02, const Offset(0, -1), false);
    w.look(const Offset(100, 0), const Size(280, 400));
    final p = w.position;
    w.tick(.02, const Offset(0, -1), false);
    expect(w.position.dx, lessThan(p.dx));
    expect(w.position.dy, closeTo(p.dy, .001));
  });
  test('Uma diagonal desliza ao longo da fachada inclinada', () {
    const center = Offset(189, -202);
    final normal = Offset(sin(-.13), -cos(-.13));
    final tangent = Offset(cos(-.13), sin(-.13));
    final start = center + normal * 37;
    final end = paths.move(start, (tangent - normal) * 12);
    expect(paths.allows(end), isTrue);
    expect(end.dx - start.dx, greaterThan(10));
    expect(
      (end - center).dx * normal.dx + (end - center).dy * normal.dy,
      greaterThan(36),
    );
  });
}
