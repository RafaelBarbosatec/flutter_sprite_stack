import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';

/// The Village page: a diorama of a little town on a 510 × 510 chunk of land —
/// houses around a plaza, a river with two bridges, dirt roads, crop fields,
/// trees and rocks — drawn with flat ground patches ([VillagePatch]) and a
/// scatter of the example's sprite stacks ([VillageProp]).
///
/// This file is plain data and maths: the page turns every prop into a
/// `SpriteStackSceneObject` and every patch into a `GpuGroundPatch`, the
/// camera is fitted by [fitVillageOverview] and the playable hero walks with
/// [VillageWalker]. Keeping it free of Flutter widgets lets
/// `test/village_test.dart` check the layout, the framing and the walker
/// headlessly.
///
/// The town lives on the ground plane: `x` grows to the right, `y` away from
/// the camera, everything is flat at `z = 0`. The overview camera looks down
/// the `(-sin yaw, cos yaw)` direction at [kVillageOverviewYaw], which is the
/// diamond the diorama is laid out in.

/// Half the side of the terrain chunk, in world units.
const double kVillageHalf = 255;

/// Thickness of the soil rim painted around the grass, in world units.
const double kVillageRim = 9;

/// The overview ("camera far away, whole town") camera orientation.
///
/// The distance is not here: `SpriteStackScene.fitCamera` (through
/// [fitVillageOverview]) solves it from the bounds — 400 × their radius — so
/// the projection reads as the parallel, isometric one the town is laid out
/// for. The core scales a prop by `zoom * distance / depth` and takes its
/// elevation from the eye, so with a close camera the houses near the eye came
/// out bigger and with a steeper roof than the ones across the plaza, and a
/// travelling chase camera changed their shapes as the hero walked past.
const double kVillageOverviewYaw = 0.75;
const double kVillageOverviewPitch = 0.62;

/// The chase camera the "follow" toggle swaps in: it sits behind the hero at
/// [kVillageFollowPitch] and [kVillageFollowDistance], zooms to
/// [kVillageFollowZoom] and chases the hero with the rates of the
/// `SpriteStackFollowCamera` the page builds.
///
/// The distance is far for the same reason as the overview's: the scale at the
/// subject is `zoom` whatever the distance (`zoom * distance / depth` with
/// `depth ≈ distance`), so pulling the eye back from 520 to 60000 leaves the
/// hero the same size and only flattens the lens — the houses keep one shape
/// instead of swelling as the chase camera passes them.
const double kVillageFollowPitch = 0.58;
const double kVillageFollowDistance = 60000;
const double kVillageFollowZoom = 1.0;

/// Radians the overview yaw turns per logical pixel dragged sideways. Only the
/// horizontal axis rotates the town: the page listens to the horizontal drag
/// gesture, so a vertical swipe does nothing.
const double kVillageDragYawPerPixel = 0.006;

/// The overview yaw after dragging [dx] logical pixels horizontally: dragging
/// right turns the town to the right (the eye orbits the other way).
double villageDraggedYaw(double yaw, double dx) =>
    yaw - dx * kVillageDragYawPerPixel;

/// Seconds for one full day in the Village demo: the sun walks a full circle
/// in [villageShadowOffset] and the sky tint in [villageLightTint] follows.
const double kVillageDaySeconds = 90;

/// Where the sun throws the shadows at [day] (`0` midnight, `0.25` sunrise,
/// `0.5` noon, `0.75` sunset), in art pixels — the offset the demo assigns to
/// `scene.shadowOffset`.
///
/// The light swings east to west: `dx` crosses from +6 to -6 art pixels, with
/// the core's (+2, +3) at noon-ish, while `dy` shortens a little at noon and
/// stretches at dusk. The shadow is the prop's footprint mask translated by
/// this much, so the direction of the light reads on the ground without the
/// renderer having to know anything about a sun.
Offset villageShadowOffset(double day) {
  final angle = day * 2 * math.pi - math.pi / 2;
  return Offset(2 - math.cos(angle) * 4, 3 - math.sin(angle) * 1.5);
}

