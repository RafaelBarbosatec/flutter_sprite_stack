import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_sprite_stack_gpu_example/village.dart';
import 'package:flutter_test/flutter_test.dart';

/// Steps the walker for [seconds] at a fixed 60 Hz, holding [direction].
void walk(VillageWalker walker, Offset direction, double seconds) {
  const dt = 1 / 60;
  final steps = (seconds / dt).round();
  for (var i = 0; i < steps; i++) {
    walker.step(dt, direction: direction);
  }
}

/// Height of a prop's art, in art pixels: the slice counts of the example's
/// stacks.
double heightOf(VillagePropKind kind) => switch (kind) {
      VillagePropKind.house => 29,
      VillagePropKind.tree => 43,
      VillagePropKind.rock => 15,
      VillagePropKind.tuft => 8,
    };

void main() {
  test('every prop stands on the terrain and clear of the water', () {
    for (final prop in villageProps) {
      expect(prop.position.dx.abs(), lessThan(kVillageHalf));
      expect(prop.position.dy.abs(), lessThan(kVillageHalf));
      if (prop.kind == VillagePropKind.tuft) continue;
      final width = switch (prop.kind) {
        VillagePropKind.house => 48 * prop.scale * 0.72,
        VillagePropKind.tree => 13 * prop.scale,
        VillagePropKind.rock => 18 * prop.scale,
        VillagePropKind.tuft => 0.0,
      };
      final height =
          prop.kind == VillagePropKind.rock ? 16 * prop.scale : width;
      final rect = Rect.fromCenter(
        center: prop.position,
        width: width,
        height: height,
      );
      for (final water in kVillageWaterSolids) {
        expect(
          rect.overlaps(water),
          isFalse,
          reason: '${prop.kind.name} at ${prop.position} overlaps water $water',
        );
      }
    }
  });

  test('the houses all face the same way, square with the world axes', () {
    for (final prop in villageProps.where(
      (prop) => prop.kind == VillagePropKind.house,
    )) {
      expect(prop.yaw, 0, reason: '${prop.position} is turned');
    }
  });

  test('every floor patch fits the ground extent the scene emits', () {
    final extent = Rect.fromCircle(center: Offset.zero, radius: 240);
    for (final patch in villagePatches) {
      expect(extent.contains(patch.rect.topLeft), isTrue);
      expect(extent.contains(patch.rect.bottomRight), isTrue);
    }
  });

  test('tufts only grow on grass and clear of the solid props', () {
    final tufts = villageProps
        .where((prop) => prop.kind == VillagePropKind.tuft)
        .toList();
    expect(tufts, isNotEmpty);
    for (final tuft in tufts) {
      final ground = villageGroundAt(tuft.position.dx, tuft.position.dy);
      expect(kVillageGrass.contains(ground), isTrue,
          reason: '$tuft on $ground');
      for (final solid in villageSolids) {
        expect(solid.inflate(3).contains(tuft.position), isFalse);
      }
    }
  });

  test('the hero spawns on a free patch inside the walk bounds', () {
    expect(kVillageWalkBounds.contains(kVillageHeroSpawn), isTrue);
    for (final solid in villageSolids) {
      expect(
          solid.inflate(VillageWalker.bodyRadius).contains(kVillageHeroSpawn),
          isFalse);
    }
  });

  test('a direction turns the hero to face it and walks it that way', () {
    final walker = VillageWalker(solids: const <Rect>[]);
    walker.step(1, direction: const Offset(1, 0));
    expect(walker.walking, isTrue);
    expect(walker.yaw, closeTo(-math.pi / 2, 1e-9));
    expect(walker.position.dx,
        closeTo(kVillageHeroSpawn.dx + VillageWalker.speed, 1e-6));
    expect(walker.position.dy, closeTo(kVillageHeroSpawn.dy, 1e-6));

    // The art faces +Y at yaw 0, so this direction walks along +X.
    final forward = SpriteStackFollowCamera.forwardOf(walker.yaw);
    expect(forward.x, closeTo(1, 1e-9));
    expect(forward.y, closeTo(0, 1e-9));

    walker.step(1, direction: Offset.zero);
    expect(walker.walking, isFalse);
    expect(walker.position.dx,
        closeTo(kVillageHeroSpawn.dx + VillageWalker.speed, 1e-6));
  });

  test('the chase controls walk along the facing and steer like the car', () {
    final walker = VillageWalker(solids: const <Rect>[])..yaw = 0; // faces +Y

    walker.step(1, forward: 1);
    expect(walker.walking, isTrue);
    expect(walker.position.dy,
        closeTo(kVillageHeroSpawn.dy + VillageWalker.speed, 1e-6));
    expect(walker.position.dx, closeTo(kVillageHeroSpawn.dx, 1e-6));

    walker.reset();
    walker.yaw = 0;
    walker.step(1, turn: 1); // right turns the yaw down
    expect(walker.yaw, closeTo(-VillageWalker.turnRate, 1e-9));
    expect(walker.walking, isFalse);
    expect(walker.position, kVillageHeroSpawn);

    walker.reset();
    walker.yaw = 0;
    walker.step(1, forward: -1);
    expect(
      walker.position.dy,
      closeTo(
        kVillageHeroSpawn.dy -
            VillageWalker.speed * VillageWalker.reverseFactor,
        1e-6,
      ),
    );
  });

  test('the hero crosses the river on the bridges but stops at the water', () {
    final across = VillageWalker(solids: villageSolids)
      ..position = const Offset(90, 118);
    walk(across, const Offset(1, 0), 1.6);
    expect(across.position.dx, greaterThan(150),
        reason: 'the upper bridge is open to the hero');

    final blocked = VillageWalker(solids: villageSolids)
      ..position = const Offset(90, 85);
    walk(blocked, const Offset(1, 0), 1.0);
    expect(
      blocked.position.dx,
      closeTo(118 - VillageWalker.bodyRadius, 0.5),
      reason: 'the water west of the upper stretch stops the hero',
    );
  });

  test('the walk bounds hold the hero on the terrain', () {
    final walker = VillageWalker(solids: const <Rect>[]);
    walk(walker, const Offset(1, 0), 6);
    expect(walker.position.dx, kVillageWalkBounds.right);
    walk(walker, const Offset(-1, 0), 12);
    expect(walker.position.dx, kVillageWalkBounds.left);
  });

  test('the overview camera fits the whole diorama in a 256 px target', () {
    final scene = SpriteStackScene(
      camera: SpriteStackCamera.orbit(
        yaw: kVillageOverviewYaw,
        pitch: kVillageOverviewPitch,
        distance: kVillageOverviewDistance,
        target: kVillageTarget,
      ),
      zoom: kVillageOverviewZoom,
    );
    const size = Size(256, 256);
    final points = <SpriteStackPoint>[
      for (final x in <double>[-kVillageHalf, kVillageHalf])
        for (final y in <double>[-kVillageHalf, kVillageHalf])
          SpriteStackPoint(x, y, 0),
      for (final prop in villageProps)
        SpriteStackPoint(
          prop.position.dx,
          prop.position.dy,
          prop.scale * heightOf(prop.kind),
        ),
      SpriteStackPoint(
        kVillageHeroSpawn.dx,
        kVillageHeroSpawn.dy,
        kVillageHeroScale * 30,
      ),
    ];
    for (final point in points) {
      final screen = scene.projectPoint(point, size);
      expect(screen, isNotNull, reason: 'behind the camera: $point');
      expect(screen!.dx, inInclusiveRange(2, 254), reason: '$point -> $screen');
      expect(screen.dy, inInclusiveRange(2, 254), reason: '$point -> $screen');
    }
  });
}
