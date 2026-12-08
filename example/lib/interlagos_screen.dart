import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';

import 'f1_game/touch_controls.dart';

/// Interlagos drawn as a **perspective ground texture**.
///
/// The whole circuit — asphalt, kerbs, run-off, grass, lake and the pit lane —
/// is baked once into a 2000×2000 image and painted as one textured mesh by
/// [SpriteStackGroundTextureMode.perspective]. At 2000 texels over a 2000-unit
/// world that is **one texel per world unit**, so the floor and the sprite art
/// share the same pixel grid: no mosaic cells, no per-cell colour lookups, one
/// draw call.
///
/// Drive with WASD / arrows. The map button in the app bar pulls the camera up
/// so the whole lap is visible — the same texture, just seen from above.
class InterlagosScreen extends StatefulWidget {
  const InterlagosScreen({super.key});

  @override
  State<InterlagosScreen> createState() => _InterlagosScreenState();
}

class _InterlagosScreenState extends State<InterlagosScreen>
    with SingleTickerProviderStateMixin {
  /// World units are metres: the circuit sits in a 2000 m square.
  static const _worldExtent = 1000.0;

  /// Two texels per metre. The map covers -1000..1000 on both axes.
  static const _mapPixels = 4096;

  /// Track width in metres (Interlagos is 12–15 m; wider reads better at this
  /// camera distance and keeps the floor texture around 2 px per texel).
  static const _trackWidth = 34.0;

  /// Tightest radius the car can hold, in metres. Kept at the low-speed limit
  /// (`yawRate = v / R`) so crawling through a hairpin is always possible.
  static const _minTurnRadius = 7.0;

  /// Grip cap on lateral acceleration (m/s²). Higher than real rubber, so the
  /// car still rotates usefully at speed; only above ~30 m/s does it widen the
  /// cornering radius.
  static const _maxLateralAcceleration = 45.0;

  static const _bounds = SpriteStackWorldBounds.rect(
    Rect.fromLTRB(-920, -920, 920, 920),
    softMargin: 60,
  );

  final SpriteStackCache _cache = SpriteStackCache();
  final ValueNotifier<int> _frame = ValueNotifier<int>(0);
  final Set<LogicalKeyboardKey> _pressed = <LogicalKeyboardKey>{};
  final FocusNode _focus = FocusNode();

  /// On-screen controls, shared with the F1 game example.
  final DriveInput _touch = DriveInput();

  late final SpriteStackScene _scene;
  late final SpriteStackFollowCamera _follow;
  late final SpriteStackSceneObject _car;
  late final Ticker _ticker;

  SpriteStackGroundTexture? _texture;
  double _heading = 0;
  double _speed = 0;
  Duration _lastElapsed = Duration.zero;
  bool _loading = true;
  bool _mapView = false;
  String? _error;

  /// Canvas size, read by the map-view fit so the whole lap always fits.
  Size _viewport = const Size(800, 600);

  @override
  void initState() {
    super.initState();
    _scene = SpriteStackScene(
      camera: SpriteStackCamera.orbit(
        yaw: 0,
        pitch: 0.68,
        distance: 160,
        target: const SpriteStackPoint(0, 0, 6),
      ),
      zoom: 4.8,
      sky: const SpriteStackSky(
        top: Color(0xFF0A1622),
        horizon: Color(0xFF3C6376),
        bottom: Color(0xFF25352D),
      ),
      ground: const SpriteStackGround(
        extent: _worldExtent,
        step: 0,
        fill: Color(0xFF2A3A2C),
      ),
    );
    _follow = SpriteStackFollowCamera(
      lookAhead: 35,
      positionRate: 6,
      yawRate: 3,
      height: 6,
    );
    _ticker = createTicker(_tick)..start();
    _load();
  }

  Future<void> _load() async {
    try {
      final car = await _cache.load('sprites/car/slices.png', sliceCount: 15);
      final tree = await _cache.load('sprites/tree/slices.png', sliceCount: 43);
      // 24 m x 2.8 m module at 0.2 m per art pixel: 120 px wide, 14 slices.
      final pitWall =
          await _cache.load('sprites/pit_wall/slices.png', sliceCount: 14);
      final image = await _bakeCircuit();
      if (!mounted) return;

      _texture = SpriteStackGroundTexture.image(
        image,
        tileSize: _worldExtent * 2,
        offset: const Offset(-_worldExtent, -_worldExtent),
        repeat: false,
        // Mipmaps: at 2.2 px/texel the near floor is sharp (level 0) and the
        // distance stops shimmering. Without them the horizon turns to noise.
        filterQuality: ui.FilterQuality.medium,
      );

      // Start on the pit straight, pointing up it (towards the Senna S).
      final route = _interlagosRoute();
      final start = route[5];
      final next = route[6];
      _heading = math.atan2(next.dy - start.dy, next.dx - start.dx);
      _car = SpriteStackSceneObject(
        stack: car,
        position: SpriteStackPoint(start.dx, start.dy, 0),
        yaw: _heading - math.pi / 2,
        scale: 0.27,
      );

      _scene.objects.addAll([
        _car,
        for (final (x, y, yaw, scale) in const [
          (-620.0, -540.0, 0.4, 0.5),
          (-760.0, 140.0, 1.9, 0.6),
          (-430.0, 690.0, 2.7, 0.45),
          (520.0, 700.0, 0.9, 0.5),
          (790.0, 300.0, 1.4, 0.55),
          (650.0, -640.0, 2.2, 0.5),
          (140.0, -760.0, 0.2, 0.4),
          (-180.0, 520.0, 3.0, 0.45),
        ])
          SpriteStackSceneObject(
            stack: tree,
            position: SpriteStackPoint(x, y, 0),
            yaw: yaw,
            scale: scale,
          ),
      ]);

      // Pit wall along the main straight. The baked ground already paints the
      // pit lane at 26 m and its wall line at 34 m from the centreline, so the
      // props sit on that line and the 3D geometry agrees with the texture.
      // Modules are 24 m for two reasons: they tile the 555 m straight into 23
      // instances (each one a stack of 14 slices), and a longer billboard would
      // stop tracking the wall as the camera travels down the straight.
      final straightStart = route[4];
      final straightEnd = route[6];
      final straightVector = straightEnd - straightStart;
      final straightLength = straightVector.distance;
      final direction = straightVector / straightLength;
      final inward = Offset(direction.dy, -direction.dx);
      final wallOrigin = straightStart + inward * 34;
      final wallYaw = math.atan2(direction.dy, direction.dx);
      const wallModule = 24.0;
      final wallCount = (straightLength / wallModule).floor();
      _scene.objects.addAll([
        for (var i = 0; i < wallCount; i++)
          SpriteStackSceneObject(
            stack: pitWall,
            // Metres per art pixel: 120 px module = 24 m, 14 slices = 2.8 m.
            scale: 0.2,
            position: SpriteStackPoint(
              wallOrigin.dx + direction.dx * wallModule * (i + 0.5),
              wallOrigin.dy + direction.dy * wallModule * (i + 0.5),
              0,
            ),
            yaw: wallYaw,
            // One drop shadow per module would smear into a grey band.
            shadow: false,
            collider: const SpriteStackCollider(),
          ),
      ]);

      _scene.ground = SpriteStackGround(
        extent: _worldExtent,
        step: 0,
        fill: const Color(0xFF2A3A2C),
        texture: _texture,
        textureMode: SpriteStackGroundTextureMode.perspective,
      );
      setState(() => _loading = false);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$error';
      });
    }
  }

  /// Bakes the whole circuit into one image.
  ///
  /// The drawing happens in world metres and is scaled up to [_mapPixels], so
  /// the floor resolves two texels per metre. The route is traced from an aerial
  /// photo of the Autódromo José Carlos Pace: the long pit straight runs
  /// bottom-right to top-left, the Senna S sits at the top left, the Sol curve
  /// closes the top, and the Mergulho/Junção pair ends the lap.
  static Future<ui.Image> _bakeCircuit() async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    // World (-1000,-1000) lands on texture pixel (0,0), at map resolution.
    canvas.scale(_mapPixels / (_worldExtent * 2));
    canvas.translate(_worldExtent, _worldExtent);

    final world = Rect.fromLTWH(
      -_worldExtent,
      -_worldExtent,
      _worldExtent * 2,
      _worldExtent * 2,
    );
    canvas.drawRect(world, Paint()..color = const Color(0xFF4C6B4F));

    // Grass variation: soft blotches instead of a flat fill.
    final random = math.Random(11);
    for (var i = 0; i < 460; i++) {
      final centre = Offset(
        -_worldExtent + random.nextDouble() * _worldExtent * 2,
        -_worldExtent + random.nextDouble() * _worldExtent * 2,
      );
      final radius = 10 + random.nextDouble() * 34;
      canvas.drawCircle(
        centre,
        radius,
        Paint()
          ..color = random.nextBool()
              ? const Color(0x10324D35)
              : const Color(0x10102718),
      );
    }

    // The lake beside the circuit.
    final lake = _toWorld(const Offset(560, 125));
    canvas.drawOval(
      Rect.fromCenter(center: lake, width: 140, height: 205),
      Paint()..color = const Color(0xFF7FB6C9),
    );

    final route = _interlagosRoute();
    final track = _closedSpline(route);

    Paint stroke(double width, Color color) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round
      ..color = color;

    // Run-off, then the continuous white edge line, then flat asphalt. The
    // white stroke is 2.4 m wider than the asphalt, so 1.2 m of line survives
    // on each side. No grain: the asphalt is a flat colour on purpose.
    canvas.drawPath(track, stroke(_trackWidth + 12, const Color(0xFFC9C4B6)));
    canvas.drawPath(track, stroke(_trackWidth + 2.4, const Color(0xFFE8E4DA)));
    canvas.drawPath(track, stroke(_trackWidth, const Color(0xFF3B3B40)));

    _paintKerbs(canvas, track);
    _paintStartLine(canvas, route);

    // Pit lane and pit wall, on the inside of the main straight. The straight
    // is the long segment between route[4] and route[6].
    final a = route[4];
    final b = route[6];
    final direction = (b - a) / (b - a).distance;
    final inward = Offset(direction.dy, -direction.dx);
    final laneA = a + inward * 26;
    final laneB = b + inward * 26;
    canvas.drawLine(laneA, laneB, stroke(14, const Color(0xFF8E8A82)));
    // Pit wall: a thin white line just past the lane. A full pit building at
    // this scale reads as a runway, so the lane + wall are enough.
    canvas.drawLine(
      a + inward * 34,
      b + inward * 34,
      stroke(4, const Color(0xFFE8E4DA)),
    );

    final picture = recorder.endRecording();
    final image = await picture.toImage(_mapPixels, _mapPixels);
    picture.dispose();
    return image;
  }

  /// Red and white kerbs as alternating blocks along both edges.
  ///
  /// The blocks alternate every [block] metres, and each block edge sits on the
  /// path normal at [offset] from the centreline. On the inside of a hairpin
  /// that offset can be *larger than the corner radius*, and then the offset
  /// point crosses the corner centre and comes back on the other side: the
  /// ribbon folds over itself and paints those crossed zig-zags. So the offset
  /// is clamped to a fraction of the local radius of curvature; the kerb pulls
  /// slightly inwards at the apex instead of inverting.
  static void _paintKerbs(Canvas canvas, Path track) {
    const block = 9.0;
    const width = 3.6;
    // Just outside the 1.2 m white line, so the kerb does not cover it.
    const offset = _trackWidth / 2 + 1.2 + width / 2;
    final paint = Paint()
      ..strokeWidth = width
      ..strokeCap = StrokeCap.butt;

    for (final metric in track.computeMetrics()) {
      final total = metric.length;
      var distance = 0.0;
      var red = true;
      var from = _kerbEdge(metric, 0, offset);
      while (distance < total) {
        final next = math.min(distance + block, total);
        final to = _kerbEdge(metric, next, offset);
        paint.color = red ? const Color(0xFFC8453F) : const Color(0xFFE8E4DA);
        for (final side in const [-1.0, 1.0]) {
          canvas.drawLine(
            from.offsetPoint(side),
            to.offsetPoint(side),
            paint,
          );
        }
        red = !red;
        from = to;
        distance = next;
      }
    }
  }

  /// One point on the centreline, with what is needed to place the kerb edge.
  static _KerbEdge _kerbEdge(
      ui.PathMetric metric, double distance, double fallbackOffset) {
    Offset? at(double d) {
      final clamped = d.clamp(0.0, metric.length).toDouble();
      return metric.getTangentForOffset(clamped)?.position;
    }

    final here = metric
        .getTangentForOffset(distance.clamp(0.0, metric.length).toDouble());
    final tangent = here?.vector ?? const Offset(1, 0);
    final a = at(distance - 4);
    final b = at(distance);
    final c = at(distance + 4);
    var radius = double.infinity;
    var turn = 0.0;
    if (a != null && b != null && c != null) {
      final cross =
          (b.dx - a.dx) * (c.dy - a.dy) - (b.dy - a.dy) * (c.dx - a.dx);
      final area = cross.abs() / 2;
      if (area > 1e-6) {
        radius =
            (b - a).distance * (c - b).distance * (c - a).distance / (4 * area);
        turn = cross > 0 ? 1 : -1;
      }
    }
    return _KerbEdge(
      position: here?.position ?? Offset.zero,
      tangent: tangent,
      radius: radius,
      turn: turn,
      fallbackOffset: fallbackOffset,
    );
  }

  /// Chequered start/finish line across the pit straight.
  static void _paintStartLine(Canvas canvas, List<Offset> route) {
    final a = route[5];
    final b = route[6];
    final direction = (b - a) / (b - a).distance;
    final angle = math.atan2(direction.dy, direction.dx);
    const cells = 8;
    const depth = 2.0;
    final cell = _trackWidth / cells;
    final paint = Paint()..color = const Color(0xFFE8E4DA);
    canvas.save();
    canvas.translate(a.dx, a.dy);
    canvas.rotate(angle);
    // x runs along the track, y across it.
    for (var row = 0; row < 2; row++) {
      for (var column = 0; column < cells; column++) {
        if ((row + column).isEven) continue;
        canvas.drawRect(
          Rect.fromLTWH(
            -depth * (row + 1),
            -_trackWidth / 2 + column * cell,
            depth,
            cell,
          ),
          paint,
        );
      }
    }
    canvas.restore();
  }

  /// The circuit centreline, clockwise from the Junção.
  ///
  /// Traced from the aerial photo: the black stroke is thresholded, the largest
  /// connected component is skeletonised, the skeleton walk is turned into a
  /// polyline and simplified (Ramer–Douglas–Peucker, ~2 px). Coordinates are
  /// image pixels (980×980) converted to world metres, with +y down in both the
  /// image and the texture — the convention the ground texture uses.
  static List<Offset> _interlagosRoute() {
    const raw = <Offset>[
      Offset(8.6, 478.6),
      Offset(-20.0, 477.1),
      Offset(-47.1, 465.7),
      Offset(-81.4, 438.6),
      Offset(-101.4, 415.7),
      // Mid-straight: where the car starts.
      Offset(-258.0, 186.0),
      Offset(-414.3, -42.9),
      Offset(-440.0, -90.0),
      Offset(-455.7, -145.7),
      Offset(-435.7, -360.0),
      Offset(-432.9, -374.3),
      Offset(-415.7, -400.0),
      Offset(-368.6, -440.0),
      Offset(-205.7, -524.3),
      Offset(-164.3, -540.0),
      Offset(-127.1, -545.7),
      Offset(-92.9, -542.9),
      Offset(-65.7, -532.9),
      Offset(-47.1, -508.6),
      Offset(-50.0, -484.3),
      Offset(-87.1, -395.7),
      Offset(-111.4, -362.9),
      Offset(-144.3, -345.7),
      Offset(-185.7, -335.7),
      Offset(-240.0, -337.1),
      Offset(-348.6, -377.1),
      Offset(-368.6, -375.7),
      Offset(-384.3, -362.9),
      Offset(-381.4, -348.6),
      Offset(-342.9, -302.9),
      Offset(-304.3, -284.3),
      Offset(-245.7, -265.7),
      Offset(-231.4, -258.6),
      Offset(-217.1, -240.0),
      Offset(-220.0, -218.6),
      Offset(-234.3, -204.3),
      Offset(-250.0, -197.1),
      Offset(-278.6, -194.3),
      Offset(-321.4, -204.3),
      Offset(-347.1, -204.3),
      Offset(-377.1, -188.6),
      Offset(-381.4, -171.4),
      Offset(-375.7, -151.4),
      Offset(-332.9, -77.1),
      Offset(-308.6, -52.9),
      Offset(-264.3, -40.0),
      Offset(-202.9, -41.4),
      Offset(-145.7, -58.6),
      Offset(-114.3, -90.0),
      Offset(5.7, -338.6),
      Offset(30.0, -368.6),
      Offset(54.3, -384.3),
      Offset(95.7, -397.1),
      Offset(192.9, -407.1),
      Offset(231.4, -404.3),
      Offset(245.7, -397.1),
      Offset(261.4, -374.3),
      Offset(378.6, 55.7),
      Offset(411.4, 201.4),
      Offset(410.0, 241.4),
      Offset(394.3, 287.1),
      Offset(371.4, 320.0),
      Offset(338.6, 347.1),
      Offset(281.4, 372.9),
      Offset(230.0, 382.9),
      Offset(195.7, 382.9),
      Offset(131.4, 368.6),
      Offset(100.0, 368.6),
      Offset(75.7, 385.7),
      Offset(40.0, 458.6),
      Offset(27.1, 471.4),
      // The trace ends within 1.4 m of where it started; the closing segment
      // is implicit, so a duplicate vertex here would only add a zero-length
      // knot at the start/finish line.
    ];
    // `raw` is already in world metres, but with the trace's +y pointing down
    // (the same way the photo rows grow). Flip it to the camera's +y up.
    return <Offset>[for (final point in raw) Offset(point.dx, -point.dy)];
  }

  /// Image pixels → world metres.
  ///
  /// `+x` stays right and `+y` is **flipped**: the photo's rows grow downwards,
  /// while the camera's up axis is `+y`. Flipping here makes the map view show
  /// the circuit the same way the photo does (north up), and the bake uses the
  /// same conversion, so the texture follows.
  static Offset _toWorld(Offset imagePixels) {
    const scale = 1400 / 980;
    return Offset(
      (imagePixels.dx - 490) * scale,
      -(imagePixels.dy - 490) * scale,
    );
  }

  /// A closed **centripetal** Catmull–Rom spline through [points].
  ///
  /// Uniform Catmull–Rom (the previous version) overshoots when the traced
  /// points are unevenly spaced: wherever the trace doubled back it produced a
  /// tiny cusp — measured radii as small as **1.8 m** on this route. A 34 m
  /// wide stroke over a 1.8 m cusp paints a blob, and any geometry offset from
  /// the centreline folds over itself there. Centripetal parameterisation
  /// (`alpha = 0.5`) is free of cusps and loops by construction; on this route
  /// it lifts the minimum radius to ~10 m while keeping the layout.
  static Path _closedSpline(List<Offset> points) {
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    final count = points.length;
    double knot(Offset a, Offset b) =>
        math.pow(math.max((b - a).distance, 1e-6), 0.5).toDouble();

    for (var i = 0; i < count; i++) {
      final p0 = points[(i - 1 + count) % count];
      final p1 = points[i];
      final p2 = points[(i + 1) % count];
      final p3 = points[(i + 2) % count];
      final t0 = 0.0;
      final t1 = t0 + knot(p0, p1);
      final t2 = t1 + knot(p1, p2);
      final t3 = t2 + knot(p2, p3);
      // Barry–Goldman tangents for centripetal Catmull–Rom, converted to the
      // cubic Bézier control points Skia wants.
      final m1 = ((p1 - p0) / (t1 - t0) -
              (p2 - p0) / (t2 - t0) +
              (p2 - p1) / (t2 - t1)) *
          (t2 - t1);
      final m2 = ((p2 - p1) / (t2 - t1) -
              (p3 - p1) / (t3 - t1) +
              (p3 - p2) / (t3 - t2)) *
          (t2 - t1);
      final c1 = p1 + m1 / 3;
      final c2 = p2 - m2 / 3;
      path.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, p2.dx, p2.dy);
    }
    return path..close();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) {
      _pressed.remove(event.logicalKey);
    } else {
      _pressed.add(event.logicalKey);
    }
    if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.keyR) {
      _reset();
    }
    return KeyEventResult.handled;
  }

  void _reset() {
    if (_loading) return;
    final route = _interlagosRoute();
    final start = route[5];
    _heading = math.atan2(
      route[6].dy - start.dy,
      route[6].dx - start.dx,
    );
    _speed = 0;
    _car
      ..position = SpriteStackPoint(start.dx, start.dy, 0)
      ..yaw = _heading - math.pi / 2;
  }

  bool _held(LogicalKeyboardKey key) => _pressed.contains(key);

  void _drive(double dt) {
    final forward = _touch.gas ||
        _held(LogicalKeyboardKey.keyW) ||
        _held(LogicalKeyboardKey.arrowUp);
    final back = _touch.brake ||
        _held(LogicalKeyboardKey.keyS) ||
        _held(LogicalKeyboardKey.arrowDown);
    final left = _touch.left ||
        _held(LogicalKeyboardKey.keyA) ||
        _held(LogicalKeyboardKey.arrowLeft);
    final right = _touch.right ||
        _held(LogicalKeyboardKey.keyD) ||
        _held(LogicalKeyboardKey.arrowRight);

    if (forward) {
      _speed += 19 * dt;
    } else if (back) {
      _speed -= 26 * dt;
    } else {
      // Coasting: aerodynamic drag (proportional to speed) plus rolling
      // resistance (constant). The old `-speed * 0.9` halved the speed in
      // 0.77 s, so lifting off was as good as braking — which is why the
      // brake pedal was pointless and every corner could be taken by simply
      // letting go of the throttle.
      final drag = _speed.abs() * 0.06 * dt + 0.5 * dt;
      if (_speed > 0) {
        _speed = math.max(0, _speed - drag);
      } else if (_speed < 0) {
        _speed = math.min(0, _speed + drag);
      }
    }
    _speed = _speed.clamp(-24.0, 92.0).toDouble();

    if (left != right) {
      // Bicycle model instead of a flat yaw rate: a car turns at `v / R`, so a
      // constant yaw rate means the turning radius grows with speed and the
      // hairpins become impossible unless you crawl. Here the radius is
      // constant at low speed (7 m) and only widens once grip caps the lateral
      // acceleration — which is what makes "slow enough" actually work.
      final speed = _speed.abs();
      final yawRate = math.min(
        speed / _minTurnRadius,
        _maxLateralAcceleration / math.max(speed, 1.0),
      );
      _heading +=
          (left ? 1.0 : -1.0) * (_speed < 0 ? -1.0 : 1.0) * yawRate * dt;
    }

    final step = Offset(math.cos(_heading), math.sin(_heading)) * (_speed * dt);
    final moved = _scene.move(
      _car.position,
      delta: step,
      radius: 3,
      ignore: _car,
      bounds: _bounds,
    );
    if (moved.clampedToBounds) _speed *= 0.4;
    _car.position = moved.position;

    // Yaw follows the heading, never the step: reversing must not flip the car.
    _car.yaw = SpriteStackFollowCamera.approachAngle(
      _car.yaw,
      _heading - math.pi / 2,
      1 - math.exp(-12 * dt),
    );
  }

  void _tick(Duration elapsed) {
    final dt = _lastElapsed == Duration.zero
        ? 0.0
        : (elapsed - _lastElapsed).inMicroseconds / 1000000;
    _lastElapsed = elapsed;
    if (_loading || _error != null || dt <= 0) {
      _frame.value++;
      return;
    }

    _drive(dt);
    if (_mapView) {
      // Fit the whole circuit (867 x 1024 m, centred near (-22, -34)) into the
      // canvas with a 10% margin. Doing this from the viewport is what keeps the
      // map from being cropped on a small window.
      final fit = math.min(
            _viewport.width / 1000,
            _viewport.height / 1150,
          ) *
          0.9;
      _scene.zoom = fit;
      _scene.camera
        ..yaw = 0
        ..pitch = 1.52
        ..distance = 1500
        ..target = const SpriteStackPoint(-22, -34, 0);
    } else {
      _scene.camera
        ..pitch = 0.68
        ..distance = 160;
      _scene.zoom = 4.8;
      _follow.update(
        _scene.camera,
        subject: _car.position,
        yaw: _car.yaw,
        velocity: SpriteStackPoint(
          math.cos(_heading) * _speed.abs(),
          math.sin(_heading) * _speed.abs(),
          0,
        ),
        dt: dt,
      );
    }
    _scene.update(dt);
    _frame.value++;
  }

  @override
  void dispose() {
    _ticker.dispose();
    _focus.dispose();
    _frame.dispose();
    _cache.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Interlagos · perspective ground'),
        actions: [
          IconButton(
            tooltip: _mapView ? 'Back to the car' : 'See the whole circuit',
            icon: Icon(_mapView ? Icons.sports_score : Icons.map),
            onPressed: () => setState(() => _mapView = !_mapView),
          ),
        ],
      ),
      body: Focus(
        focusNode: _focus,
        autofocus: true,
        onKeyEvent: _onKey,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _focus.requestFocus,
          child: LayoutBuilder(
            builder: (context, constraints) {
              _viewport = Size(constraints.maxWidth, constraints.maxHeight);
              return Stack(
                children: [
                  Positioned.fill(
                    child: RepaintBoundary(
                      child:
                          CustomPaint(painter: _ScenePainter(_scene, _frame)),
                    ),
                  ),
                  if (_loading)
                    const Center(child: CircularProgressIndicator())
                  else if (_error != null)
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          _error!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.redAccent),
                        ),
                      ),
                    ),
                  if (!_loading && _error == null)
                    Positioned.fill(child: TouchControls(input: _touch)),
                  Positioned(
                    left: 12,
                    top: 12,
                    child: ValueListenableBuilder<int>(
                      valueListenable: _frame,
                      builder: (context, _, __) => _hud(),
                    ),
                  ),
                  const Positioned(
                    left: 12,
                    top: 78,
                    child: Text(
                      'WASD / arrows · R to reset · map button for the whole lap',
                      style: TextStyle(fontSize: 11, color: Colors.white54),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _hud() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${(_speed.abs() * 3.6).toStringAsFixed(0)} km/h',
            style: const TextStyle(
              fontSize: 13,
              color: Colors.white,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2),
          const Text(
            'Autódromo José Carlos Pace · 4.3 km',
            style: TextStyle(fontSize: 11, color: Colors.white70),
          ),
          const SizedBox(height: 2),
          Text(
            _mapView
                ? 'ground: perspective · 1 texel/m · map view'
                : 'ground: perspective · 1 texel/m · 1 draw',
            style: const TextStyle(fontSize: 10, color: Colors.white54),
          ),
        ],
      ),
    );
  }
}

