import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';

/// The Village mode: a diorama of a little town on a 380 × 380 chunk of land —
/// houses around a plaza, a river with two bridges, dirt roads, crop fields and
/// trees — drawn with ground patches ([VillagePatch]) and a scatter of the
/// example's sprite stacks ([VillageProp]).
///
/// This file is plain data and maths: the page turns every prop into a
/// `SpriteStackSceneObject` and every patch into a `GpuGroundPatch`, and the
/// playable hero walks with [VillageWalker]. Keeping it free of Flutter widgets
/// lets `test/village_test.dart` check the layout, the camera framing and the
/// walker headlessly.
///
/// The layout is one half of the town's world: `x` grows to the right, `y` away
/// from the camera, the ground is `z = 0`. The overview camera looks down the
/// `(-sin yaw, cos yaw)` direction at yaw [kVillageOverviewYaw], which is the
/// diamond the diorama is laid out in.

/// Half the side of the terrain chunk, in world units.
const double kVillageHalf = 190;

/// Where the overview camera aims: the middle of the chunk, a little towards
/// the near side so the diamond's bounding box is centred in the viewport (the
/// perspective makes the half closer to the eye larger).
const SpriteStackPoint kVillageTarget = SpriteStackPoint(33, -36, 12);

/// The overview ("camera far away, whole scene") camera: yaw, pitch, distance
/// and zoom. The zoom was picked so the terrain corners and the tallest props
/// still fit inside a 256 px square target — `test/village_test.dart` checks it.
const double kVillageOverviewYaw = 0.75;
const double kVillageOverviewPitch = 0.62;
const double kVillageOverviewDistance = 1600;
const double kVillageOverviewZoom = 0.45;

/// The chase camera the "follow" toggle swaps in: it sits behind the hero at
/// [kVillageFollowPitch] and [kVillageFollowDistance], zooms to
/// [kVillageFollowZoom] and chases the hero with the rates of the
/// `SpriteStackFollowCamera` the page builds.
const double kVillageFollowPitch = 0.58;
const double kVillageFollowDistance = 520;
const double kVillageFollowZoom = 1.0;

/// Scale the hero is drawn with, and where it wakes up: on the plaza, facing
/// the overview camera.
const double kVillageHeroScale = 1.0;
const Offset kVillageHeroSpawn = Offset(-24, -10);
const double kVillageHeroSpawnYaw = math.pi + kVillageOverviewYaw;

/// How far the hero can walk: the terrain without most of the soil rim.
const Rect kVillageWalkBounds = Rect.fromLTRB(-182, -182, 182, 182);

/// Kinds of prop the village is built from; each maps to one of the example's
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

/// The river's water rectangles — outer banks, the upper and the lower stretch
/// cut by the two bridges, each `(left, top, right, bottom)`. The bank sand,
/// the deep centre and the ripples are painted around these.
const List<Rect> kVillageWater = <Rect>[
  Rect.fromLTRB(118, 70, 152, 190), // upper stretch, north of the upper bridge
  Rect.fromLTRB(105, -30, 139, 70), // middle stretch between the bridges
  Rect.fromLTRB(122, -190, 156, -30), // lower stretch, south of the lower one
];

/// The two stone bridges, as world rectangles spanning the channel. Their
/// decks are not part of [villageSolids], so the hero crosses the river on
/// them and is stopped by the water everywhere else.
const List<Rect> kVillageBridges = <Rect>[
  Rect.fromLTRB(112, 105, 158, 135),
  Rect.fromLTRB(116, -115, 162, -85),
];

/// The water the hero cannot walk into: the river stretches split around the
/// bridge decks.
const List<Rect> kVillageWaterSolids = <Rect>[
  Rect.fromLTRB(118, 70, 152, 105),
  Rect.fromLTRB(118, 135, 152, 190),
  Rect.fromLTRB(105, -30, 139, 70),
  Rect.fromLTRB(122, -190, 156, -115),
  Rect.fromLTRB(122, -85, 156, -30),
];

