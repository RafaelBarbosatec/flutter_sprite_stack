import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:vale_dourado/walk.dart';

void main() {
  final data = jsonDecode(File('assets/village.json').readAsStringSync());
  final paths = Paths(data['objects']);
  test('A praça está livre e a estação bloqueia a caminhada', () {
    final w = Walk(paths);
    expect(paths.allows(w.position), isTrue);
    for (int i = 0; i < 120; i++) {
      w.tick(1 / 60, const Offset(0, -1), true);
    }
    expect(w.position.dy, inInclusiveRange(-246, -232));
    expect(w.frame, 0);
    expect(paths.allows(w.position), isTrue);
  });
  test('A saída à esquerda passa entre o banco e o guarda-sol', () {
    final w = Walk(paths);
    for (int i = 0; i < 55; i++) {
      w.tick(1 / 60, const Offset(-1, 0), false);
    }
    expect(w.position.dx, lessThan(160));
    expect(w.yaw, 0);
    w.recenter();
    for (int i = 0; i < 80; i++) {
      w.tick(1 / 60, Offset.zero, false);
    }
    expect(w.settling, isFalse);
    expect(w.heading, closeTo(w.yaw, .001));
    w.look(const Offset(50, 0), const Size(400, 500));
    final angle = w.yaw;
    w.tick(1 / 60, Offset.zero, false);
    expect(w.yaw, angle);
  });
  test('A ponte dá passagem sobre o rio, com corrimão e subida', () {
    const mid = Offset(-66, -190);
    final right = Offset(cos(.13), sin(.13));
    final a = mid - right * 50, b = mid + right * 50;
    expect(paths.allows(a), isTrue);
    expect(paths.allows(b), isTrue);
    expect(paths.elevation(mid), greaterThan(paths.elevation(a)));
    expect((paths.move(a, b - a) - b).distance, lessThan(.01));
    expect(paths.allows(mid + Offset(-right.dy, right.dx) * 19), isFalse);
    expect(paths.allows(const Offset(-244, 292)), isFalse);
  });
  test('Segurar a direção não faz a câmera girar em círculos', () {
    final w = Walk(paths);
    for (int i = 0; i < 90; i++) {
      w.tick(1 / 60, const Offset(1, 0), false);
    }
    expect(w.yaw, 0);
    expect(w.heading, closeTo(-pi / 2, .015));
    expect(w.position.dx, greaterThan(Walk.spawn.dx + 50));
    expect(w.position.dy, closeTo(Walk.spawn.dy, .01));
    expect(w.frame, inInclusiveRange(1, 8));
    w.tick(1 / 60, Offset.zero, false);
    expect(w.frame, 0);
  });
  test('A câmera acompanha a posição e mantém espaço à frente', () {
    final w = Walk(paths);
    for (final size in [const Size(1280, 720), const Size(400, 900)]) {
      final delta = w.target(size) - w.position;
      expect(
        delta.dy * w.scale(size) * sin(w.pitch),
        closeTo(size.height * .12, .01),
      );
    }
    expect(paths.allows(const Offset(450, 0)), isFalse);
  });
}
