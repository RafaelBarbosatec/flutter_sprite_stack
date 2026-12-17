import 'dart:math' as math;

import 'package:bonfire/bonfire.dart';

import 'interlagos.dart';
import 'track_layout.dart';
import 'upcoming_corner.dart';

/// What the car is standing on.
enum TrackCell { asphalt, kerb, grass, wall, scenery }

/// One circuit, built from a [TrackLayout].
///
/// The layout is a closed centreline traced in metres, expressed here in the
/// game's world pixels: **4 px per metre**, so the 34 m wide track is 136 px
/// across and the 44 px car keeps the arcade proportions the old oval had.
/// Nothing in this class knows which circuit it is driving: pass a different
/// [TrackLayout] and every derived ring, barrier, run-off and kerb follows.
///
/// Everything is derived from one closed polyline ([centreline]) resampled every
/// 1.5 m. [nearest] answers "how far am I from the track and how far along the
/// lap", which is all the car physics needs; [barrierPath] gives the ground
/// painter the barrier rings and [offsetPoints] the kerb rings. There is no
/// per-frame path metric work, no texture and no 3D scene: one cheap tile map
/// for the grass plus one cached [Picture] for the circuit.
class Track {
  Track({this.layout = interlagos}) {
    // A `const` layout cannot assert on its own route (a const constructor
    // only accepts potentially constant expressions), so the validation for
    // any layout — shipped or hand-written — happens here.
    if (layout.route.length < 3) {
      throw ArgumentError.value(
        layout.route.length,
        'layout.route',
        'a circuit needs at least three points',
      );
    }
    if (layout.startIndex < 0 || layout.startIndex >= layout.route.length) {
      throw ArgumentError.value(
        layout.startIndex,
        'layout.startIndex',
        'must point at a route vertex',
      );
    }
    _resolveRoute();
    _buildCentreline();
    _buildCurvature();
    _buildIndex();
    _buildBarriers();
    _path = _buildPath(centreline);
    _startS = nearest(_startPoint).s;
    cols = (worldWidth / tileSize).ceil();
    rows = (worldHeight / tileSize).ceil();
    _buildHelipad();
  }

  /// The circuit this instance drives. Every geometry value that is not a
  /// global of the game scale comes from here.
  final TrackLayout layout;

  /// World pixels per metre. 4 px/m keeps the car, the 34 m track and the
  /// camera zoom of the original F1 game in the same proportion.
  static const double pxPerMetre = 4;

  /// Tile size of the (flat, grass-only) Bonfire map. 64 px = 16 m.
  static const double tileSize = 64;

  /// Whether [cell] is part of the racing surface.
  ///
  /// Kerbs belong to the track, not to the run-off: a wheel on the kerb must
  /// not scrub the car down to the grass speed limit. Only grass and worse
  /// are off-track.
  static bool isRacingSurface(TrackCell cell) =>
      cell == TrackCell.asphalt || cell == TrackCell.kerb;

  static const double trackWidth = 34 * pxPerMetre;
  static const double halfWidth = trackWidth / 2;

  /// White edge line, painted inside the asphalt.
  static const double lineWidth = 1.2 * pxPerMetre;

  /// Red/white kerb band just outside the asphalt.
  static const double kerbWidth = 3.6 * pxPerMetre;

  /// Barrier thickness.
  static const double wallWidth = 1.5 * pxPerMetre;

  /// Grass run-off between the kerb and the barrier: 6 m in the tight stuff,
  /// up to 20 m where the track opens up.
  static const double minRunOff = 6 * pxPerMetre;
  static const double maxRunOff = 20 * pxPerMetre;

  /// The only run-off widths the circuit uses, in metres.
  ///
  /// A continuous width gave every sample of the lap its own wall distance, so
  /// no stretch ever repeated. Snapping to three modules (tight, medium, open)
  /// makes long sections share the same barrier pattern and keeps the
  /// transitions short and predictable. The drawn wall can be pulled inside a
  /// module by the corner fold cap or by another part of the circuit.
  static const List<double> runOffModules = [6, 12, 20];

  /// Spacing of the centreline samples (1.5 m).
  static const double sampleStep = 1.5 * pxPerMetre;

  /// Corners tighter than this (in metres) get kerbs. Straights and the long
  /// sweepers do not, which is how a real circuit is kerbed.
  double get kerbRadius => layout.kerbRadius;

  late final int cols;
  late final int rows;

  /// Extent of the tile map, in pixels.
  late final double worldWidth;
  late final double worldHeight;

  /// Closed centreline, uniformly sampled every [sampleStep] pixels.
  late final List<Vector2> centreline;

  /// Cumulative arc length: `_cumulative[i]` is the distance to point `i`,
  /// and `_cumulative.last` is the whole lap.
  late final List<double> _cumulative;

  late final double length;