/// The floor of the Village mode, in paint order.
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
  frameBorder(
      -kVillageHalf, -kVillageHalf, kVillageHalf, kVillageHalf, 7, _kSoil);
  add(-kVillageHalf, -kVillageHalf, kVillageHalf, kVillageHalf, _kGrass);

  // Broad, slightly different grass blocks: the lawn patches that keep the
  // field from reading as one flat green.
  add(-172, 34, -40, 158, _kGrassLight);
  add(18, -168, 104, -58, _kGrassLight);
  add(160, 60, kVillageHalf, 172, _kGrassLight);
  add(-164, -158, -46, -62, _kGrassDark);
  add(-30, 96, 60, 168, _kGrassDark);
  add(40, -44, 100, 54, _kGrassDark);

  // Dirt roads: south entrance to the plaza, the north road, the east road to
  // the upper bridge, the south road to the lower bridge, and the west path.
  add(-kVillageHalf, -111, -94, -93, _kDirt);
  add(-113, -111, -94, -35, _kDirt);
  add(-73, 55, -55, kVillageHalf, _kDirt);
  add(-5, 10, 13, 131, _kDirt);
  add(13, 111, 118, 129, _kDirt);
  add(152, 111, kVillageHalf, 129, _kDirt);
  add(-5, -kVillageHalf, 13, -35, _kDirt);
  add(13, -109, 122, -91, _kDirt);
  add(156, -109, kVillageHalf, -91, _kDirt);
  add(-kVillageHalf, -15, -90, 3, _kDirt);

  // The plaza: a stone border, the cobbles and a lighter inner yard, plus a
  // handful of darker tiles for texture.
  const plazaLeft = -90.0;
  const plazaTop = -35.0;
  const plazaRight = 10.0;
  const plazaBottom = 55.0;
  add(plazaLeft, plazaTop, plazaRight, plazaBottom, _kPlazaEdge);
  add(plazaLeft + 4, plazaTop + 4, plazaRight - 4, plazaBottom - 4, _kPlaza);
  add(
    plazaLeft + 16,
    plazaTop + 14,
    plazaRight - 16,
    plazaBottom - 14,
    _kPlazaLight,
  );
  for (final (x, y) in const <(double, double)>[
    (-70, 30),
    (-52, -18),
    (-20, 34),
    (-30, -8),
  ]) {
    add(x, y, x + 12, y + 10, _kPlaza);
  }

  // The river: sand bank, water, a deeper centre strip and a few ripples.
  for (final water in kVillageWater) {
    add(
      water.left - 7,
      water.top - 7,
      water.right + 7,
      water.bottom + 7,
      _kSand,
    );
  }
  for (final water in kVillageWater) {
    add(water.left, water.top, water.right, water.bottom, _kWater);
  }
  for (final water in kVillageWater) {
    add(water.left + 9, water.top, water.right - 10, water.bottom, _kWaterDeep);
  }
  for (final water in kVillageWater) {
    final ripples = (water.height / 34).floor();
    for (var i = 0; i < ripples; i++) {
      final top = water.top + 8 + i * 34;
      add(water.left + 12, top, water.left + 26, top + 4, _kWaterLight);
    }
  }

  // Bridges: a deck with a darker rail on either edge.
  for (final bridge in kVillageBridges) {
    add(bridge.left, bridge.top - 3, bridge.right, bridge.top + 2,
        _kBridgeDark);
    add(bridge.left, bridge.bottom - 2, bridge.right, bridge.bottom + 3,
        _kBridgeDark);
    add(bridge.left, bridge.top + 2, bridge.right, bridge.bottom - 2, _kBridge);
  }

  // Crop fields: tilled soil with a row of crops every nine units.
  for (final (left, top, right, bottom)
      in const <(double, double, double, double)>[
    (166, -170, 186, -136),
    (48, 20, 88, 56),
  ]) {
    add(left, top, right, bottom, _kFieldSoil);
    for (var row = 0; row < ((bottom - top) / 9).floor(); row++) {
      final y = top + 3 + row * 9;
      add(left + 4, y, right - 4, y + 4, _kCrop);
    }
  }

  return patches;
}

/// The village's standing props, in no particular order: houses around the
/// square, trees at the edges and along the river, and a scatter of grass
/// tufts on the open lawn.
final List<VillageProp> villageProps = _buildVillageProps();