class _ScenePainter extends CustomPainter {
  _ScenePainter(this.scene, Listenable repaint) : super(repaint: repaint);

  final SpriteStackScene scene;

  @override
  void paint(Canvas canvas, Size size) => scene.paint(canvas, size);

  @override
  bool shouldRepaint(covariant _ScenePainter oldDelegate) =>
      oldDelegate.scene != scene;
}

/// One sample of the track centreline, with the local curvature.
///
/// Used to place both kerb edges: the offset is normally the distance from the
/// centreline to the kerb, but it is clamped on the inside of the corner so the
/// edge can never pass the centre of curvature (which is what produced the
/// folded, zig-zagging blocks in the hairpins).
class _KerbEdge {
  const _KerbEdge({
    required this.position,
    required this.tangent,
    required this.radius,
    required this.turn,
    required this.fallbackOffset,
  });

  /// Fraction of the corner radius the kerb may reach. Below 1 so the two
  /// edges of the block never meet in a point at the apex.
  static const double _maxRadiusFraction = 0.8;

  final Offset position;

  /// Unit tangent along the direction of travel.
  final Offset tangent;

  /// Radius of curvature in metres; [double.infinity] on a straight.
  final double radius;

  /// `+1` when the track turns left, `-1` when it turns right, `0` on a
  /// straight. The centre of curvature sits on `+normal` for a left turn.
  final double turn;

  final double fallbackOffset;

  /// Point on the kerb centreline for `side` (`-1` right, `+1` left).
  Offset offsetPoint(double side) {
    var length = fallbackOffset;
    // `turn * side > 0` means this side is the inside of the corner.
    if (turn * side > 0 && radius * _maxRadiusFraction < length) {
      length = radius * _maxRadiusFraction;
    }
    return position + Offset(-tangent.dy, tangent.dx) * (side * length);
  }
}