  /// Local radius of curvature, in metres, per centreline sample. Corners are
  /// where this drops: kerbs are only painted below [_kerbRadius].
  late final List<double> _radius;

  /// Turn direction per sample: `1` when the centre of curvature is on the
  /// `+normal` side, `-1` otherwise. Decides which side of a corner is the
  /// inside (and gets the apex kerb).
  late final List<int> _turn;

  late final List<Vector2> _control;
  late final Vector2 _startPoint;
  late final double _startS;
  late final Path _path;

  /// Uniform grid of centreline segments, so a distance query only touches the
  /// segments that can possibly be near the point. Without it every
  /// `cellAt`/`distanceToWall` call would walk all ~2,900 samples, and `Scenery`
  /// makes thousands of those while placing props.
  static const double _indexCell = 128;

  /// Queries are answered accurately up to this distance; past it the point is
  /// just "scenery, far away". 420 px = 105 m covers the prop-placement bands.
  static const double _indexReach = 420;

  late final int _indexCols;
  late final int _indexRows;
  late final List<List<int>> _index;

  /// Distance from the centreline to the barrier centre, per sample, before it
  /// is split per side. It varies along the lap: wide grass on the fast bits,
  /// tight walls in the twisty sections, and never closer to another part of
  /// the circuit than it can be.
  late final List<double> _barrier;

  /// Barrier distance per side. Keeping one list per side lets the wall blend
  /// through an S-curve instead of swapping inside/outside in a single sample,
  /// which used to put a kink in the ring.
  late final List<double> _barrierPlus;
  late final List<double> _barrierMinus;

  /// Snapped module width, in pixels, per sample — the barrier the circuit
  /// asks for before the transition smoothing is applied.
  late final List<double> _runOffTarget;

  Vector2 get mapSize => Vector2(cols * tileSize, rows * tileSize);

  /// Radius of the helicopter pad (14 m).
  static const double helipadRadius = 14 * pxPerMetre;

  /// Flat apron in the grass where the helicopter parks, next to a corner.
  late final Vector2 helipad;

  /// Heading (radians) of the parked helicopter: nose towards the circuit.
  late final double helipadHeading;

  /// Where the car is placed at the start of a session.
  Vector2 get startPosition => pointAt(_startS);

  /// Heading (radians) pointing down the pit straight.
  double get startHeading {
    final t = tangentAtS(_startS);
    return math.atan2(t.y, t.x);
  }

  /// Arc length of the start/finish line.
  double get startS => _startS;

  /// Cache-friendly copy of the circuit outline, in world pixels.
  Path get centrePath => _path;

  /// Radius of curvature at sample [index], in metres (infinity on a straight).
  double radiusAt(int index) => _radius[index % _radius.length];

  /// The next corner ahead of arc length [s], or `null` when the road is
  /// straight for at least [lookaheadMetres].
  ///
  /// When [s] is already inside a corner the search skips to the next one: a
  /// sign that says "corner in 0 m" for the corner you are driving through is
  /// not information. The distance reported is to the corner entry, and the
  /// radius is the tightest point of that corner, not the value at the entry.
  UpcomingCorner? nextCorner(double s, {double lookaheadMetres = 150}) {
    final n = _radius.length;
    if (n == 0) return null;

    final base = _segmentAt(s % length);
    final steps = math.max(
      1,
      (lookaheadMetres * pxPerMetre / sampleStep).ceil(),
    );

    // Already in a corner: wait until it ends before looking for the next.
    var inside = _radius[base] < kerbRadius;

    for (var k = 1; k <= steps; k++) {
      final i = (base + k) % n;
      final r = _radius[i];

      if (inside) {
        if (r.isFinite && r > _cornerLeave) inside = false;
        continue;
      }
      if (!r.isFinite || r >= kerbRadius) continue;

      return _cornerFrom(i, k * sampleStep);
    }
    return null;
  }

  /// Measures the corner whose entry sample is [entry].
  UpcomingCorner _cornerFrom(int entry, double distancePx) {
    final n = _radius.length;
    var tightest = double.infinity;
    var sharpest = entry;

    // A corner never runs longer than 120 m on these circuits; the cap keeps
    // a broken layout from scanning the whole lap.
    const maxSamples = 80;
    for (var k = 0; k < maxSamples; k++) {
      final i = (entry + k) % n;
      final r = _radius[i];
      if (!r.isFinite) break;
      if (k > 0 && r > _cornerLeave) break;
      if (r < tightest) {
        tightest = r;
        sharpest = i;
      }
    }

    return UpcomingCorner(
      direction: _turn[sharpest] == 0 ? 1 : _turn[sharpest],
      radiusMetres: tightest,
      distanceMetres: distancePx / pxPerMetre,
    );
  }

  /// Lap length in metres — the number a circuit card shows.
  double get lengthInMetres => length / pxPerMetre;

