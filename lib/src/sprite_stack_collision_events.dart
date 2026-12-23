import 'dart:collection';

import 'sprite_stack_collision.dart';
import 'sprite_stack_point.dart';
import 'sprite_stack_scene.dart';

/// What changed in the set of props a character is touching.
///
/// Produced by [SpriteStackCollisionTracker.update] from the bodies a move or a
/// position query returned. Objects that vanished from the set are in [exited],
/// so a report can be consumed once per frame without keeping the previous set.
class SpriteStackCollisionReport {
  const SpriteStackCollisionReport({
    required this.entered,
    required this.stayed,
    required this.exited,
  });

  /// Nothing started, continued or ended.
  const SpriteStackCollisionReport.empty()
      : entered = const <SpriteStackSceneObject>[],
        stayed = const <SpriteStackSceneObject>[],
        exited = const <SpriteStackSceneObject>[];

  /// Props touched now but not in the previous update, in contact order.
  final List<SpriteStackSceneObject> entered;

  /// Props touched now and in the previous update, in contact order.
  final List<SpriteStackSceneObject> stayed;

  /// Props touched in the previous update but not now, in the previous order.
  final List<SpriteStackSceneObject> exited;

  /// Whether anything is being touched after this update.
  bool get collided => entered.isNotEmpty || stayed.isNotEmpty;

  /// Whether a contact started in this update.
  bool get started => entered.isNotEmpty;

  /// Whether a contact ended in this update.
  bool get ended => exited.isNotEmpty;

  /// Whether nothing changed and nothing is touching.
  bool get isEmpty => entered.isEmpty && stayed.isEmpty && exited.isEmpty;

  /// Whether anything entered, stayed or exited.
  bool get isNotEmpty => !isEmpty;

  @override
  String toString() => 'SpriteStackCollisionReport('
      'entered: ${entered.length}, '
      'stayed: ${stayed.length}, '
      'exited: ${exited.length})';
}

/// Turns the bodies returned by [SpriteStackScene.move] or
/// [SpriteStackScene.collisionsAt] into enter/stay/exit events.
///
/// The tracker only remembers *which props* were touched in the last update, so
/// it costs one set per character and no per-prop work. Feed it once per frame:
///
/// ```dart
/// final tracker = SpriteStackCollisionTracker();
///
/// // in update()
/// final move = scene.move(
///   player.position,
///   delta: step,
///   radius: 12,
///   ignore: player,
/// );
/// player.position = move.position;
///
/// final report = tracker.updateMove(move);
/// for (final prop in report.entered) {
///   if (prop.userData case final Door door) door.open();
/// }
/// ```
///
/// Bodies without a [SpriteStackCollisionBody.object] are ignored, so a
/// hand-built body never produces events.
///
/// Call [updateAt] instead of [updateMove] when you want "what am I standing
/// on" rather than "what did I bump into during this move": [SpriteStackScene.move]
/// only reports bodies that pushed the character during the sweep.
class SpriteStackCollisionTracker {
  final Set<SpriteStackSceneObject> _touching =
      Set<SpriteStackSceneObject>.identity();

  /// Props touched in the last update, in contact order.
  ///
  /// Unmodifiable view of the internal set; identity based, so two distinct
  /// props are never merged even if their fields match.
  Set<SpriteStackSceneObject> get touching =>
      UnmodifiableSetView<SpriteStackSceneObject>(_touching);

  /// Whether anything was touched in the last update.
  bool get collided => _touching.isNotEmpty;

  /// Compares [bodies] with the previous update and advances the state.
  SpriteStackCollisionReport update(
    Iterable<SpriteStackCollisionBody> bodies,
  ) {
    final next = Set<SpriteStackSceneObject>.identity();
    for (final body in bodies) {
      final object = body.object;
      if (object != null) next.add(object);
    }

    final entered = <SpriteStackSceneObject>[];
    final stayed = <SpriteStackSceneObject>[];
    for (final object in next) {
      if (_touching.contains(object)) {
        stayed.add(object);
      } else {
        entered.add(object);
      }
    }
    final exited = <SpriteStackSceneObject>[
      for (final object in _touching)
        if (!next.contains(object)) object,
    ];

    _touching
      ..clear()
      ..addAll(next);

    return SpriteStackCollisionReport(
      entered: entered,
      stayed: stayed,
      exited: exited,
    );
  }

  /// Convenience for a [SpriteStackScene.move] result.
  SpriteStackCollisionReport updateMove(SpriteStackMoveResult result) =>
      update(result.hits);

  /// Convenience for a standing position: queries [scene] at [position].
  SpriteStackCollisionReport updateAt(
    SpriteStackScene scene,
    SpriteStackPoint position, {
    double radius = 0,
    SpriteStackSceneObject? ignore,
    double stepHeight = 0,
    int mask = kSpriteStackAllCollisionLayers,
  }) =>
      update(
        scene.collisionsAt(
          position,
          radius: radius,
          ignore: ignore,
          stepHeight: stepHeight,
          mask: mask,
        ),
      );

  /// Forgets every contact, so the next update reports everything as entered.
  void reset() => _touching.clear();
}
