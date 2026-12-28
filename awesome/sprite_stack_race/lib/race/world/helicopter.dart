import 'dart:math' as math;
import 'dart:ui';

import 'package:bonfire/bonfire.dart';
import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';

import '../track/track.dart';

/// Where the helicopter is in its loop.
enum HelicopterPhase { parked, takeoff, patrol, approach }

/// Scripted flight for the circuit helicopter.
///
/// Parked on the pad → lift off → patrol a stretch of the track → come back and
/// land. Pure logic (no canvas, no assets) so the cycle can be tested without
/// loading the atlas; [Helicopter] only renders what this reports.
class HelicopterFlight {
  HelicopterFlight({
    required this.track,
    this.parkedSeconds = 12,
    this.takeoffSeconds = 3,
    this.cruiseAltitude = 120,
    this.patrolDistance = 1200,
    this.speed = 320,
    this.frameCount = 8,
    this.frameDuration = 0.055,
    this.rotorIdleRate = 0.12,
    this.rotorFlightRate = 5.5,
  }) {
    position = track.helipad.clone();
    heading = track.helipadHeading;
    _s = track.nearest(track.helipad).s;
  }

  final Track track;

  /// How long it sits on the pad between flights.
  final double parkedSeconds;

  /// How long the vertical climb takes.
  final double takeoffSeconds;

  /// Cruise height above the ground, in world pixels.
  final double cruiseAltitude;

  /// How much of the circuit it patrols before turning back.
  final double patrolDistance;

  /// Cruise speed, in world pixels per second.
  final double speed;

  /// Rotor frames in the atlas.
  final int frameCount;

  /// Seconds per rotor frame at full speed.
  final double frameDuration;

  /// Rotor speed multiplier while the aircraft sits on the pad (idle).
  final double rotorIdleRate;

  /// Rotor speed multiplier once airborne.
  ///
  /// The atlas has eight frames per **quarter turn**: four identical blades
  /// make the visual cycle 90°. At `5.5` a full revolution takes ~0.32 s, which
  /// reads as a spinning rotor instead of a slowly waving one. The step is
  /// capped in [_spinRotor] so a slow frame rate cannot strobe it backwards.
  final double rotorFlightRate;

  /// Ground point under the aircraft; [altitude] is separate.
  late Vector2 position;

  /// Height above the ground, in world pixels.
  double altitude = 0;

  /// Direction of travel, in radians.
  double heading = 0;

  /// Rotor frame to draw (`0..frameCount-1`).
  int frame = 0;

  /// Rotor speed multiplier currently being applied.
  double get rotorRate => _rotorRate;

  /// Rotor angle in turns (`1` = a full revolution). Exposed for tests and
  /// debug overlays; the renderer only needs [frame].
  double get rotorTurns => _rotorFrames / (frameCount * 4);

  /// Yaw to hand the stack renderer for the current [heading].
  ///
  /// The atlas faces *down* at yaw 0, exactly like the car's, so the heading
  /// becomes a sprite yaw with a negative quarter turn. Adding the turn instead
  /// (the mirror case) drew the aircraft flying tail-first.
  double get spriteYaw => heading - math.pi / 2;

  /// Seconds since the cycle started, used for the hover bob.
  double time = 0;

  HelicopterPhase get phase => _phase;
  HelicopterPhase _phase = HelicopterPhase.parked;

  double _phaseTime = 0;
  double _s = 0;
  double _rotorFrames = 0;
  double _rotorRate = 0;

  Vector2 _approachFrom = Vector2.zero();
  double _approachAltitude = 0;
  double _approachDuration = 1;

  void update(double dt) {
    if (dt <= 0) return;
    time += dt;
    _phaseTime += dt;

    switch (_phase) {
      case HelicopterPhase.parked:
        altitude = 0;
        // Settle the nose towards the painted H.
        heading = _approachAngle(
          heading,
          track.helipadHeading,
          1 - math.exp(-2 * dt),
        );
        _spinRotor(dt, rotorIdleRate);
        if (_phaseTime >= parkedSeconds) {
          _enter(HelicopterPhase.takeoff);
        }

      case HelicopterPhase.takeoff:
        final t = (_phaseTime / takeoffSeconds).clamp(0.0, 1.0);
        final eased = _smooth(t);
        altitude = cruiseAltitude * eased;
        final target = track.pointAt(_s);
        position = Vector2(
          track.helipad.x + (target.x - track.helipad.x) * eased,
          track.helipad.y + (target.y - track.helipad.y) * eased,
        );
        heading = _approachAngle(
          heading,
          math.atan2(target.y - track.helipad.y, target.x - track.helipad.x),
          1 - math.exp(-6 * dt),
        );
        _spinRotor(
          dt,
          rotorIdleRate + (rotorFlightRate - rotorIdleRate) * t,
        );
        if (t >= 1) _enter(HelicopterPhase.patrol);

      case HelicopterPhase.patrol:
        _s += speed * dt;
        position = track.pointAt(_s);
        final tangent = track.tangentAtS(_s);
        heading = math.atan2(tangent.y, tangent.x);
        altitude = cruiseAltitude + math.sin(time * 2.2) * 5;
        _spinRotor(dt, rotorFlightRate);
        if (_phaseTime >= patrolDistance / speed) {
          _enter(HelicopterPhase.approach);
        }

      case HelicopterPhase.approach:
        final t = (_phaseTime / _approachDuration).clamp(0.0, 1.0);
        final eased = _smooth(t);
        position = Vector2(
          _approachFrom.x + (track.helipad.x - _approachFrom.x) * eased,
          _approachFrom.y + (track.helipad.y - _approachFrom.y) * eased,
        );
        altitude = _approachAltitude * (1 - _easeIn(t));
        heading = _approachAngle(
          heading,
          math.atan2(
            track.helipad.y - _approachFrom.y,
            track.helipad.x - _approachFrom.x,
          ),
          1 - math.exp(-4 * dt),
        );
        _spinRotor(dt, rotorFlightRate * 0.9);
        if (t >= 1) {
          position = track.helipad.clone();
          altitude = 0;
          _enter(HelicopterPhase.parked);
        }
    }
  }

