/// How tight the corner ahead is, in driver language.
enum CornerTightness {
  /// A sweeper you can take near top speed.
  open,

  /// A normal corner: brake, turn, go.
  medium,

  /// A hairpin. Brake early.
  tight,
}

/// The next corner a car is about to reach.
///
/// Read off the circuit's own curvature — the same radii the bots use to
/// brake — so the sign can never disagree with the track.
class UpcomingCorner {
  const UpcomingCorner({
    required this.direction,
    required this.radiusMetres,
    required this.distanceMetres,
  });

  /// `+1` when the corner turns right (the car's right), `-1` when it turns
  /// left. Same sign as `Track.turnAt`.
  final int direction;

  /// Tightest radius of the corner, in metres.
  final double radiusMetres;

  /// Distance from the car to the corner entry, in metres.
  final double distanceMetres;

  bool get isRight => direction > 0;

  /// Coarse band for the sign: open, medium or tight.
  ///
  /// A corner is only kerbed below `Track.kerbRadius` (120 m), so the values
  /// that reach here live roughly between 30 m and 120 m. The splits put the
  /// two hairpins of a circuit in `tight`, the sweepers in `open`.
  CornerTightness get tightness {
    if (radiusMetres < 45) return CornerTightness.tight;
    if (radiusMetres < 90) return CornerTightness.medium;
    return CornerTightness.open;
  }
}