  /// Number of corners on the lap.
  ///
  /// A corner is a stretch of the lap whose radius drops below
  /// [_cornerEnter] and only ends when it climbs back above [_cornerLeave].
  /// The gap between the two thresholds is hysteresis: the curvature of a
  /// resampled polyline chatters around any single value, which made a plain
  /// rectangle read as a dozen corners. Short gaps between two stretches are
  /// merged, so the entry and exit of one corner is still one corner.
  late final int cornerCount = _countCorners();

  /// Start counting a corner below 80% of [kerbRadius].
  double get _cornerEnter => kerbRadius * 0.8;

  /// Stop counting it only above 125%.
  double get _cornerLeave => kerbRadius * 1.25;

  /// Samples (1.5 m each) of road that still belong to the same corner.
  static const int _cornerMergeGap = 20;

  /// A stretch shorter than this (5 samples = 7.5 m) is noise.
  static const int _minCornerRun = 5;

  int _countCorners() {
    final n = _radius.length;
    if (n == 0) return 0;

    // Start on a straight so a corner across the start line is one stretch.
    final start = _radius.indexWhere((r) => !r.isFinite || r > _cornerLeave);
    if (start < 0) return 1; // the whole lap bends

    final runs = <(int, int)>[];
    int? runStart;
    for (var k = 0; k < n; k++) {
      final r = _radius[(start + k) % n];
      final inside =
          r.isFinite && r < (runStart == null ? _cornerEnter : _cornerLeave);
      if (inside && runStart == null) {
        runStart = k;
      } else if (!inside && runStart != null) {
        runs.add((runStart, k));
        runStart = null;
      }
    }
    if (runStart != null) runs.add((runStart, n));

    var corners = 0;
    (int, int)? merged;
    for (final run in runs) {
      if (merged != null && run.$1 - merged.$2 <= _cornerMergeGap) {
        merged = (merged.$1, run.$2);
      } else {
        if (merged != null && merged.$2 - merged.$1 >= _minCornerRun) corners++;
        merged = run;
      }
    }
    if (merged != null && merged.$2 - merged.$1 >= _minCornerRun) corners++;
    return corners;
  }

  /// `1` when the inside of the corner at [index] is the `+normal` side,
  /// `-1` when it is the other one.
  int turnAt(int index) => _turn[index % _turn.length];

  /// Run-off module (metres) chosen at sample [index], before smoothing.
  ///
  /// Always one of [runOffModules]; the smooth transitions between them are
  /// what [runOffAt] reports.
  double runOffModuleAt(int index) =>
      _runOffTarget[index % _runOffTarget.length] / pxPerMetre;

  /// Run-off width in metres at centreline sample [index].
  ///
  /// On a straight this is one of [runOffModules]; on a corner approach it
  /// interpolates toward the next module. The *drawn* barrier can be narrower
  /// still, because the fold cap and the clearance from another part of the
  /// circuit pull it in near tight corners.
  double runOffAt(int index) {
    final i = index % _barrier.length;
    return (_barrier[i] - halfWidth - kerbWidth - wallWidth / 2) / pxPerMetre;
  }

  /// Distance from [p] to the centreline, plus the arc length of the nearest
  /// point and that point itself.
  ({double distance, double s, double x, double y}) nearest(Vector2 p) {
    final points = centreline;
    final n = points.length;
    var best = double.infinity;
    var bestS = 0.0;
    var bestX = 0.0;
    var bestY = 0.0;

    for (final i in _candidatesAt(p.x, p.y)) {
      final a = points[i];
      final b = points[(i + 1) % n];
      final abx = b.x - a.x;
      final aby = b.y - a.y;
      final l2 = abx * abx + aby * aby;

      var t = l2 <= 0 ? 0.0 : ((p.x - a.x) * abx + (p.y - a.y) * aby) / l2;
      if (t < 0) {
        t = 0;
      } else if (t > 1) {
        t = 1;
      }

      final qx = a.x + abx * t;
      final qy = a.y + aby * t;
      final dx = p.x - qx;
      final dy = p.y - qy;
      final d2 = dx * dx + dy * dy;
      if (d2 < best) {
        best = d2;
        bestS = _cumulative[i] + math.sqrt(l2) * t;
        bestX = qx;
        bestY = qy;
      }
    }

    return (
      distance: math.sqrt(best),
      s: bestS,
      x: bestX,
      y: bestY,
    );
  }

  List<int> _candidatesAt(double x, double y) {
    final c = (x / _indexCell).floor();
    final r = (y / _indexCell).floor();
    if (c < 0 || c >= _indexCols || r < 0 || r >= _indexRows) {
      return const <int>[];
    }
    return _index[r * _indexCols + c];
  }

