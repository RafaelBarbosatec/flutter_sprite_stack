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
  static const Color _runOff = Color(0xFFC9C4B6);
  static const Color _kerbRed = Color(0xFFC8453F);
  static const Color _kerbWhite = Color(0xFFE8E4DA);
  static const Color _wallOuter = Color(0xFFB9C0CC);
  static const Color _wallInner = Color(0xFF8892A4);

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

    // Run-off: a wide band that reaches the barriers. The asphalt and the
    // white line are painted on top of it later.
    canvas.drawPath(
      path,
      _stroke(
        Track.trackWidth + 2 * (Track.kerbWidth + Track.runOff),
        _runOff,
      ),
    );

    _paintKerbs(canvas);

    // Barriers. They are deliberately painted before the tarmac: on a hairpin
    // tighter than the track half-width the offset ring folds, and the asphalt
    // covers the fold instead of leaving a loop on screen.
    canvas.drawPath(
      track.offsetPath(Track.wallOffset),
      _stroke(Track.wallWidth, _wallOuter),
    );
    canvas.drawPath(
      track.offsetPath(-Track.wallOffset),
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

    return recorder.endRecording();
  }

  /// Red/white blocks along both edges, alternating every 9 m.
  ///
  /// All blocks of one colour go into a single [Path]: the picture is replayed
  /// every frame, and ~1000 individual draw calls would undo the point of
  /// replacing the sprite-stack grandstands.
  void _paintKerbs(Canvas canvas) {
    final n = track.centreline.length;
    if (n == 0) return;

    const blockMetres = 9.0;
    final step = math.max(
        1, (blockMetres * Track.pxPerMetre / Track.sampleStep).round());

    final red = Path();
    final white = Path();

    final rings = [
      (
        track.offsetPoints(Track.halfWidth),
        track.offsetPoints(Track.halfWidth + Track.kerbWidth),
      ),
      (
        track.offsetPoints(-Track.halfWidth),
        track.offsetPoints(-(Track.halfWidth + Track.kerbWidth)),
      ),
    ];

    for (final (inner, outer) in rings) {
      var isRed = true;
      for (var i = 0; i < n; i += step) {
        final j = (i + step) % n;
        final quad = Path()
          ..moveTo(inner[i].x, inner[i].y)
          ..lineTo(inner[j].x, inner[j].y)
          ..lineTo(outer[j].x, outer[j].y)
          ..lineTo(outer[i].x, outer[i].y)
          ..close();
        (isRed ? red : white).addPath(quad, Offset.zero);
        isRed = !isRed;
      }
    }

    canvas.drawPath(red, Paint()..color = _kerbRed);
    canvas.drawPath(white, Paint()..color = _kerbWhite);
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
        final left = -Track.halfWidth + column * cellWidth;
        final top = (row - rows / 2) * cellHeight;
        canvas.drawRect(
          Rect.fromLTWH(left, top, cellWidth, cellHeight),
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