  void _enter(HelicopterPhase phase) {
    _phase = phase;
    _phaseTime = 0;

    switch (phase) {
      case HelicopterPhase.takeoff:
        _s = track.nearest(track.helipad).s;
      case HelicopterPhase.approach:
        _approachFrom = position.clone();
        _approachAltitude = altitude;
        final distance = _approachFrom.distanceTo(track.helipad);
        _approachDuration = math.max(3.0, distance / (speed * 1.1));
      case HelicopterPhase.parked:
      case HelicopterPhase.patrol:
        break;
    }
  }

  /// Largest advance, in atlas frames, that still reads as forward motion.
  ///
  /// The four identical blades make the visual cycle 90° long, which is eight
  /// atlas frames. Half of that is the Nyquist limit: beyond it the eye reads
  /// the jump as a rotation the other way. Capping the per-tick step means a
  /// device running at 20 fps sees slower blades, never reversed ones.
  double get _maxRotorStep => frameCount / 2 * 0.875;

  void _spinRotor(double dt, double rate) {
    _rotorRate = rate;
    final step = math.min(dt * rate / frameDuration, _maxRotorStep);
    _rotorFrames += step;
    frame = _rotorFrames.floor() % frameCount;
  }

  /// Shortest-arc approach, so a heading never spins the long way round.
  static double _approachAngle(double from, double to, double factor) {
    final delta = (to - from + math.pi) % (2 * math.pi) - math.pi;
    return from + delta * factor.clamp(0.0, 1.0);
  }

  static double _smooth(double t) => t * t * (3 - 2 * t);
  static double _easeIn(double t) => t * t;
}

/// The animated circuit helicopter, drawn from its 8-frame rotor atlas.
///
/// It renders **above** the ground Y-sort on purpose: an aircraft is not at its
/// shadow's depth, so it must not be sorted behind a tree it is flying over.
class Helicopter extends GameComponent {
  Helicopter({required this.track, this.onError}) {
    _flight = HelicopterFlight(track: track);
    size = Vector2.all(68);
    position = track.helipad - size / 2;
  }

  final Track track;
  final void Function(Object error)? onError;

  late final HelicopterFlight _flight;
  SpriteStack? _stack;
  HelicopterVisual? _visual;

  @override
  int get priority => LayerPriority.MAP + 10000;

  @override
  Future<void> onLoad() async {
    try {
      final stack = await SpriteStack.load(
        'sprites/helicopter/frames.png',
        sliceCount: 24,
        frameCount: 8,
      );
      _stack = stack;
      _visual = HelicopterVisual(stack, scale: 1.1, buckets: 16)..warmUp();
      size = Vector2(
        _visual!.footprint.width,
        _visual!.footprint.height,
      );
      position = track.helipad - size / 2;
    } catch (error) {
      onError?.call(error);
    }
    return super.onLoad();
  }

  @override
  void update(double dt) {
    _flight.update(dt);
    position = _flight.position - size / 2;
    super.update(dt);
  }

  /// How fast the ground shadow spreads and fades per pixel of altitude:
  /// `f = 1 + z * spread`, the core's `shadowHeightSpread` rule.
  static const double shadowHeightSpread = 0.01;

  /// The shadow's alpha on the ground, before the height spread.
  static const double shadowAlpha = 0.30;