  void _buildIndex() {
    _indexCols = (worldWidth / _indexCell).ceil() + 1;
    _indexRows = (worldHeight / _indexCell).ceil() + 1;
    _index = List.generate(_indexCols * _indexRows, (_) => <int>[]);

    final points = centreline;
    final n = points.length;
    final maxC = _indexCols - 1;
    final maxR = _indexRows - 1;

    for (var i = 0; i < n; i++) {
      final a = points[i];
      final b = points[(i + 1) % n];
      final c0 = ((math.min(a.x, b.x) - _indexReach) / _indexCell)
          .floor()
          .clamp(0, maxC)
          .toInt();
      final c1 = ((math.max(a.x, b.x) + _indexReach) / _indexCell)
          .floor()
          .clamp(0, maxC)
          .toInt();
      final r0 = ((math.min(a.y, b.y) - _indexReach) / _indexCell)
          .floor()
          .clamp(0, maxR)
          .toInt();
      final r1 = ((math.max(a.y, b.y) + _indexReach) / _indexCell)
          .floor()
          .clamp(0, maxR)
          .toInt();

      for (var r = r0; r <= r1; r++) {
        for (var c = c0; c <= c1; c++) {
          _index[r * _indexCols + c].add(i);
        }
      }
    }
  }

  void _buildBarriers() {
    final n = centreline.length;
    _barrier = List<double>.filled(n, 0);

    // Desired run-off from the local radius: tight corners keep the wall
    // close, straights and fast sweepers open up to 20 m of grass. Snap to a
    // module before smoothing so the width is a repeating pattern instead of a
    // slightly different value at every sample.
    final target = List<double>.filled(n, 0);
    for (var i = 0; i < n; i++) {
      final open = (_radius[i] / 240).clamp(0.0, 1.0).toDouble();
      final wanted = minRunOff + (maxRunOff - minRunOff) * open;
      target[i] = _runOffModule(wanted);
    }

    // Smooth over ~120 m of lap so the barrier bends instead of stepping.
    _runOffTarget = target;
    final smoothed = _smoothed(target, 40);

    for (var i = 0; i < n; i++) {
      var offset = halfWidth + kerbWidth + smoothed[i] + wallWidth / 2;

      // Never run into another part of the circuit: two barriers have to fit
      // in the gap between two sections that pass close to each other.
      final clearance = _clearanceAt(i);
      if (clearance.isFinite) {
        final maxOffset = clearance * 0.42 - wallWidth / 2;
        if (offset > maxOffset) offset = maxOffset;
      }

      final floor = halfWidth + kerbWidth + 2 * pxPerMetre;
      _barrier[i] = offset < floor ? floor : offset;
    }

    // The radius is noisy at the 1.5 m sample scale, and a cap that follows it
    // sample by sample puts a ~15 px step in the wall. Smooth it first.
    final radii = [
      for (final r in _radius) r.isFinite ? r : 10000.0,
    ];
    final capRadius = _smoothed(radii, 6);

    final plus = List<double>.filled(n, 0);
    final minus = List<double>.filled(n, 0);
    for (var i = 0; i < n; i++) {
      final cap = 0.85 * capRadius[i] * pxPerMetre;
      final folded = math.min(_barrier[i], cap);
      if (_turn[i] >= 0) {
        plus[i] = folded;
        minus[i] = _barrier[i];
      } else {
        plus[i] = _barrier[i];
        minus[i] = folded;
      }
    }

    // Blend through direction changes, then relax: every smoothing pass can
    // lift a value above the fold cap, so pull it back and repeat. Three passes
    // take the sharpest step from ~15 px to ~3 px per sample.
    //
    // Keep the result in locals and publish it once: these fields are
    // `late final`, so assigning them inside the loop throws
    // LateInitializationError and takes the whole screen down.
    var plusBlended = _smoothed(plus, 4);
    var minusBlended = _smoothed(minus, 4);
    for (var pass = 0; pass < 3; pass++) {
      plusBlended = _smoothed(plusBlended, 4, passes: 1);
      minusBlended = _smoothed(minusBlended, 4, passes: 1);
      for (var i = 0; i < n; i++) {
        final cap = 0.85 * capRadius[i] * pxPerMetre;
        if (_turn[i] >= 0) {
          if (plusBlended[i] > cap) plusBlended[i] = cap;
        } else {
          if (minusBlended[i] > cap) minusBlended[i] = cap;
        }
      }
    }
    _barrierPlus = plusBlended;
    _barrierMinus = minusBlended;
  }

