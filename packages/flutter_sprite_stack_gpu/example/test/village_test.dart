import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';
import 'dart:ui' as ui;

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

/// The solid rectangle a prop stands on, mirroring [villageSolids].
Rect bodyOf(VillageProp prop) {
  final (width, height) = switch (prop.kind) {
    VillagePropKind.house => (48 * prop.scale * 0.72, 48 * prop.scale * 0.72),
    VillagePropKind.tree => (13 * prop.scale, 13 * prop.scale),
    VillagePropKind.rock => (18 * prop.scale, 16 * prop.scale),
    VillagePropKind.tuft => (0.0, 0.0),
  };
  return Rect.fromCenter(
    center: prop.position,
    width: width,
    height: height,
  );
}

void main() {
  test('every prop stands on the terrain and clear of the water', () {
    for (final prop in villageProps) {
      expect(prop.position.dx.abs(), lessThan(kVillageHalf));
      expect(prop.position.dy.abs(), lessThan(kVillageHalf));
      if (prop.kind == VillagePropKind.tuft) continue;
      final body = bodyOf(prop);
      for (final water in kVillageWaterSolids) {
        expect(
          body.overlaps(water),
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
    final extent = Rect.fromCircle(
      center: Offset.zero,
      radius: kVillageHalf + 40,
    );
    for (final patch in villagePatches) {
      expect(extent.contains(patch.rect.topLeft), isTrue);
      expect(extent.contains(patch.rect.bottomRight), isTrue);
    }
  });

  test('tufts only grow on grass and clear of the solid props', () {
    final tufts = villageProps
        .where((prop) => prop.kind == VillagePropKind.tuft)
        .toList();
    expect(tufts, hasLength(72));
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
        isFalse,
      );
    }
  });

  test('a direction turns the hero to face it and walks it that way', () {
    final walker = VillageWalker(solids: const <Rect>[]);
    walker.step(1, direction: const Offset(1, 0));
    expect(walker.walking, isTrue);
    expect(walker.yaw, closeTo(-math.pi / 2, 1e-9));
    expect(
      walker.position.dx,
      closeTo(kVillageHeroSpawn.dx + VillageWalker.speed, 1e-6),
    );
    expect(walker.position.dy, closeTo(kVillageHeroSpawn.dy, 1e-6));

    // The art faces +Y at yaw 0, so this direction walks along +X.
    final forward = SpriteStackFollowCamera.forwardOf(walker.yaw);
    expect(forward.x, closeTo(1, 1e-9));
    expect(forward.y, closeTo(0, 1e-9));

    walker.step(1, direction: Offset.zero);
    expect(walker.walking, isFalse);
    expect(
      walker.position.dx,
      closeTo(kVillageHeroSpawn.dx + VillageWalker.speed, 1e-6),
    );
  });

  test('the chase controls walk along the facing and steer like the car', () {
    final walker = VillageWalker(solids: const <Rect>[])..yaw = 0; // faces +Y

    walker.step(1, forward: 1);
    expect(walker.walking, isTrue);
    expect(
      walker.position.dy,
      closeTo(kVillageHeroSpawn.dy + VillageWalker.speed, 1e-6),
    );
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
      ..position = const Offset(120, 160);
    walk(across, const Offset(1, 0), 1.6);
    expect(
      across.position.dx,
      greaterThan(220),
      reason: 'the upper bridge is open to the hero',
    );

    final blocked = VillageWalker(solids: villageSolids)
      ..position = const Offset(120, 70);
    walk(blocked, const Offset(1, 0), 1.0);
    expect(
      blocked.position.dx,
      closeTo(142 - VillageWalker.bodyRadius, 0.5),
      reason: 'the water west of the middle stretch stops the hero',
    );
  });

  test('the walk bounds hold the hero on the terrain', () {
    final walker = VillageWalker(solids: const <Rect>[]);
    walk(walker, const Offset(1, 0), 6);
    expect(walker.position.dx, kVillageWalkBounds.right);
    walk(walker, const Offset(-1, 0), 12);
    expect(walker.position.dx, kVillageWalkBounds.left);
  });

  test('the render target follows the window shape', () {
    expect(villageTargetSize(const Size(400, 400)), const Size(256, 256));
    expect(villageTargetSize(const Size(800, 400)), const Size(512, 256));
    expect(villageTargetSize(const Size(400, 800)), const Size(256, 512));
    expect(villageTargetSize(const Size(1000, 400)), const Size(512, 205));
    expect(villageTargetSize(Size.zero), const Size(256, 256));
  });

  test('the overview camera fits the whole town in any target shape and yaw',
      () {
    for (final size in <Size>[
      const Size(256, 256),
      const Size(453, 256),
      const Size(256, 455),
      const Size(512, 240),
    ]) {
      for (final yaw in <double>[kVillageOverviewYaw, 0, 1.9, 3.4]) {
        final scene = SpriteStackScene(camera: SpriteStackCamera.orbit());
        final zoom = fitVillageOverview(scene, size, yaw: yaw);
        expect(scene.zoom, zoom);
        for (final point in villageOverviewPoints) {
          final screen = scene.projectPoint(point, size);
          expect(screen, isNotNull, reason: '$size: behind the camera $point');
          expect(
            screen!.dx,
            inInclusiveRange(2, size.width - 2),
            reason: '$size @ yaw $yaw: $point -> $screen',
          );
          expect(
            screen.dy,
            inInclusiveRange(2, size.height - 2),
            reason: '$size @ yaw $yaw: $point -> $screen',
          );
        }
      }
    }
  });

  test('the overview reads as a parallel projection: houses keep one shape',
      () {
    // The core scales a prop by `zoom * distance / depth` and takes its
    // elevation from the eye, so a short distance drew the near houses bigger
    // and with a steeper roof than the far ones — the same house leaning
    // differently depending on where it stood, and (with the chase camera)
    // changing as the hero walked past. The distance the fit solves keeps both
    // spreads under 1% across the whole town.
    final camera = SpriteStackCamera.orbit();
    final scene = SpriteStackScene(camera: camera);
    final zoom = fitVillageOverview(scene, const Size(256, 256));
    final basis = camera.basis;
    final focal = zoom * camera.distance;
    var minScale = double.infinity;
    var maxScale = 0.0;
    var minPitch = double.infinity;
    var maxPitch = 0.0;
    for (final prop in villageProps.where(
      (prop) => prop.kind == VillagePropKind.house,
    )) {
      final point = SpriteStackPoint(prop.position.dx, prop.position.dy, 0);
      final scale = focal / basis.depthOf(point);
      final horizontal = math.sqrt(
        math.pow(point.x - basis.eye.x, 2) + math.pow(point.y - basis.eye.y, 2),
      );
      final pitch = math.atan2(basis.eye.z - point.z, horizontal);
      minScale = math.min(minScale, scale);
      maxScale = math.max(maxScale, scale);
      minPitch = math.min(minPitch, pitch);
      maxPitch = math.max(maxPitch, pitch);
    }
    expect(maxScale / minScale, lessThan(1.01));
    expect(maxPitch - minPitch, lessThan(0.01));
  });

  test('only a sideways drag turns the town', () {
    expect(villageDraggedYaw(kVillageOverviewYaw, 0), kVillageOverviewYaw);
    expect(
      villageDraggedYaw(kVillageOverviewYaw, 100),
      closeTo(kVillageOverviewYaw - 100 * kVillageDragYawPerPixel, 1e-12),
    );
    // Dragging right turns the yaw down (the eye orbits the other way), and
    // dragging back the same amount lands where it started.
    final right = villageDraggedYaw(kVillageOverviewYaw, 40);
    expect(right, lessThan(kVillageOverviewYaw));
    expect(villageDraggedYaw(right, -40), closeTo(kVillageOverviewYaw, 1e-12));
  });

  test('a pinch scales the zoom factor within the town range', () {
    expect(villagePinchFactor(1, 1), 1);
    expect(villagePinchFactor(1, 2), 2);
    expect(villagePinchFactor(2, 0.5), 1);
    expect(villagePinchFactor(1, 10), kVillageMaxZoomFactor);
    expect(villagePinchFactor(1, 0.01), kVillageMinZoomFactor);
    // Past the clamp the factor stays put instead of drifting.
    expect(
      villagePinchFactor(kVillageMaxZoomFactor, 4),
      kVillageMaxZoomFactor,
    );
  });

  test('a pinch keeps the world point under the fingers in place', () {
    const size = Size(453, 256);
    final camera = SpriteStackCamera.orbit();
    final scene = SpriteStackScene(camera: camera);
    final fit = fitVillageOverview(scene, size);
    const focal = Offset(120, 90);
    final anchor = scene.groundPointAt(focal, size);
    expect(anchor, isNotNull);
    final world = anchor!;

    // Zoom in on the plaza: the point under the fingers must stay there while
    // the rest of the town grows around it.
    final zoom = fit * 2.5;
    for (var pass = 0; pass < 2; pass++) {
      scene.zoom = zoom;
      camera.target = villageTargetOnto(
        camera: camera,
        zoom: zoom,
        world: world,
        screen: focal,
        size: size,
      );
    }
    final screen = scene.projectPoint(world, size);
    expect(screen, isNotNull);
    expect(screen!.dx, closeTo(focal.dx, 0.05));
    expect(screen.dy, closeTo(focal.dy, 0.05));

    // And the town grew by the pinch factor: a point 100 units away is 2.5x
    // further from the anchored one on screen than it is in the fitted view.
    final other = SpriteStackPoint(world.x + 100, world.y, 0);
    final zoomedGap = (scene.projectPoint(other, size)! - screen).distance;
    final fitted = SpriteStackScene(camera: SpriteStackCamera.orbit());
    final fitZoom = fitVillageOverview(fitted, size);
    final fitGap =
        (fitted.projectPoint(other, size)! - fitted.projectPoint(world, size)!)
            .distance;
    expect(fitZoom, closeTo(fit, 1e-9));
    expect(zoomedGap / fitGap, closeTo(2.5, 0.1));
  });

  test('the day clock swings the shadow and dims the light', () {
    // Noon: the shadow sits under the prop, short, and the sky is clear.
    final noon = villageShadowOffset(0.5);
    expect(noon.dx, closeTo(2, 1e-9));
    expect(noon.dy, closeTo(1.5, 1e-9));
    expect(villageLightTint(0.5).a, closeTo(0, 1e-6));

    // Sunset: the shadow swings to the other side, still low.
    final sunset = villageShadowOffset(0.75);
    expect(sunset.dx, closeTo(6, 1e-9));
    expect(sunset.dy, closeTo(3, 1e-9));

    // Midnight: the longest shadow and a cool, dark tint.
    final midnight = villageShadowOffset(0);
    expect(midnight.dx, closeTo(2, 1e-9));
    expect(midnight.dy, closeTo(4.5, 1e-9));
    final night = villageLightTint(0);
    expect(night.a, closeTo(0.38, 1e-6));
    expect(night.b, greaterThan(night.r));
  });

  group('villageHeroMachine', () {
    test('idles on frames 0..3 and runs on frames 4..11 as `moving` flips',
        () async {
      final hero = await _heroSheet();
      addTearDown(hero.dispose);
      final machine = villageHeroMachine(hero);

      machine.update(0.0);
      expect(machine.state, 'idle');
      final idle = <int>{};
      for (var i = 0; i < 12; i++) {
        machine.update(0.05);
        idle.add(machine.frame);
      }
      expect(idle, everyElement(inInclusiveRange(0, 3)));
      expect(idle, containsAll(<int>[0, 1, 2, 3]));

      machine.setParameter('moving', true);
      machine.update(0.0);
      expect(machine.state, 'run');
      final run = <int>{};
      for (var i = 0; i < 30; i++) {
        machine.update(0.02);
        run.add(machine.frame);
      }
      expect(run, everyElement(inInclusiveRange(4, 11)));
      expect(run, containsAll(<int>[4, 5, 6, 7, 8, 9, 10, 11]));

      machine.setParameter('moving', false);
      machine.update(0.0);
      expect(machine.state, 'idle');
      expect(machine.frame, inInclusiveRange(0, 3));
    });
  });
}

/// A 12-frame hero sheet: one 4 × 4 cell per frame, kept headless.
Future<SpriteStack> _heroSheet() async {
  const width = 4;
  const frames = 12;
  final pixels = Uint8List(width * (width * frames) * 4);
  for (var i = 0; i < width * width * frames; i++) {
    pixels[i * 4] = 0xFF;
    pixels[i * 4 + 3] = 0xFF;
  }
  final completer = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    pixels,
    width,
    width * frames,
    ui.PixelFormat.rgba8888,
    completer.complete,
  );
  return SpriteStack.fromImage(
    await completer.future,
    sliceCount: 1,
    frameCount: frames,
  );
}