/// Sky-colour overlay for [day], drawn over the frame by the page: a cool
/// night blue near midnight, a warm orange at sunrise and sunset, clear at
/// noon. Only the alpha is meaningful for the demo — the page stacks it over
/// the `SpriteStackGpuFrame` with an `IgnorePointer`.
Color villageLightTint(double day) {
  final cycle = day * 2 * math.pi - math.pi / 2;
  // 0 at noon (sin = 1), 1 at midnight (sin = -1).
  final night = (1 - math.sin(cycle)) / 2;
  // Peaks at dawn / dusk (night halfway) and fades out at noon and midnight.
  final warm = (1 - (night - 0.5).abs() * 2).clamp(0.0, 1.0);
  final base =
      Color.lerp(const Color(0xFF0B1B3A), const Color(0xFFE8863C), warm)!;
  final alpha = (night * 0.38 + warm * 0.12).clamp(0.0, 1.0);
  return base.withValues(alpha: alpha);
}

/// Scale the hero is drawn with, and where it wakes up: on the plaza, facing
/// the overview camera.
const double kVillageHeroScale = 1.0;
const Offset kVillageHeroSpawn = Offset(-32, -14);
const double kVillageHeroSpawnYaw = math.pi + kVillageOverviewYaw;

/// How far the hero can walk: the terrain without most of the soil rim.
const Rect kVillageWalkBounds = Rect.fromLTRB(
  -(kVillageHalf - 8),
  -(kVillageHalf - 8),
  kVillageHalf - 8,
  kVillageHalf - 8,
);

/// The hero sheet's two clips: `idle` on frames 0..3 and `run` on frames
/// 4..11, with how long each of their frames stays on screen.
const int kVillageHeroIdleFirstFrame = 0;
const int kVillageHeroIdleFrames = 4;
const int kVillageHeroRunFirstFrame = 4;
const int kVillageHeroRunFrames = 8;
const double kVillageHeroIdleFrame = 0.16;
const double kVillageHeroRunFrame = 0.07;

/// The hero's animation as a state machine: `idle` and `run` cut from one
/// sheet, switched by the `moving` parameter the page sets from
/// [VillageWalker.walking].
///
/// The page never calls `play`: it sets `moving`, and the transition table
/// picks the clip. The machine is the hero prop's `animation`, so
/// `scene.update(dt)` steps it and the GPU draws whatever frame it lands on.
SpriteStackStateMachine villageHeroMachine(SpriteStack hero) {
  final animator = SpriteStackAnimator(<String, SpriteStackClip>{
    'idle': SpriteStackClip(
      hero,
      firstFrame: kVillageHeroIdleFirstFrame,
      frameCount: kVillageHeroIdleFrames,
      frameDuration: kVillageHeroIdleFrame,
    ),
    'run': SpriteStackClip(
      hero,
      firstFrame: kVillageHeroRunFirstFrame,
      frameCount: kVillageHeroRunFrames,
      frameDuration: kVillageHeroRunFrame,
    ),
  }, clip: 'idle');
  return SpriteStackStateMachine(animator, initial: 'idle')
    ..addState('idle')
    ..addState('run')
    ..addTransition('idle', 'run', when: (m) => m.isTrue('moving'))
    ..addTransition('run', 'idle', when: (m) => !m.isTrue('moving'));
}

/// Kinds of prop the town is built from; each maps to one of the example's
/// stacks in the page.
enum VillagePropKind { house, tree, rock, tuft }

/// One sprite-stack prop standing on the terrain.
class VillageProp {
  const VillageProp(this.kind, this.position, this.scale, {this.yaw = 0});

  final VillagePropKind kind;

  /// Ground position, in world units (`z = 0`).
  final Offset position;

  /// Art scale (the stack's slices are one art pixel apart at `1`).
  final double scale;

  /// Facing, radians.
  final double yaw;
}

/// One flat rectangle of floor, in world units, painted in list order (later
/// patches cover earlier ones) — the same painter's order the GPU backdrop
/// gives `GpuGroundPatch`es.
class VillagePatch {
  const VillagePatch(this.rect, this.color);