  /// Places the helicopter pad outside a medium-speed corner.
  ///
  /// `_barrier[i]` is the distance from the centreline to the wall, so the pad
  /// sits `radius + margin` past it. The spot is validated against the whole
  /// circuit — `areaIs` looks at the nearest section, not just this one — so a
  /// corner that runs close to another part of the lap is skipped and the next
  /// best corner is tried.
  void _buildHelipad() {
    final n = centreline.length;
    const margin = 24.0;
    final mapRight = cols * tileSize;
    final mapBottom = rows * tileSize;

    // Medium corners: wide enough for the apron, tight enough not to be the
    // hairpin where the barrier ring folds.
    final candidates = <int>[
      for (var i = 0; i < n; i++)
        if (_radius[i].isFinite && _radius[i] >= 35 && _radius[i] <= 110) i,
    ];
    double score(int i) {
      final s = _cumulative[i];
      final fromStart = math.min(s, length - s);
      return (_radius[i] - 60).abs() * 2 +
          (fromStart - length * 0.32).abs() * 0.01;
    }

    candidates.sort((a, b) => score(a).compareTo(score(b)));

    for (final i in candidates) {
      final t = _tangent(i);
      final centre = centreline[i];
      // The inside of the corner is the `+normal` side when `_turn[i] >= 0`
      // (the same convention the kerbs use); the pad goes on the outside.
      final outside = _turn[i] >= 0 ? -1.0 : 1.0;
      for (final extra in const [0.0, 16.0, 32.0, 48.0, 64.0]) {
        final lateral =
            outside * (_barrier[i] + helipadRadius + margin + extra);
        final p = Vector2(
          centre.x - t.y * lateral,
          centre.y + t.x * lateral,
        );
        if (p.x < helipadRadius + 40 ||
            p.y < helipadRadius + 40 ||
            p.x > mapRight - helipadRadius - 40 ||
            p.y > mapBottom - helipadRadius - 40) {
          continue;
        }
        if (!areaIs(p, helipadRadius, helipadRadius, TrackCell.scenery)) {
          continue;
        }
        if (distanceToWall(p) < helipadRadius + 8) continue;

        helipad = p;
        final trackPoint = nearest(p);
        helipadHeading = math.atan2(
          trackPoint.y - p.y,
          trackPoint.x - p.x,
        );
        return;
      }
    }

    // A circuit always has an outside. This only guards a degenerate route, so
    // a bad track can never take the screen down.
    final index = candidates.isEmpty ? 0 : candidates.first;
    final t = _tangent(index);
    final centre = centreline[index];
    final lateral = _barrier[index] + helipadRadius + margin;
    helipad = Vector2(centre.x - t.y * lateral, centre.y + t.x * lateral);
    helipadHeading = math.atan2(centre.y - helipad.y, centre.x - helipad.x);
  }

  /// Distance from sample [index] to the closest part of the circuit that is
  /// more than 150 m away along the lap. `infinity` when there is nothing near.
  double _clearanceAt(int index) {
    final point = centreline[index];
    final arc = _cumulative[index];
    var best = double.infinity;

    for (final j in _candidatesAt(point.x, point.y)) {
      final delta = (arc - _cumulative[j]).abs();
      final lapDistance = delta < length - delta ? delta : length - delta;
      if (lapDistance < 150 * pxPerMetre) continue;

      final a = centreline[j];
      final b = centreline[(j + 1) % centreline.length];
      final abx = b.x - a.x;
      final aby = b.y - a.y;
      final l2 = abx * abx + aby * aby;
      var t =
          l2 <= 0 ? 0.0 : ((point.x - a.x) * abx + (point.y - a.y) * aby) / l2;
      t = t.clamp(0.0, 1.0).toDouble();
      final dx = point.x - (a.x + abx * t);
      final dy = point.y - (a.y + aby * t);
      final distance = math.sqrt(dx * dx + dy * dy);
      if (distance < best) best = distance;
    }

    return best;
  }

  /// Snaps a run-off width in pixels onto the nearest [runOffModules] value.
  static double _runOffModule(double valuePx) {
    var best = runOffModules.first * pxPerMetre;
    var bestDelta = (valuePx - best).abs();
    for (final metres in runOffModules.skip(1)) {
      final candidate = metres * pxPerMetre;
      final delta = (valuePx - candidate).abs();
      if (delta < bestDelta) {
        best = candidate;
        bestDelta = delta;
      }
    }
    return best;
  }

  /// Mean filter over a closed list.
  static List<double> _smoothed(
    List<double> values,
    int radius, {
    int passes = 2,
  }) {
    final n = values.length;
    if (radius <= 0 || n == 0) return values;

    var current = values;
    for (var pass = 0; pass < passes; pass++) {
      final out = List<double>.filled(n, 0);
      for (var i = 0; i < n; i++) {
        var sum = 0.0;
        for (var k = -radius; k <= radius; k++) {
          sum += current[(i + k) % n];
        }
        out[i] = sum / (2 * radius + 1);
      }
      current = out;
    }
    return current;
  }

