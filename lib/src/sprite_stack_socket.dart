import 'dart:ui' show Offset;

/// A named attachment point on the parent stack of a
/// `SpriteStackGroup` — a place where a part goes or an effect starts.
///
/// A socket is just a point in the parent's art space, in the same units a
/// `SpriteStackChild` uses for its `offset` and `elevation`:
///
/// ```dart
/// final car = SpriteStackGroup(
///   chassis,
///   sockets: const {
///     'wheelFL': SpriteStackSocket(offset: Offset(-12, 18.5)),
///     'wheelFR': SpriteStackSocket(offset: Offset(12, 18.5)),
///     'exhaust': SpriteStackSocket(offset: Offset(2, -21), elevation: 3),
///   },
///   children: [
///     SpriteStackChild(name: 'wheelFL', stack: wheelLeft, socket: 'wheelFL'),
///     SpriteStackChild(name: 'wheelFR', stack: wheelRight, socket: 'wheelFR'),
///   ],
/// );
/// ```
///
/// A child attached to a socket takes its `offset` and `elevation` from the
/// socket, so the numbers live in one place and read as what they are. A game
/// can also ask `SpriteStackGroup.socketPosition` where a socket lands on
/// screen, to spawn a puff of exhaust, a muzzle flash or a dust ring at the
/// right pixel.
class SpriteStackSocket {
  const SpriteStackSocket({this.offset = Offset.zero, this.elevation = 0});

  /// Point on the parent's ground plane, in the parent's art pixels, measured
  /// from the centre of the parent's ground slice: `dx` to the right in the
  /// strip image, `dy` towards the bottom of the strip (the side the camera
  /// looks from at yaw `0`).
  ///
  /// Negative `dy` puts the point behind the parent, away from the camera.
  final Offset offset;

  /// The parent slice the point sits on — its height above the ground plane,
  /// in parent slices (`0` = the parent's own ground slice).
  ///
  /// A child attached to the socket starts there, lifted by the group's
  /// `spacing` exactly like `SpriteStackChild.elevation`.
  final double elevation;

  @override
  String toString() => 'SpriteStackSocket(offset: $offset, elevation: '
      '${elevation.toStringAsFixed(2)})';
}