  final Rect rect;
  final Color color;
}

// Ground palette: warm grass, dirt roads, cobbles, sand, water, stone bridges
// and tilled soil.
const Color _kGrass = Color(0xFF63A94C);
const Color _kGrassLight = Color(0xFF6AB151);
const Color _kGrassDark = Color(0xFF5DA048);
const Color _kSoil = Color(0xFF6B4A2E);
const Color _kDirt = Color(0xFFC9A36B);
const Color _kPlazaEdge = Color(0xFF7E7F76);
const Color _kPlaza = Color(0xFF96978C);
const Color _kPlazaLight = Color(0xFFA3A498);
const Color _kSand = Color(0xFFCFB67F);
const Color _kWater = Color(0xFF3E96D2);
const Color _kWaterDeep = Color(0xFF2F7FBF);
const Color _kWaterLight = Color(0xFF78C6EE);
const Color _kBridge = Color(0xFFA8A79D);
const Color _kBridgeDark = Color(0xFF7E7D74);
const Color _kFieldSoil = Color(0xFF7A5937);
const Color _kCrop = Color(0xFF5C9A3D);

/// The three grass tones: the tufts only grow where one of these is the
/// topmost floor patch.
final Set<Color> kVillageGrass = <Color>{_kGrass, _kGrassLight, _kGrassDark};

/// The river's water rectangles, from the north bank to the south one. The
/// channel steps twice on its way down, which is what makes it read as a
/// winding river out of axis-aligned patches.
const List<Rect> kVillageWater = <Rect>[
  Rect.fromLTRB(159, 94, 205, 255), // upper stretch, north of the upper bridge
  Rect.fromLTRB(142, -40, 188, 94), // middle stretch between the bridges
  Rect.fromLTRB(165, -255, 211, -40), // lower stretch, south of the lower one
];

/// The two stone bridges, as world rectangles spanning the channel. Their
/// decks are not part of [villageSolids], so the hero crosses the river on
/// them and is stopped by the water everywhere else.
const List<Rect> kVillageBridges = <Rect>[
  Rect.fromLTRB(151, 142, 213, 182),
  Rect.fromLTRB(157, -152, 219, -118),
];

/// The water the hero cannot walk into: the river stretches split around the
/// bridge decks.
const List<Rect> kVillageWaterSolids = <Rect>[
  Rect.fromLTRB(159, 94, 205, 142),
  Rect.fromLTRB(159, 182, 205, 255),
  Rect.fromLTRB(142, -40, 188, 94),
  Rect.fromLTRB(165, -255, 211, -152),
  Rect.fromLTRB(165, -118, 211, -40),
];

/// The floor of the Village page, in paint order.
final List<VillagePatch> villagePatches = _buildVillagePatches();