  /// What the ground is at [p].
  TrackCell cellAt(Vector2 p) {
    final near = nearest(p);
    if (!near.distance.isFinite) return TrackCell.scenery;
    if (near.distance <= halfWidth) return TrackCell.asphalt;
    if (near.distance <= halfWidth + kerbWidth) return TrackCell.kerb;

    final barrier = _barrierAt(p, near);
    if (near.distance <= barrier - wallWidth / 2) return TrackCell.grass;
    if (near.distance <= barrier + wallWidth / 2) return TrackCell.wall;
    return TrackCell.scenery;
  }

  /// How far [p] is from the barrier ring, in pixels.
  double distanceToWall(Vector2 p) {
    final near = nearest(p);
    if (!near.distance.isFinite) return double.infinity;
    return (near.distance - _barrierAt(p, near)).abs();
  }

  /// Whether a [halfW] x [halfH] box centred on [p] only covers [cell]s.
  bool areaIs(Vector2 p, double halfW, double halfH, TrackCell cell) {
    for (final dx in const [-1.0, 0.0, 1.0]) {
      for (final dy in const [-1.0, 0.0, 1.0]) {
        if (cellAt(Vector2(p.x + dx * halfW, p.y + dy * halfH)) != cell) {
          return false;
        }
      }
    }
    return true;
  }

  /// Clamps [p] inside the barriers, keeping [radius] clearance.
  ///
  /// Returns `null` when the point is already legal, so the car can skip the
  /// allocation on every frame it stays on the road.
  Vector2? constrain(Vector2 p, double radius) {
    final near = nearest(p);
    if (!near.distance.isFinite || near.distance <= 0) return null;
    final limit = _barrierAt(p, near) - radius;
    if (near.distance <= limit) return null;
    final scale = limit / near.distance;
    return Vector2(
      near.x + (p.x - near.x) * scale,
      near.y + (p.y - near.y) * scale,
    );
  }

  /// Barrier distance that applies at [p], given its nearest-centreline data.
  ///
  /// The two sides differ on the inside of a corner, where the barrier is
  /// clamped to the curvature.
  double _barrierAt(
    Vector2 p,
    ({double distance, double s, double x, double y}) near,
  ) {
    final index = _segmentAt(near.s);
    final t = _tangent(index);
    final cross = t.x * (p.y - near.y) - t.y * (p.x - near.x);
    final distance = cross >= 0 ? _barrierPlus[index] : _barrierMinus[index];
    // Where the wall is clamped under the asphalt (a corner tighter than the
    // track), the car may still use the full asphalt but not the grass.
    return distance < halfWidth ? halfWidth : distance;
  }

  /// Lap progress in pixels, measured forward from the start/finish line.
  double progressAt(Vector2 p) => (nearest(p).s - _startS) % length;

  /// Point at arc length [s] (0 = start/finish).
  Vector2 pointAt(double s) {
    final points = centreline;
    final n = points.length;
    final d = s % length;
    final i = _segmentAt(d);
    final segLength = _cumulative[i + 1] - _cumulative[i];
    final t = segLength <= 0 ? 0.0 : (d - _cumulative[i]) / segLength;
    final a = points[i];
    final b = points[(i + 1) % n];
    return Vector2(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t);
  }

  /// Unit tangent at arc length [s].
  Vector2 tangentAtS(double s) {
    final points = centreline;
    final n = points.length;
    final i = _segmentAt(s % length);
    final a = points[i];
    final b = points[(i + 1) % n];
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    final len = math.sqrt(dx * dx + dy * dy);
    if (len <= 0) return Vector2(1, 0);
    return Vector2(dx / len, dy / len);
  }

  /// Same ring as [barrierPath], but as points, for block-by-block kerb art.
  List<Vector2> offsetPoints(double lateral) {
    final points = centreline;
    final n = points.length;
    final out = <Vector2>[];
    for (var i = 0; i < n; i++) {
      final t = _tangent(i);
      out.add(Vector2(
        points[i].x - t.y * lateral,
        points[i].y + t.x * lateral,
      ));
    }
    return out;
  }

  /// Barrier ring for [side] (`1` or `-1`), using the per-sample distance.
  ///
  /// The raw offset is not used as-is: pushing the centreline 100+ px out
  /// multiplies every small wiggle of the traced polyline, and at a hairpin
  /// the ring folds over itself into loops — the wall drawn as a tangle.
  /// [_unfoldRing] relaxes the ring and cuts those loops, leaving one simple
  /// closed outline for the painter.
  List<Vector2> barrierPoints(int side) => side > 0 ? _ringPlus : _ringMinus;

  late final List<Vector2> _ringPlus = _unfoldRing(_rawRing(1));
  late final List<Vector2> _ringMinus = _unfoldRing(_rawRing(-1));

