import 'dart:math' as math;

import 'package:bonfire/bonfire.dart';
import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';

import '../../app_theme.dart';
import '../render/stack_prop.dart';
import '../track/track.dart';

/// Loads the shared tree/house/grandstand sprite stacks once in [onLoad], then
/// scatters them around the circuit as [StackProp] components in [onMount]
/// (when the game/camera are ready).
///
/// The props are added to the game (not as children of this component) so
/// Bonfire's Y-sort can interleave them with the car correctly.
class Scenery extends GameComponent {
  Scenery({required this.track, this.onError});

  final Track track;
  final void Function(Object error)? onError;

  final List<SpriteStack> _stacks = [];
  SpriteStackImageTurntable? _tree;
  SpriteStackImageTurntable? _house;
  SpriteStackImageTurntable? _grandstand;

  /// Grandstand bays along the start/finish straight. Planned in [onLoad] so
  /// the (70-slice) picture is warmed before the first frame.
  List<({Vector2 center, double yaw})> _stands = const [];

  /// Grandstand bay recovered from the old Interlagos scene: 24 m long, 20 m
  /// deep and 14 m tall, modelled at 0.2 m per art pixel (120 px x 100 px x 70
  /// slices). At this game's 4 px/m the art scale is 0.8.
  static const double _standScale = 0.8;
  static const double _standLength = 24 * Track.pxPerMetre;
  static const double _standDepth = 20 * Track.pxPerMetre;

  @override
  Future<void> onLoad() async {
    await super.onLoad();
    try {
      final treeStack = await SpriteStack.load(
        'sprites/tree/slices.png',
        sliceCount: 43,
      );
      final houseStack = await SpriteStack.load(
        'sprites/house/slices.png',
        sliceCount: 29,
      );
      final grandstandStack = await SpriteStack.load(
        'sprites/grandstand/slices.png',
        sliceCount: 70,
      );
      _stacks.addAll([treeStack, houseStack, grandstandStack]);

      _tree = SpriteStackImageTurntable(
        treeStack,
        scale: 2,
        buckets: 8,
        shadowColor: RaceColors.spriteShadow,
      );
      _house = SpriteStackImageTurntable(
        houseStack,
        scale: 2,
        buckets: 4,
        shadowColor: RaceColors.spriteShadow,
      );
      _grandstand = SpriteStackImageTurntable(
        grandstandStack,
        scale: _standScale,
        buckets: 24,
        shadowColor: RaceColors.spriteShadow,
      );

      // Rasterise the props once. A stack costs one draw call per palette
      // colour every frame while it is a picture; as an image it is a single
      // textured quad, which is what lets a row of stands exist at all.
      await _tree!.warmUp();
      await _house!.warmUp();

      _stands = planGrandstands(track);
      // Only the buckets the row actually uses: the stands never turn, so
      // baking the whole turntable of a 70-slice stack would be wasted work.
      for (final stand in _stands) {
        await _grandstand!.bakeYaw(stand.yaw);
      }
    } catch (e) {
      onError?.call(e);
    }
  }

  @override
  void onMount() {
    final tree = _tree;
    final house = _house;
    if (tree == null || house == null) return;

    for (final prop in _buildProps(tree: tree, house: house)) {
      gameRef.add(prop);
    }
    super.onMount();
  }

  @override
  void onRemove() {
    _tree?.dispose();
    _house?.dispose();
    _grandstand?.dispose();
    for (final stack in _stacks) {
      stack.dispose();
    }
    super.onRemove();
  }

  List<StackProp> _buildProps({
    required SpriteStackImageTurntable tree,
    required SpriteStackImageTurntable house,
  }) {
    final rnd = math.Random(7);
    final props = <StackProp>[];
    // Centre + clearance radius. The helipad starts the list so no tree or
    // house is placed on the apron or in the helicopter's approach.
    final placed = <(Vector2, double)>[
      (track.helipad, Track.helipadRadius + 46),
    ];

    // Grandstands first: they own the strip behind the start straight, and
    // every tree and house below has to keep clear of them.
    final grandstand = _grandstand;
    if (grandstand != null) {
      for (final stand in _stands) {
        placed.add((stand.center, 74));
        props.add(
          StackProp(center: stand.center, visual: grandstand, yaw: stand.yaw),
        );
      }
    }

    bool free(Vector2 p, double radius) => placed.every(
          (o) => o.$1.distanceTo(p) >= o.$2 + radius,
        );

    void placeHouse(Vector2 p, double yaw) {
      placed.add((p, 90));
      props.add(StackProp(center: p, visual: house, yaw: yaw));
    }

    void placeTree(Vector2 p, {bool solid = false}) {
      placed.add((p, 38));
      props.add(
        StackProp(
          center: p,
          visual: tree,
          yaw: rnd.nextDouble() * 2 * math.pi,
          trunkRadius: solid ? 9 : null,
        ),
      );
    }

    // Candidate points over the whole map, visited in random order.
    final candidates = <Vector2>[
      for (var y = 40.0; y < track.mapSize.y; y += 48)
        for (var x = 40.0; x < track.mapSize.x; x += 48)
          Vector2(x + rnd.nextDouble() * 24, y + rnd.nextDouble() * 24),
    ]..shuffle(rnd);

    // Houses on the scenery just behind the barriers.
    var houses = 0;
    for (final p in candidates) {
      if (houses >= 7) break;
      if (!track.areaIs(p, 56, 44, TrackCell.scenery)) continue;
      final d = track.distanceToWall(p);
      if (d < 120 || d > 420 || !free(p, 90)) continue;
      placeHouse(p, rnd.nextInt(4) * math.pi / 2);
      houses++;
    }

    // Trees right behind the barriers, with solid trunks. The run-off inside
    // the barriers stays clear.
    var solid = 0;
    for (final p in candidates) {
      if (solid >= 26) break;
      if (track.cellAt(p) != TrackCell.scenery) continue;
      final d = track.distanceToWall(p);
      if (d < 24 || d > 120 || !free(p, 70)) continue;
      placeTree(p, solid: true);
      solid++;
    }

    // Trees on the scenery close to the barriers, both inside and outside.
    var scenery = 0;
    for (final p in candidates) {
      if (scenery >= 90) break;
      if (!track.areaIs(p, 28, 20, TrackCell.scenery)) continue;
      final d = track.distanceToWall(p);
      if (d > 420 || !free(p, 38)) continue;
      placeTree(p);
      scenery++;
    }

    return props;
  }

