import 'dart:ui' show Color;

import 'package:flutter/foundation.dart';

/// Everything that makes one circuit different from another.
///
/// A track is **data**, not code: a closed route traced in metres plus the
/// handful of numbers the geometry needs. Adding a circuit is one file with one
/// `const TrackLayout` and one entry in `kTracks` — nothing in `Track`,
/// `TrackGround`, `TrackTileset`, the bots or the race screen knows the name
/// "Interlagos".
///
/// The route is the centreline **in lap order**, in metres with **+y down**
/// (screen orientation): the car drives from `route[i]` towards `route[i + 1]`,
/// and the last point connects back to the first. Reversing the list reverses
/// the circuit.
@immutable
class TrackLayout {
  const TrackLayout({
    required this.id,
    required this.name,
    required this.officialName,
    required this.country,
    required this.countryCode,
    required this.route,
    required this.startIndex,
    this.pad = 40,
    this.kerbRadius = 120,
    this.palette = const TrackPalette(),
  });

  /// Stable id, used by the garage/save code and by tests.
  final String id;

  /// Short name shown on the home card: "Interlagos".
  final String name;

  /// Full name: "Autódromo José Carlos Pace".
  final String officialName;

  /// Country and its two-letter badge.
  final String country;
  final String countryCode;

  /// Closed centreline in metres, screen orientation.
  final List<(double, double)> route;

  /// Index in [route] where the start/finish line sits.
  final int startIndex;

  /// Grass margin around the drawn circuit, in metres.
  final double pad;

  /// Corners tighter than this (metres) get kerbs.
  final double kerbRadius;

  /// Ground colours. A desert circuit can be sand without touching the painters.
  final TrackPalette palette;
}

/// The ground palette of a circuit.
///
/// The defaults are the Interlagos colours the race shipped with, so a new
/// layout that does not pass a palette looks like the existing one.
@immutable
class TrackPalette {
  const TrackPalette({
    this.grassA = const Color(0xFF4C9A4A),
    this.grassB = const Color(0xFF479245),
    this.grassDark = const Color(0xFF3C7C3A),
    this.grassLight = const Color(0xFF5AA958),
    this.asphalt = const Color(0xFF3B3B40),
    this.kerbRed = const Color(0xFFC8453F),
    this.kerbWhite = const Color(0xFFE8E4DA),
    this.line = const Color(0xFFE8E4DA),
    this.wallOuter = const Color(0xFFB9C0CC),
    this.wallInner = const Color(0xFF8892A4),
  });

  final Color grassA;
  final Color grassB;
  final Color grassDark;
  final Color grassLight;
  final Color asphalt;
  final Color kerbRed;
  final Color kerbWhite;
  final Color line;
  final Color wallOuter;
  final Color wallInner;

  /// The colour the camera clears to, behind the tile map's edge.
  Color get backdrop => grassA;
}