  List<Vector2> _rawRing(int side) {
    final points = centreline;
    final n = points.length;
    final distances = side > 0 ? _barrierPlus : _barrierMinus;
    final out = <Vector2>[];
    for (var i = 0; i < n; i++) {
      final t = _tangent(i);
      final distance = distances[i] * side;
      out.add(Vector2(
        points[i].x - t.y * distance,
        points[i].y + t.x * distance,
      ));
    }
    return out;
  }

  /// Removes the folds from an offset ring.
  ///
  /// Four passes of "relax one step, cut every loop": relaxing takes the
  /// sharp kink out of the offset, cutting drops the stretch of ring that
  /// crossed an earlier part of itself. The pass is bounded to the last
  /// [_loopWindow] segments because a fold is always local (the longest loop
  /// on the shipped circuits spans ~4.5 m of wall).
  static List<Vector2> _unfoldRing(List<Vector2> ring) {
    if (ring.length < 8) return ring;
    // Open the ring on a straight, so no cut is ever needed across the seam.
    final start = _straightest(ring);
    var pts = <Vector2>[
      for (var i = 0; i < ring.length; i++) ring[(start + i) % ring.length],
    ];
    for (var pass = 0; pass < 4; pass++) {
      pts = _cutLoops(_relaxRing(pts));
    }
    return pts;
  }

  /// Index where the ring turns the least — the straightest place to open it.
  static int _straightest(List<Vector2> ring) {
    final n = ring.length;
    var best = 0;
    var bestTurn = double.infinity;
    for (var i = 0; i < n; i++) {
      final a = ring[(i - 1 + n) % n];
      final b = ring[i];
      final c = ring[(i + 1) % n];
      final x1 = b.x - a.x, y1 = b.y - a.y;
      final x2 = c.x - b.x, y2 = c.y - b.y;
      final l1 = math.sqrt(x1 * x1 + y1 * y1);
      final l2 = math.sqrt(x2 * x2 + y2 * y2);
      if (l1 < 1e-6 || l2 < 1e-6) continue;
      final cos = ((x1 * x2 + y1 * y2) / (l1 * l2)).clamp(-1.0, 1.0);
      final turn = math.acos(cos);
      if (turn < bestTurn) {
        bestTurn = turn;
        best = i;
      }
    }
    return best;
  }

  /// One 3-point average of the closed ring.
  static List<Vector2> _relaxRing(List<Vector2> ring) {
    final n = ring.length;
    final out = <Vector2>[];
    for (var i = 0; i < n; i++) {
      final a = ring[(i - 1 + n) % n];
      final b = ring[i];
      final c = ring[(i + 1) % n];
      out.add(Vector2(
        (a.x + b.x + c.x) / 3,
        (a.y + b.y + c.y) / 3,
      ));
    }
    return out;
  }

  /// How many segments back [_cutLoops] looks for the other half of a loop.
  static const int _loopWindow = 200;

  /// Drops the loops: walking the chain, when the newest segment crosses an
  /// earlier one the vertices in between are removed.
  static List<Vector2> _cutLoops(List<Vector2> ring) {
    final stack = <Vector2>[];
    for (final p in ring) {
      stack.add(p);
      var changed = true;
      while (changed && stack.length >= 5) {
        changed = false;
        final b = stack[stack.length - 2];
        final c = stack[stack.length - 1];
        final from = stack.length - 4 - _loopWindow;
        final start = from < 0 ? 0 : from;
        for (var i = start; i < stack.length - 4; i++) {
          if (_segmentsCross(stack[i], stack[i + 1], b, c)) {
            // Keep up to i, drop the loop, and let the newest point close it.
            stack.removeRange(i + 1, stack.length - 1);
            changed = true;
            break;
          }
        }
      }
    }
    return stack;
  }

  /// Whether the segments `ab` and `cd` properly cross.
  ///
  /// Solved as parameters `p = a + t·(b−a) = c + u·(d−c)` and both t and u have
  /// to fall strictly inside (0, 1). A plain orientation test reports a
  /// crossing whenever the four cross products flip sign, and the relaxed ring
  /// is full of near-collinear neighbours (6 px samples 4 px apart on a gentle
  /// arc): rounding noise there looks like a crossing and the cutter ate most
  /// of the ring. With t/u, parallel segments fail on the zero denominator and
  /// a near-miss fails because t or u lands outside (0, 1).
  static bool _segmentsCross(Vector2 a, Vector2 b, Vector2 c, Vector2 d) {
    const eps = 1e-6;
    final rx = b.x - a.x, ry = b.y - a.y;
    final sx = d.x - c.x, sy = d.y - c.y;
    final den = rx * sy - ry * sx;
    if (den.abs() < 1e-9) return false;
    final qx = c.x - a.x, qy = c.y - a.y;
    final t = (qx * sy - qy * sx) / den;
    final u = (qx * ry - qy * rx) / den;
    return t > eps && t < 1 - eps && u > eps && u < 1 - eps;
  }