  @override
  void render(Canvas canvas) {
    super.render(canvas);
    final visual = _visual;
    if (visual == null) return;

    final altitude = _flight.altitude;
    canvas.save();
    canvas.translate(size.x / 2, size.y / 2);

    // The stack's own footprint stays on the ground while the aircraft climbs,
    // spreading and fading with the height, instead of a painted oval: at 120
    // units up it is a little over twice as wide at a little under half the
    // opacity.
    final factor = 1 + altitude * shadowHeightSpread;
    visual.paintShadow(
      canvas,
      _flight.spriteYaw,
      _flight.frame,
      factor: factor,
      alpha: shadowAlpha / factor,
    );

    // The art faces *down* at yaw 0, like the car's; [HelicopterFlight.spriteYaw]
    // applies the negative quarter turn. (Adding it left the aircraft flying
    // tail-first.)
    canvas.translate(0, -altitude);
    visual.paint(canvas, _flight.spriteYaw, _flight.frame);
    canvas.restore();
  }

  @override
  void onRemove() {
    _visual?.dispose();
    _stack?.dispose();
    super.onRemove();
  }
}

/// Pre-renders the helicopter atlas into one [Picture] per (rotor frame, yaw
/// bucket), plus the ground shadow of each pair.
///
/// Same idea as the scenery's `SpriteStackImageTurntable`: the rasterizer is too
/// expensive to run every frame, but a few seconds of warm-up buys a picture
/// that replays with a single `drawPicture`. The body is baked without a
/// shadow — the aircraft is drawn lifted off the ground — and the shadow is a
/// second picture baked with `SpriteStackShadowMode.only`, the stack's real
/// footprint, that [Helicopter] scales and fades with the altitude.
class HelicopterVisual {
  HelicopterVisual(
    this.stack, {
    this.scale = 1,
    this.buckets = 16,
  }) : footprint = Size(
          stack.sliceWidth * scale,
          stack.sliceHeight *
              SpriteStack.squashFor(SpriteStack.defaultPitch) *
              scale,
        );

  final SpriteStack stack;
  final double scale;
  final int buckets;

  /// Size of the ground slice on screen.
  final Size footprint;

  final Map<int, Picture> _cache = {};
  final Map<int, Picture> _shadowCache = {};

  int _bucketFor(double yaw) {
    final turn = (yaw / (2 * math.pi)) % 1.0;
    return (turn * buckets).round() % buckets;
  }

  Picture _pictureFor(int frame, int bucket) {
    final key = frame * buckets + bucket;
    return _cache.putIfAbsent(key, () {
      final recorder = PictureRecorder();
      final canvas = Canvas(recorder);
      stack.render(
        canvas,
        position: Offset(0, footprint.height / 2),
        yaw: bucket * 2 * math.pi / buckets,
        pitch: SpriteStack.defaultPitch,
        scale: scale,
        spacing: 1,
        frame: frame,
        shadow: SpriteStackShadowMode.none,
      );
      return recorder.endRecording();
    });
  }

  /// The shadow of (frame, bucket): the core's projected footprint, opaque
  /// black so the caller can fade it without baking one picture per alpha.
  Picture _shadowFor(int frame, int bucket) {
    final key = frame * buckets + bucket;
    return _shadowCache.putIfAbsent(key, () {
      final recorder = PictureRecorder();
      final canvas = Canvas(recorder);
      stack.render(
        canvas,
        position: Offset(0, footprint.height / 2),
        yaw: bucket * 2 * math.pi / buckets,
        pitch: SpriteStack.defaultPitch,
        scale: scale,
        spacing: 1,
        frame: frame,
        shadow: SpriteStackShadowMode.only,
        shadowColor: const Color(0xFF000000),
      );
      return recorder.endRecording();
    });
  }

  /// Renders every frame/yaw pair now, so the first turn does not hitch.
  void warmUp() {
    for (var frame = 0; frame < stack.frameCount; frame++) {
      for (var bucket = 0; bucket < buckets; bucket++) {
        _pictureFor(frame, bucket);
        _shadowFor(frame, bucket);
      }
    }
  }

  /// Draws the aircraft with its ground-slice centre at the canvas origin.
  void paint(Canvas canvas, double yaw, int frame) {
    canvas.drawPicture(_pictureFor(frame, _bucketFor(yaw)));
  }

  /// Draws the ground shadow with its ground point at the canvas origin —
  /// call it before the body, without the altitude lift.
  ///
  /// [factor] scales the shadow about that point (it spreads in place under
  /// the aircraft) and [alpha] fades it; both come from the height spread.
  void paintShadow(
    Canvas canvas,
    double yaw,
    int frame, {
    required double factor,
    required double alpha,
  }) {
    if (factor <= 0 || alpha <= 0) return;
    canvas.save();
    canvas.scale(factor);
    canvas.saveLayer(
      Rect.fromCenter(
        center: Offset.zero,
        width: footprint.width * 2 + 32,
        height: footprint.height * 2 + 32,
      ),
      Paint()..color = Color.fromRGBO(0, 0, 0, alpha),
    );
    canvas.drawPicture(_shadowFor(frame, _bucketFor(yaw)));
    canvas.restore();
    canvas.restore();
  }

  void dispose() {
    for (final picture in _cache.values) {
      picture.dispose();
    }
    _cache.clear();
    for (final picture in _shadowCache.values) {
      picture.dispose();
    }
    _shadowCache.clear();
  }
}