List<VillageProp> _buildVillageProps() {
  final props = <VillageProp>[
    // Houses: five around the plaza and a cottage across the river. All of
    // them face the same way (`yaw: 0`), square with the world axes, so the
    // town reads as a grid instead of a row of crooked roofs.
    const VillageProp(VillagePropKind.house, Offset(-122, 100), 2.05),
    const VillageProp(VillagePropKind.house, Offset(-142, 4), 1.6),
    const VillageProp(VillagePropKind.house, Offset(-130, -98), 1.85),
    const VillageProp(VillagePropKind.house, Offset(-52, -112), 1.8),
    const VillageProp(VillagePropKind.house, Offset(-20, 118), 1.85),
    const VillageProp(VillagePropKind.house, Offset(166, 44), 0.9),
    // Trees: edges, river banks and the big one in the middle of the plaza.
    const VillageProp(VillagePropKind.tree, Offset(-176, 158), 1.01, yaw: 0.4),
    const VillageProp(VillagePropKind.tree, Offset(-172, 72), 0.9, yaw: 1.1),
    const VillageProp(VillagePropKind.tree, Offset(-178, -150), 1.06, yaw: 2.0),
    const VillageProp(VillagePropKind.tree, Offset(-84, 168), 1.01, yaw: 1.6),
    const VillageProp(VillagePropKind.tree, Offset(26, 168), 1.06, yaw: 0.2),
    const VillageProp(VillagePropKind.tree, Offset(66, 158), 0.95, yaw: 2.4),
    const VillageProp(VillagePropKind.tree, Offset(86, 104), 0.9, yaw: 0.9),
    const VillageProp(VillagePropKind.tree, Offset(78, -8), 0.95, yaw: 1.4),
    const VillageProp(VillagePropKind.tree, Offset(86, -166), 1.01, yaw: 0.3),
    const VillageProp(VillagePropKind.tree, Offset(24, -168), 0.95, yaw: 2.1),
    const VillageProp(VillagePropKind.tree, Offset(-16, -170), 1.01, yaw: 1.0),
    const VillageProp(VillagePropKind.tree, Offset(-150, 148), 0.95, yaw: 0.5),
    const VillageProp(VillagePropKind.tree, Offset(100, 178), 0.9, yaw: 1.8),
    const VillageProp(VillagePropKind.tree, Offset(172, 132), 0.95, yaw: 0.6),
    const VillageProp(VillagePropKind.tree, Offset(176, 86), 0.9, yaw: 1.5),
    const VillageProp(VillagePropKind.tree, Offset(176, -60), 0.9, yaw: 0.4),
    const VillageProp(VillagePropKind.tree, Offset(-40, 12), 1.1, yaw: 0.7),
    const VillageProp(VillagePropKind.tree, Offset(-78, -70), 0.95, yaw: 1.9),
    const VillageProp(VillagePropKind.tree, Offset(36, 70), 0.95, yaw: 0.9),
    const VillageProp(VillagePropKind.tree, Offset(-96, 30), 0.84, yaw: 2.3),
    // Rocks: river banks, field edges and the corners the trees leave open.
    const VillageProp(VillagePropKind.rock, Offset(54, -72), 1.0, yaw: 0.5),
    const VillageProp(VillagePropKind.rock, Offset(-12, 58), 0.85, yaw: 1.7),
    const VillageProp(VillagePropKind.rock, Offset(42, 148), 0.9, yaw: 2.6),
    const VillageProp(VillagePropKind.rock, Offset(96, 34), 0.85, yaw: 0.9),
    const VillageProp(VillagePropKind.rock, Offset(168, 150), 0.8, yaw: 1.2),
    const VillageProp(VillagePropKind.rock, Offset(-120, -165), 0.9, yaw: 0.3),
    const VillageProp(VillagePropKind.rock, Offset(60, -148), 0.95, yaw: 2.0),
    const VillageProp(VillagePropKind.rock, Offset(160, 84), 0.8, yaw: 1.0),
    const VillageProp(VillagePropKind.rock, Offset(-100, 26), 0.8, yaw: 1.5),
  ];

  // Tufts: a seeded scatter over plain grass only, clear of the houses, the
  // trees and the roads (the ground lookup sees the painter's order, so a
  // tuft is only placed where the topmost patch is grass).
  final random = math.Random(7);
  var placed = 0;
  for (var attempt = 0; placed < 46 && attempt < 4000; attempt++) {
    final x = -180 + random.nextDouble() * 360;
    final y = -180 + random.nextDouble() * 360;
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

/// Obstacles the hero bumps into: a body-sized rectangle per house, a trunk per
/// tree and the river's water stretches (the bridges are left open).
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

/// Walks the Village mode's hero around the town.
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

  /// Obstacles (houses, trunks, water) the body is pushed out of.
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