  /// Barrier ring for [side] as a closed [Path].
  Path barrierPath(int side) => _buildPath(barrierPoints(side));

  int _segmentAt(double distance) {
    var lo = 0;
    var hi = centreline.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_cumulative[mid] <= distance) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return (lo - 1).clamp(0, centreline.length - 1);
  }

  Vector2 _tangent(int index) {
    final n = centreline.length;
    final a = centreline[(index - 1 + n) % n];
    final b = centreline[(index + 1) % n];
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    final len = math.sqrt(dx * dx + dy * dy);
    if (len <= 0) return Vector2(1, 0);
    return Vector2(dx / len, dy / len);
  }

  void _resolveRoute() {
    // The route is in metres, +y down, exactly as it was traced. The world is
    // that bounding box plus the layout's grass margin, in game pixels.
    var minX = double.infinity;
    var minY = double.infinity;
    var maxX = -double.infinity;
    var maxY = -double.infinity;
    for (final (x, y) in layout.route) {
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
    }

    final pad = layout.pad;
    final originX = minX - pad;
    final originY = minY - pad;
    worldWidth = (maxX - minX + 2 * pad) * pxPerMetre;
    worldHeight = (maxY - minY + 2 * pad) * pxPerMetre;

    _control = [
      for (final (x, y) in layout.route)
        Vector2((x - originX) * pxPerMetre, (y - originY) * pxPerMetre),
    ];

    // Where the car starts and where the start/finish line sits.
    final (sx, sy) = layout.route[layout.startIndex];
    _startPoint = Vector2(
      (sx - originX) * pxPerMetre,
      (sy - originY) * pxPerMetre,
    );
  }

  void _buildCentreline() {
    // Chaikin corner cutting rounds the traced polygon without overshooting:
    // the old Catmull-Rom spline produced 1.8 m cusps on the unevenly spaced
    // trace, which a 34 m wide ribbon turns into blobs. Three passes give ~568
    // control points; resampling then makes every offset and arc length cheap
    // and uniform.
    final rounded = _chaikin(_control, 3);
    centreline = _resample(rounded);

    final points = centreline;
    final n = points.length;
    _cumulative = List<double>.filled(n + 1, 0);
    for (var i = 0; i < n; i++) {
      _cumulative[i + 1] =
          _cumulative[i] + points[i].distanceTo(points[(i + 1) % n]);
    }
    length = _cumulative[n];
  }

  void _buildCurvature() {
    final points = centreline;
    final n = points.length;
    _radius = List<double>.filled(n, double.infinity);
    _turn = List<int>.filled(n, 0);

    // 7 samples = 10.5 m of arc on each side: long enough to measure a corner,
    // short enough not to blend two of them into one.
    const k = 7;
    for (var i = 0; i < n; i++) {
      final a = points[(i - k + n) % n];
      final b = points[i];
      final c = points[(i + k) % n];
      final ab = a.distanceTo(b);
      final bc = b.distanceTo(c);
      final ca = c.distanceTo(a);
      final cross = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
      final area = cross.abs() / 2;
      if (area < 1e-6) continue;
      _radius[i] = ab * bc * ca / (4 * area) / pxPerMetre;
      _turn[i] = cross >= 0 ? 1 : -1;
    }
  }

  static List<Vector2> _chaikin(List<Vector2> source, int iterations) {
    var points = source;
    for (var it = 0; it < iterations; it++) {
      final next = <Vector2>[];
      for (var i = 0; i < points.length; i++) {
        final a = points[i];
        final b = points[(i + 1) % points.length];
        next.add(Vector2(
          a.x * 0.75 + b.x * 0.25,
          a.y * 0.75 + b.y * 0.25,
        ));
        next.add(Vector2(
          a.x * 0.25 + b.x * 0.75,
          a.y * 0.25 + b.y * 0.75,
        ));
      }
      points = next;
    }
    return points;
  }

  static List<Vector2> _resample(List<Vector2> source) {
    final out = <Vector2>[];
    var need = sampleStep;

    for (var i = 0; i < source.length; i++) {
      final a = source[i];
      final b = source[(i + 1) % source.length];
      final segLength = a.distanceTo(b);
      if (segLength < 1e-6) continue;

      var covered = 0.0;
      while (segLength - covered >= need) {
        covered += need;
        final t = covered / segLength;
        out.add(Vector2(
          a.x + (b.x - a.x) * t,
          a.y + (b.y - a.y) * t,
        ));
        need = sampleStep;
      }
      need -= segLength - covered;
    }

    if (out.isEmpty) throw StateError('Track route produced no samples');
    return out;
  }

  static Path _buildPath(List<Vector2> points) {
    final path = Path()..moveTo(points.first.x, points.first.y);
    for (var i = 1; i < points.length; i++) {
      path.lineTo(points[i].x, points[i].y);
    }
    return path..close();
  }
}