List<VillagePatch> _buildVillagePatches() {
  final patches = <VillagePatch>[];
  void add(double left, double top, double right, double bottom, Color color) {
    patches.add(VillagePatch(Rect.fromLTRB(left, top, right, bottom), color));
  }

  void frameBorder(
    double left,
    double top,
    double right,
    double bottom,
    double width,
    Color color,
  ) {
    add(left - width, top - width, right + width, top, color);
    add(left - width, bottom, right + width, bottom + width, color);
    add(left - width, top, left, bottom, color);
    add(right, top, right + width, bottom, color);
  }

  // The soil rim around the chunk, then the grass over it.
  frameBorder(-kVillageHalf, -kVillageHalf, kVillageHalf, kVillageHalf,
      kVillageRim, _kSoil);
  add(-kVillageHalf, -kVillageHalf, kVillageHalf, kVillageHalf, _kGrass);

  // Broad, slightly different grass blocks: the lawn patches that keep the
  // field from reading as one flat green.
  add(-232, 46, -54, 213, _kGrassLight);
  add(24, -227, 140, -78, _kGrassLight);
  add(216, 81, kVillageHalf, 232, _kGrassLight);
  add(-221, -213, -62, -84, _kGrassDark);
  add(-40, 130, 81, 227, _kGrassDark);
  add(54, -59, 135, 73, _kGrassDark);

  // Dirt roads: the south entrance to the plaza, the north road, the east road
  // to the upper bridge, the south road to the lower bridge, and the west path.
  add(-kVillageHalf, -150, -127, -126, _kDirt);
  add(-153, -150, -127, -47, _kDirt);
  add(-99, 74, -74, kVillageHalf, _kDirt);
  add(-7, 14, 18, 177, _kDirt);
  add(18, 150, 159, 174, _kDirt);
  add(205, 150, kVillageHalf, 174, _kDirt);
  add(-7, -kVillageHalf, 18, -47, _kDirt);
  add(18, -147, 165, -123, _kDirt);
  add(211, -147, kVillageHalf, -123, _kDirt);
  add(-kVillageHalf, -20, -122, 4, _kDirt);

  // The plaza: a stone border, the cobbles and a lighter inner yard, plus a
  // handful of darker tiles for texture.
  const plazaLeft = -122.0;
  const plazaTop = -47.0;
  const plazaRight = 14.0;
  const plazaBottom = 74.0;
  add(plazaLeft, plazaTop, plazaRight, plazaBottom, _kPlazaEdge);
  add(plazaLeft + 5, plazaTop + 5, plazaRight - 5, plazaBottom - 5, _kPlaza);
  add(plazaLeft + 22, plazaTop + 19, plazaRight - 22, plazaBottom - 19,
      _kPlazaLight);
  for (final (x, y) in const <(double, double)>[
    (-94, 40),
    (-70, -24),
    (-27, 46),
    (-40, -11),
  ]) {
    add(x, y, x + 16, y + 13, _kPlaza);
  }

  // The river: sand bank, water, a deeper centre strip and a few ripples.
  for (final water in kVillageWater) {
    add(
      math.max(water.left - 9, -kVillageHalf),
      math.max(water.top - 9, -kVillageHalf),
      math.min(water.right + 9, kVillageHalf),
      math.min(water.bottom + 9, kVillageHalf),
      _kSand,
    );
  }
  for (final water in kVillageWater) {
    add(water.left, water.top, water.right, water.bottom, _kWater);
  }
  for (final water in kVillageWater) {
    add(water.left + 13, water.top, water.right - 13, water.bottom,
        _kWaterDeep);
  }
  for (final water in kVillageWater) {
    final ripples = (water.height / 46).floor();
    for (var i = 0; i < ripples; i++) {
      final top = water.top + 12 + i * 46;
      add(water.left + 17, top, water.left + 35, top + 6, _kWaterLight);
    }
  }

  // Bridges: a deck with a darker rail on either edge.
  for (final bridge in kVillageBridges) {
    add(bridge.left, bridge.top, bridge.right, bridge.top + 7, _kBridgeDark);
    add(bridge.left, bridge.bottom - 7, bridge.right, bridge.bottom,
        _kBridgeDark);
    add(bridge.left, bridge.top + 7, bridge.right, bridge.bottom - 7, _kBridge);
  }

  // Crop fields: tilled soil with a row of crops every twelve units.
  for (final (left, top, right, bottom)
      in const <(double, double, double, double)>[
    (224, -230, 251, -184),
    (65, 27, 119, 76),
  ]) {
    add(left, top, right, bottom, _kFieldSoil);
    for (var row = 0; row < ((bottom - top) / 12).floor(); row++) {
      final y = top + 4 + row * 12;
      add(left + 5, y, right - 5, y + 6, _kCrop);
    }
  }

  return patches;
}

/// The town's standing props: houses around the square, trees at the edges and
/// along the river, rocks by the banks, and a scatter of grass tufts on the
/// open lawn.
final List<VillageProp> villageProps = _buildVillageProps();

