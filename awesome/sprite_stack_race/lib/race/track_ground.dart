import 'dart:math' as math;
import 'dart:ui';

import 'package:bonfire/bonfire.dart';

import 'track.dart';

/// Paints the Interlagos circuit once into a [Picture] and replays it every
/// frame.
///
/// This is the whole ground: run-off, kerbs, barriers, white edge lines and the
/// start/finish line. No texture, no tile atlas, no per-frame geometry — the
/// old perspective example baked a 4096² image (~67 MB) and rebuilt a screen
/// mesh every frame, which is what made it choke on a phone. A [Picture] of a
/// few stroked paths costs one draw call and lets the GPU clip whatever is off
/// screen.
///
/// Everything inside the asphalt is painted **after** the kerbs and walls, so
/// the offsets that fold over themselves on tight hairpins (radius smaller than
/// the 34 m track width) are simply covered by the tarmac instead of showing up
/// as zig-zags.
class TrackGround extends GameComponent {
  TrackGround(this.track) {
    size = track.mapSize;
    _picture = _build();
  }

  final Track track;
  late final Picture _picture;

  static const Color _asphalt = Color(0xFF3B3B40);
  static const Color _line = Color(0xFFE8E4DA);
  static const Color _kerbRed = Color(0xFFC8453F);
  static const Color _kerbWhite = Color(0xFFE8E4DA);
  static const Color _wallOuter = Color(0xFFB9C0CC);
  static const Color _wallInner = Color(0xFF8892A4);

  /// Tightest corner (metres) where the 3.6 m kerb band still fits outside the
  /// asphalt without folding over itself.
  static const double _minKerbRadius =
      (Track.halfWidth + Track.kerbWidth) / 0.85 / Track.pxPerMetre;

  @override
  int get priority => LayerPriority.MAP + 1;

  Paint _stroke(double width, Color color) => Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeJoin = StrokeJoin.round
    ..strokeCap = StrokeCap.round
    ..isAntiAlias = true
    ..color = color;

  Picture _build() {
    final recorder = PictureRecorder();
    final canvas = Canvas(recorder);
    final path = track.centrePath;

    // No run-off paint: the map itself is grass, so everything between the
    // kerb and the barrier is already green. That is the surface the car slows
    // down on when it runs wide.
    _paintKerbs(canvas);

    // Barriers. They are deliberately painted before the tarmac: on a hairpin
    // tighter than the track half-width the offset ring folds, and the asphalt
    // covers the fold instead of leaving a loop on screen.
    canvas.drawPath(
      track.barrierPath(1),
      _stroke(Track.wallWidth, _wallOuter),
    );
    canvas.drawPath(
      track.barrierPath(-1),
      _stroke(Track.wallWidth, _wallInner),
    );

    // The white line sits **inside** the asphalt edge: a full-width white
    // stroke, then the tarmac 1.2 m narrower on top of it.
    canvas.drawPath(path, _stroke(Track.trackWidth, _line));
    canvas.drawPath(
      path,
      _stroke(Track.trackWidth - 2 * Track.lineWidth, _asphalt),
    );

    _paintStartLine(canvas);
    _paintHelipad(canvas);

    return recorder.endRecording();
  }

  /// Concrete apron with a white H, on the grass beside a corner.
  ///
  /// The pad is part of the same cached [Picture] as the rest of the ground, so
  /// it costs nothing per frame. The H is rotated with [Track.helipadHeading]
  /// so the helicopter parks nose-in.
  void _paintHelipad(Canvas canvas) {
    final centre = track.helipad;
    final radius = Track.helipadRadius;

    canvas.save();
    canvas.translate(centre.x, centre.y);

    canvas.drawCircle(
      Offset.zero,
      radius,
      Paint()..color = const Color(0xFF6E747C),
    );
    canvas.drawCircle(
      Offset.zero,
      radius - 4,
      Paint()..color = const Color(0xFF5C626A),
    );
    // Dashed-looking outer ring: a solid ring plus four notches keeps it
    // readable at the camera zoom without a dash effect.
    canvas.drawCircle(Offset.zero, radius - 8, _stroke(2, _line));
    final notch = Paint()..color = const Color(0xFF5C626A);
    for (var i = 0; i < 4; i++) {
      canvas.drawCircle(
        Offset(
          math.cos(i * math.pi / 2) * (radius - 8),
          math.sin(i * math.pi / 2) * (radius - 8),
        ),
        5,
        notch,
      );
    }

    canvas.rotate(track.helipadHeading);
    final arm = radius * 0.42;
    final bar = radius * 0.60;
    final paint = Paint()
      ..color = _line
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(4.0, radius * 0.15)
      ..strokeCap = StrokeCap.square;
    canvas.drawLine(Offset(-bar, -arm), Offset(-bar, arm), paint);
    canvas.drawLine(Offset(bar, -arm), Offset(bar, arm), paint);
    canvas.drawLine(Offset(-bar, 0), Offset(bar, 0), paint);

    canvas.restore();
  }