  /// Places grandstand bays along the start/finish straight, on whichever side
  /// has room, with the seating turned towards the circuit.
  ///
  /// Pure geometry — no assets, no game — so the placement is unit-testable.
  /// The straight is found by walking the centreline away from the start line
  /// until the tangent turns more than ~3.6 degrees; the bays tile that span in
  /// 24 m modules.
  static List<({Vector2 center, double yaw})> planGrandstands(Track track) {
    final startS = track.startS;
    final startTangent = track.tangentAtS(startS);

    double walk(int direction) {
      var travelled = 0.0;
      const step = 12.0; // 3 m
      while (travelled < 480) {
        final tangent =
            track.tangentAtS(startS + direction * (travelled + step));
        if (tangent.dot(startTangent) < 0.998) break;
        travelled += step;
      }
      return travelled;
    }

    final back = walk(-1);
    final ahead = walk(1);
    final span = back + ahead;
    if (span < _standLength) return const [];

    /// Bay at arc length [s] on [side], or null when the map edge, the pad or
    /// another part of the circuit is in the way.
    ({Vector2 center, double yaw})? bayAt(double s, int side) {
      final point = track.pointAt(s);
      final tangent = track.tangentAtS(s);
      final normal = Vector2(-tangent.y, tangent.x) * side.toDouble();

      // The first scenery sample past the barrier edge is outside the wall.
      double? wall;
      for (var d = Track.halfWidth + Track.kerbWidth; d < 300; d += 2) {
        if (track.cellAt(point + normal * d) == TrackCell.scenery) {
          wall = d;
          break;
        }
      }
      if (wall == null) return null;

      final centre =
          point + normal * (wall + 6 * Track.pxPerMetre + _standDepth / 2);
      final toTrack = (point - centre).normalized();

      // The bay's model front faces +y at yaw 0 (the same convention as the
      // car's nose), so this yaw turns the seating towards the track.
      final yaw = math.atan2(-toTrack.x, toTrack.y);

      // Check the *rotated* footprint. An axis-aligned box would clip the
      // circuit whenever the straight runs diagonally, which on this layout is
      // most of the time.
      final along = tangent * (_standLength / 2);
      final across = toTrack * (_standDepth / 2);
      final map = track.mapSize;
      const margin = 8.0;
      final probes = [
        centre + along + across,
        centre + along - across,
        centre - along + across,
        centre - along - across,
        centre + across,
        centre - across,
        centre,
      ];
      for (final p in probes) {
        if (p.x < margin ||
            p.y < margin ||
            p.x > map.x - margin ||
            p.y > map.y - margin) {
          return null;
        }
        if (track.cellAt(p) != TrackCell.scenery) return null;
      }

      if (centre.distanceTo(track.helipad) < Track.helipadRadius + 90) {
        return null;
      }
      return (center: centre, yaw: yaw);
    }

    // Pick the side once for the whole straight: a row that swaps sides reads
    // as a mistake.
    var bestSide = 1;
    var bestCount = -1;
    for (final side in const [1, -1]) {
      var count = 0;
      for (var along = _standLength / 2; along < span; along += _standLength) {
        if (bayAt(startS - back + along, side) != null) count++;
      }
      if (count > bestCount) {
        bestCount = count;
        bestSide = side;
      }
    }
    if (bestCount <= 0) return const [];

    final spots = <({Vector2 center, double yaw})>[];
    for (var along = _standLength / 2; along < span; along += _standLength) {
      final bay = bayAt(startS - back + along, bestSide);
      if (bay != null) spots.add(bay);
    }
    return spots;
  }
}