List<VillageProp> _buildVillageProps() {
  final props = <VillageProp>[
    // Houses: five around the plaza and a cottage across the river. All of
    // them face the same way (`yaw: 0`), square with the world axes, so the
    // town reads as a grid instead of a row of crooked roofs.
    const VillageProp(VillagePropKind.house, Offset(-165, 135), 2.05),
    const VillageProp(VillagePropKind.house, Offset(-192, 5), 1.6),
    const VillageProp(VillagePropKind.house, Offset(-176, -132), 1.85),
    const VillageProp(VillagePropKind.house, Offset(-70, -151), 1.8),
    const VillageProp(VillagePropKind.house, Offset(-27, 159), 1.85),
    const VillageProp(VillagePropKind.house, Offset(224, 59), 0.9),
    // Trees: edges, river banks and the big one in the middle of the plaza.
    const VillageProp(VillagePropKind.tree, Offset(-238, 213), 1.01, yaw: 0.4),
    const VillageProp(VillagePropKind.tree, Offset(-232, 97), 0.9, yaw: 1.1),
    const VillageProp(VillagePropKind.tree, Offset(-236, -200), 1.06, yaw: 2.0),
    const VillageProp(VillagePropKind.tree, Offset(-118, 227), 1.01, yaw: 1.6),
    const VillageProp(VillagePropKind.tree, Offset(35, 227), 1.06, yaw: 0.2),
    const VillageProp(VillagePropKind.tree, Offset(89, 213), 0.95, yaw: 2.4),
    const VillageProp(VillagePropKind.tree, Offset(116, 140), 0.9, yaw: 0.9),
    const VillageProp(VillagePropKind.tree, Offset(105, -11), 0.95, yaw: 1.4),
    const VillageProp(VillagePropKind.tree, Offset(116, -224), 1.01, yaw: 0.3),
    const VillageProp(VillagePropKind.tree, Offset(32, -227), 0.95, yaw: 2.1),
    const VillageProp(VillagePropKind.tree, Offset(-22, -230), 1.01, yaw: 1.0),
    const VillageProp(VillagePropKind.tree, Offset(-203, 200), 0.95, yaw: 0.5),
    const VillageProp(VillagePropKind.tree, Offset(135, 236), 0.9, yaw: 1.8),
    const VillageProp(VillagePropKind.tree, Offset(232, 178), 0.95, yaw: 0.6),
    const VillageProp(VillagePropKind.tree, Offset(234, 116), 0.9, yaw: 1.5),
    const VillageProp(VillagePropKind.tree, Offset(234, -81), 0.9, yaw: 0.4),
    const VillageProp(VillagePropKind.tree, Offset(-54, 16), 1.1, yaw: 0.7),
    const VillageProp(VillagePropKind.tree, Offset(-105, -95), 0.95, yaw: 1.9),
    const VillageProp(VillagePropKind.tree, Offset(49, 95), 0.95, yaw: 0.9),
    const VillageProp(VillagePropKind.tree, Offset(-130, 41), 0.84, yaw: 2.3),
    const VillageProp(VillagePropKind.tree, Offset(-205, -223), 0.9, yaw: 0.7),
    const VillageProp(VillagePropKind.tree, Offset(-40, -223), 0.95, yaw: 1.4),
    const VillageProp(VillagePropKind.tree, Offset(81, -232), 0.9, yaw: 2.5),
    const VillageProp(VillagePropKind.tree, Offset(124, -74), 0.85, yaw: 0.2),
    // Rocks: river banks, field edges and the corners the trees leave open.
    const VillageProp(VillagePropKind.rock, Offset(73, -97), 1.0, yaw: 0.5),
    const VillageProp(VillagePropKind.rock, Offset(-16, 86), 0.85, yaw: 1.7),
    const VillageProp(VillagePropKind.rock, Offset(57, 200), 0.9, yaw: 2.6),
    const VillageProp(VillagePropKind.rock, Offset(130, 46), 0.85, yaw: 0.9),
    const VillageProp(VillagePropKind.rock, Offset(227, 203), 0.8, yaw: 1.2),
    const VillageProp(VillagePropKind.rock, Offset(-162, -223), 0.9, yaw: 0.3),
    const VillageProp(VillagePropKind.rock, Offset(81, -200), 0.95, yaw: 2.0),
    const VillageProp(VillagePropKind.rock, Offset(216, 113), 0.8, yaw: 1.0),
    const VillageProp(VillagePropKind.rock, Offset(-150, 24), 0.8, yaw: 1.5),
    const VillageProp(VillagePropKind.rock, Offset(30, -150), 0.85, yaw: 0.6),
    const VillageProp(VillagePropKind.rock, Offset(70, -120), 0.8, yaw: 1.8),
    const VillageProp(VillagePropKind.rock, Offset(60, 118), 0.85, yaw: 2.2),
  ];

  // Tufts: a seeded scatter over plain grass only, clear of the houses, the
  // trees and the rocks (the ground lookup sees the painter's order, so a
  // tuft is only placed where the topmost patch is grass).
  final random = math.Random(7);
  var placed = 0;
  for (var attempt = 0; placed < 72 && attempt < 6000; attempt++) {
    final x = -kVillageHalf * 0.95 + random.nextDouble() * kVillageHalf * 1.9;
    final y = -kVillageHalf * 0.95 + random.nextDouble() * kVillageHalf * 1.9;
    if (!kVillageGrass.contains(villageGroundAt(x, y))) continue;
    var clear = true;
    for (final prop in props) {
      final reach = switch (prop.kind) {
        VillagePropKind.house => 32 * prop.scale,
        VillagePropKind.rock => 14 * prop.scale,
        _ => 11 * prop.scale,
      };
      if ((prop.position.dx - x).abs() < reach &&
          (prop.position.dy - y).abs() < reach) {
        clear = false;
        break;
      }
    }
    if (!clear) continue;
    props.add(
      VillageProp(
        VillagePropKind.tuft,
        Offset(x, y),
        0.7 + random.nextDouble() * 0.6,
      ),
    );
    placed++;
  }
  return props;
}