  /// Red/white kerbs, only where the track actually corners.
  ///
  /// Kerbs are not an edge treatment for the whole lap: a real circuit puts them
  /// on the **inside** of a corner (entry through apex) and on the **outside**
  /// of the exit. The local radius decides whether a 9 m block is painted at
  /// all; the turn direction decides which side is the inside.
  ///
  /// The stripe phase is anchored to the apex block, so every corner starts on
  /// the same colour at the apex. Before, the phase came from the block's index
  /// on the lap, which gave each corner a different red/white offset.
  void _paintKerbs(Canvas canvas) {
    final n = track.centreline.length;
    if (n < 2) return;

    final step =
        math.max(1, (9.0 * Track.pxPerMetre / Track.sampleStep).round());
    final blocks = n ~/ step;
    if (blocks < 2) return;

    // Tightest radius inside each 9 m block, in metres.
    final tightest = List<double>.filled(blocks, double.infinity);
    final corner = List<bool>.filled(blocks, false);
    for (var b = 0; b < blocks; b++) {
      var r = double.infinity;
      for (var k = 0; k < step; k++) {
        final value = track.radiusAt(b * step + k);
        if (value < r) r = value;
      }
      tightest[b] = r;
      corner[b] = r < Track.kerbRadius;
    }

    _closeGaps(corner, 2);
    final runs = _runs(corner, minLength: 2);

    final rings = <int, (List<Vector2>, List<Vector2>)>{
      1: (
        track.offsetPoints(Track.halfWidth),
        track.offsetPoints(Track.halfWidth + Track.kerbWidth),
      ),
      -1: (
        track.offsetPoints(-Track.halfWidth),
        track.offsetPoints(-(Track.halfWidth + Track.kerbWidth)),
      ),
    };

    final red = Path();
    final white = Path();

    void paintBlock(int block, int side, {required int phase}) {
      final index = block % blocks;
      // A kerb band is 68..82 px wide; below this radius the offset ring would
      // fold over itself and paint stripes across the grass.
      if (tightest[index] < _minKerbRadius) return;

      final ring = rings[side]!;
      final i = index * step;
      final j = ((index + 1) % blocks) * step;
      final quad = Path()
        ..moveTo(ring.$1[i].x, ring.$1[i].y)
        ..lineTo(ring.$1[j].x, ring.$1[j].y)
        ..lineTo(ring.$2[j].x, ring.$2[j].y)
        ..lineTo(ring.$2[i].x, ring.$2[i].y)
        ..close();
      // The phase is the apex block, so every corner starts its stripes on the
      // same colour instead of inheriting wherever the lap happened to be.
      ((index - phase) % 2 == 0 ? red : white).addPath(quad, Offset.zero);
    }

    for (final (start, end) in runs) {
      // The tightest block is the apex: it sets the side the corner turns to.
      var apex = start;
      for (var b = start; b <= end; b++) {
        if (tightest[b % blocks] < tightest[apex % blocks]) apex = b;
      }

      final inside = track.turnAt((apex % blocks) * step) >= 0 ? 1 : -1;
      final outside = -inside;

      // Inside kerb: one block before the entry, through the apex, one past.
      for (var b = start - 1; b <= end + 1; b++) {
        paintBlock(b, inside, phase: apex);
      }
      // Outside kerb: the exit kerb, from the apex out.
      for (var b = apex; b <= end + 3; b++) {
        paintBlock(b, outside, phase: apex);
      }
    }

    canvas.drawPath(red, Paint()..color = _kerbRed);
    canvas.drawPath(white, Paint()..color = _kerbWhite);
  }

  /// Bridges one- and two-block holes inside a corner, so a noisy radius trace
  /// does not turn one corner into three kerb patches.
  static void _closeGaps(List<bool> mask, int maxGap) {
    final n = mask.length;
    var changed = true;
    while (changed) {
      changed = false;
      for (var i = 0; i < n; i++) {
        if (mask[i]) continue;

        var before = false;
        for (var k = 1; k <= maxGap && !before; k++) {
          before = mask[(i - k + n) % n];
        }
        var after = false;
        for (var k = 1; k <= maxGap && !after; k++) {
          after = mask[(i + k) % n];
        }
        if (before && after) {
          mask[i] = true;
          changed = true;
        }
      }
    }
  }

  /// Contiguous runs of `true`, in blocks. A run that crosses the start/finish
  /// line is returned with a negative start so callers can keep stepping
  /// through it (block indices are taken modulo the lap).
  static List<(int, int)> _runs(List<bool> mask, {required int minLength}) {
    final n = mask.length;
    final runs = <(int, int)>[];

    var i = 0;
    while (i < n) {
      if (!mask[i]) {
        i++;
        continue;
      }
      var end = i;
      while (end + 1 < n && mask[end + 1]) {
        end++;
      }
      if (end - i + 1 >= minLength) runs.add((i, end));
      i = end + 1;
    }

    if (runs.length > 1 && runs.first.$1 == 0 && runs.last.$2 == n - 1) {
      final (_, firstEnd) = runs.removeAt(0);
      final (lastStart, _) = runs.removeLast();
      runs.insert(0, (lastStart - n, firstEnd));
    }

    return runs;
  }

  /// Chequered start/finish line across the pit straight.
  void _paintStartLine(Canvas canvas) {
    final s = track.startS;
    final centre = track.pointAt(s);
    final tangent = track.tangentAtS(s);

    const columns = 16;
    const rows = 2;
    final cellWidth = Track.trackWidth / columns;
    final cellHeight = 1.0 * Track.pxPerMetre;

    canvas.save();
    canvas.translate(centre.x, centre.y);
    canvas.rotate(math.atan2(tangent.y, tangent.x));

    final paint = Paint()..style = PaintingStyle.fill;
    for (var row = 0; row < rows; row++) {
      for (var column = 0; column < columns; column++) {
        paint.color = (row + column).isEven ? _line : _asphalt;
        // After the rotation, canvas x runs *along* the track and y runs
        // across it: the band is thin in x and spans the full width in y.
        final along = (row - rows / 2) * cellHeight;
        final across = -Track.halfWidth + column * cellWidth;
        canvas.drawRect(
          Rect.fromLTWH(along, across, cellHeight, cellWidth),
          paint,
        );
      }
    }

    canvas.restore();
  }

  @override
  void render(Canvas canvas) {
    canvas.drawPicture(_picture);
  }

  @override
  void onRemove() {
    _picture.dispose();
    super.onRemove();
  }
}