/// The colour of the topmost floor patch under world point ([x], [y]), or
/// `null` when the point is off the terrain.
Color? villageGroundAt(double x, double y) {
  Color? color;
  for (final patch in villagePatches) {
    if (patch.rect.contains(Offset(x, y))) color = patch.color;
  }
  return color;
}

/// Height of a prop's art, in art pixels (the slice counts of the example's
/// stacks): what [fitVillageOverview] bounds the camera with.
double villagePropHeight(VillagePropKind kind) => switch (kind) {
      VillagePropKind.house => 29,
      VillagePropKind.tree => 43,
      VillagePropKind.rock => 15,
      VillagePropKind.tuft => 8,
    };

/// The points the overview camera has to keep inside the frame: the soil rim's
/// corners, the top of every prop and the hero's head.
final List<SpriteStackPoint> villageOverviewPoints = <SpriteStackPoint>[
  for (final x in <double>[
    -(kVillageHalf + kVillageRim),
    kVillageHalf + kVillageRim,
  ])
    for (final y in <double>[
      -(kVillageHalf + kVillageRim),
      kVillageHalf + kVillageRim,
    ])
      SpriteStackPoint(x, y, 0),
  for (final prop in villageProps)
    SpriteStackPoint(
      prop.position.dx,
      prop.position.dy,
      prop.scale * villagePropHeight(prop.kind),
    ),
  SpriteStackPoint(
    kVillageHeroSpawn.dx,
    kVillageHeroSpawn.dy,
    kVillageHeroScale * 30,
  ),
];

/// The render target size for a window of [box] logical pixels: the shorter
/// side stays at 256 target pixels and the longer side grows with the aspect
/// ratio, up to 512, so the frame fills the window without stretching a pixel.
Size villageTargetSize(Size box) {
  if (box.isEmpty) return const Size(256, 256);
  final aspect = box.width / box.height;
  if (aspect >= 1) {
    final width = math.min(512.0, 256.0 * aspect);
    return Size(width.roundToDouble(), (width / aspect).roundToDouble());
  }
  final height = math.min(512.0, 256.0 / aspect);
  return Size((height * aspect).roundToDouble(), height.roundToDouble());
}

/// Fits the overview camera onto the whole town for a target of [size] target
/// pixels — a thin wrapper around the core's [SpriteStackScene.fitCamera] that
/// feeds it [villageOverviewPoints] and the village's [yaw] and [pitch].
///
/// [camera] is set to [yaw] (default [kVillageOverviewYaw]), the overview
/// pitch, a far (parallel-reading) distance solved from the bounds, and the
/// target pan that centres the town; the scene's zoom is set and returned, so
/// the same town frames a square, a portrait phone or a wide window. Call it
/// again whenever the target size changes or the dragged [yaw] turns the town,
/// and copy the camera into the scene.
double fitVillageOverview(
  SpriteStackScene scene,
  Size size, {
  double yaw = kVillageOverviewYaw,
}) {
  return scene.fitCamera(
    villageOverviewPoints,
    size,
    yaw: yaw,
    pitch: kVillageOverviewPitch,
  );
}

/// Smallest and largest pinch zoom, as a multiple of the fitted zoom.
const double kVillageMinZoomFactor = 0.8;
const double kVillageMaxZoomFactor = 4;

/// The zoom factor after a pinch: [startFactor] scaled by [scale] (the pinch
/// gesture's cumulative scale since its fingers landed) and clamped to
/// [kVillageMinZoomFactor]..[kVillageMaxZoomFactor], so a pinch can zoom in on
/// the town but never lose it or turn it into a single pixel.
double villagePinchFactor(double startFactor, double scale) =>
    (startFactor * scale)
        .clamp(kVillageMinZoomFactor, kVillageMaxZoomFactor)
        .toDouble();

/// The camera target that puts the world point [world] on the target pixel
/// [screen]: what a pinch uses to zoom *into* the spot between the fingers
/// instead of the middle of the town.
///
/// Moving the target (and with it the eye) by `delta` moves the image by
/// `-delta * scale`, where `scale = zoom * distance / depth` is the projection
/// factor at [world]. One pass gets close; the caller may iterate, because the
/// projection is not quite affine.
SpriteStackPoint villageTargetOnto({
  required SpriteStackCamera camera,
  required double zoom,
  required SpriteStackPoint world,
  required Offset screen,
  required Size size,
}) {
  if (size.isEmpty) return camera.target;
  final basis = camera.basis;
  final relative = world - basis.eye;
  final depth = relative.dot(basis.forward);
  if (depth < camera.near) return camera.target;
  final scale = zoom * camera.distance / depth;
  if (!(scale.abs() > 1e-9)) return camera.target;
  final projected = Offset(
    size.width / 2 + relative.dot(basis.right) * scale,
    size.height / 2 - relative.dot(basis.up) * scale,
  );
  final alongRight = (projected.dx - screen.dx) / scale;
  final alongUp = (screen.dy - projected.dy) / scale;
  return SpriteStackPoint(
    camera.target.x + basis.right.x * alongRight + basis.up.x * alongUp,
    camera.target.y + basis.right.y * alongRight + basis.up.y * alongUp,
    camera.target.z + basis.right.z * alongRight + basis.up.z * alongUp,
  );
}

/// Obstacles the hero bumps into: a body-sized rectangle per house, a trunk per
/// tree, a rock per boulder and the river's water stretches (the bridges are
/// left open).
final List<Rect> villageSolids = <Rect>[
  for (final prop in villageProps)
    if (prop.kind == VillagePropKind.house)
      Rect.fromCenter(
        center: prop.position,
        width: 48 * prop.scale * 0.72,
        height: 48 * prop.scale * 0.72,
      )
    else if (prop.kind == VillagePropKind.tree)
      Rect.fromCenter(
        center: prop.position,
        width: 13 * prop.scale,
        height: 13 * prop.scale,
      )
    else if (prop.kind == VillagePropKind.rock)
      Rect.fromCenter(
        center: prop.position,
        width: 18 * prop.scale,
        height: 16 * prop.scale,
      ),
  ...kVillageWaterSolids,
];

/// Walks the Village page's hero around the town.
///
/// It offers the two control schemes the page switches between:
///
/// - [step] with a [direction] walks the hero the way the vector points and
///   turns it to face that way — what the overview camera uses, so the arrows
///   walk the hero where they point on screen.
/// - [step] with [forward] / [turn] walks along the hero's own facing and
///   steers it — what the follow camera uses, the way the car in Drive is
///   driven.
///
/// Either way the body is a circle of [bodyRadius] that is pushed out of
/// [solids] and clamped to [kVillageWalkBounds].
class VillageWalker {
  VillageWalker({required this.solids});

  /// Walking speed, world units per second.
  static const double speed = 78;

  /// Turning speed under [step]'s [turn] input, radians per second.
  static const double turnRate = 2.8;

  /// Backward walking is slower than forward.
  static const double reverseFactor = 0.6;

  /// Radius of the body probe against the solids.
  static const double bodyRadius = 6;

  /// Obstacles (houses, trunks, rocks, water) the body is pushed out of.
  final List<Rect> solids;

  /// Ground position, in world units.
  Offset position = kVillageHeroSpawn;

  /// Facing, radians, in the asset convention (`+Y` is forward at yaw 0).
  double yaw = kVillageHeroSpawnYaw;

  /// Whether the last [step] moved the hero — the page plays `run` for `true`
  /// and `idle` for `false`.
  bool walking = false;

  /// Back to the spawn point, facing the overview camera.
  void reset() {
    position = kVillageHeroSpawn;
    yaw = kVillageHeroSpawnYaw;
    walking = false;
  }

  /// Advances the walker by [dt] seconds.
  ///
  /// A non-zero [direction] is a world vector (its length does not matter): the
  /// hero turns to face it and walks that way at [speed]. Otherwise [turn]
  /// (`-1` left, `+1` right) steers and [forward] (`-1` back, `+1` forward)
  /// walks along the hero's facing.
  void step(
    double dt, {
    Offset? direction,
    double forward = 0,
    double turn = 0,
  }) {
    if (dt <= 0) return;
    var moved = false;
    if (direction != null && direction.distanceSquared > 1e-9) {
      yaw = math.atan2(direction.dy, direction.dx) - math.pi / 2;
      position += direction / direction.distance * (speed * dt);
      moved = true;
    } else {
      if (turn != 0) yaw -= turn * turnRate * dt;
      if (forward != 0) {
        final facing = SpriteStackFollowCamera.forwardOf(yaw);
        final scale = forward < 0 ? reverseFactor : 1.0;
        position += Offset(facing.x, facing.y) * (speed * scale * forward * dt);
        moved = true;
      }
    }
    walking = moved;
    if (moved) _resolve();
  }

  /// Pushes the body out of every solid it overlaps, then clamps it to the
  /// walkable bounds.
  void _resolve() {
    for (final rect in solids) {
      final nearest = Offset(
        position.dx.clamp(rect.left, rect.right).toDouble(),
        position.dy.clamp(rect.top, rect.bottom).toDouble(),
      );
      final delta = position - nearest;
      final distance = delta.distance;
      if (distance >= bodyRadius) continue;
      if (distance < 1e-4) {
        // The centre is inside the rectangle: leave through the closest edge.
        final left = position.dx - rect.left;
        final right = rect.right - position.dx;
        final top = position.dy - rect.top;
        final bottom = rect.bottom - position.dy;
        final smallest = math.min(
          math.min(left, right),
          math.min(top, bottom),
        );
        if (smallest == left) {
          position += Offset(-(smallest + bodyRadius), 0);
        } else if (smallest == right) {
          position += Offset(smallest + bodyRadius, 0);
        } else if (smallest == top) {
          position += Offset(0, -(smallest + bodyRadius));
        } else {
          position += Offset(0, smallest + bodyRadius);
        }
      } else {
        position += delta / distance * (bodyRadius - distance);
      }
    }
    position = Offset(
      position.dx
          .clamp(kVillageWalkBounds.left, kVillageWalkBounds.right)
          .toDouble(),
      position.dy
          .clamp(kVillageWalkBounds.top, kVillageWalkBounds.bottom)
          .toDouble(),
    );
  }
}
