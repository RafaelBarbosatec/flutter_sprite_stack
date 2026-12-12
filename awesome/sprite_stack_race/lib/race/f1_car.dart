import 'dart:math' as math;

import 'package:bonfire/bonfire.dart';
import 'package:flutter/services.dart';
import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';

import 'cached_stack.dart';
import 'car_spec.dart';
import 'livery.dart';
import 'race_state.dart';
import 'skid_marks.dart';
import 'smoke.dart';
import 'touch_controls.dart';
import 'track.dart';

/// Player-controlled Formula 1 car drawn with a sprite stack.
///
/// The stack art faces *down* at yaw 0, so `yaw = heading - pi / 2`.
class F1Car extends Player with WithCollision {
  F1Car({
    required Vector2 center,
    required this.spec,
    required this.track,
    required this.race,
    required this.touch,
    this.skids,
    this.onError,
    double heading = 0,
  })  : _heading = heading,
        super(
          position: center - Vector2.all(_bodySize / 2),
          size: Vector2.all(_bodySize),
          speed: 0,
        ) {
    setupMovementByJoystick(enabled: false);
  }

  /// Collision box and everything the car's looks and physics come from.
  static const double _bodySize = 36;

  final CarSpec spec;
  final Track track;
  final RaceState race;

  /// On-screen controls (steering buttons and pedals).
  final DriveInput touch;

  /// Marks left on the asphalt while braking.
  final SkidMarks? skids;

  /// Called if the car's sprite stack fails to load, instead of rethrowing.
  final void Function(Object error)? onError;

  CachedStack? _visual;
  SpriteStack? _stack;

  double _heading;
  double _speed = 0;
  bool _braking = false;

  /// Rear-wheel positions of the previous frame, for the next skid segment.
  Vector2? _lastSkidLeft;
  Vector2? _lastSkidRight;

  JoystickMoveDirectional _keyDirectional = JoystickMoveDirectional.IDLE;
  bool _handbrake = false;

  final math.Random _random = math.Random();
  double _smokeClock = 0;

  /// Lap progress (pixels from the start/finish line) on the previous frame.
  double? _progress;

  @override
  Future<void> onLoad() async {
    try {
      var stack = await SpriteStack.load(
        spec.asset,
        sliceCount: spec.slices,
      );

      // Recolour the strip before baking: the palette swap only needs to run
      // once per race, and every baked yaw inherits it.
      final livery = spec.livery;
      if (livery != null) {
        final painted = await applyLivery(
          stack,
          fromHue: spec.liveryHue,
          toHue: livery.hue,
          window: livery.window,
          minSaturation: livery.minSaturation,
        );
        if (!identical(painted, stack)) {
          stack.dispose();
          stack = painted;
        }
      }
      _stack = stack;

      final visual = CachedStack(stack, scale: spec.scale, buckets: 90);
      // Bake to a texture at load: the player car is drawn every frame, and a
      // picture would replay its colour-grouped points each time.
      await visual.bake();
      _visual = visual;
    } catch (e) {
      onError?.call(e);
    }
    return super.onLoad();
  }

  @override
  void onMount() {
    add(CircleHitbox(radius: _bodySize / 2, position: Vector2.zero()));
    // Hitting a barrier scrubs speed.
    collision.onMovementBlockedListener((other, data) => _speed *= 0.6);
    super.onMount();
  }

  @override
  void onRemove() {
    _visual?.dispose();
    _stack?.dispose();
    super.onRemove();
  }

  @override
  void update(double dt) {
    _drive(dt);
    super.update(dt);
    _emitSkids();
    _emitSmoke(dt);
    _trackRace(dt);
  }

  /// Exhaust smoke: more and bigger puffs the faster (or harder) the car goes.
  void _emitSmoke(double dt) {
    final speed = _speed.abs();
    if (speed < 25 || !hasGameRef) return;

    final load = (speed / spec.maxSpeed).clamp(0.0, 1.0);
    _smokeClock += dt;
    final interval = 0.11 - 0.07 * load;
    if (_smokeClock < interval) return;
    _smokeClock = 0;

    // Rear of the car along the heading (the exhaust sits ~21 px behind the
    // centre and ~4 px above the ground in the stack).
    final dir = Vector2(math.cos(_heading), math.sin(_heading));
    final back = _speed >= 0 ? -dir : dir;
    final origin = center + back * 21 + Vector2(0, -4);
    final jitter = Vector2(
      (_random.nextDouble() - 0.5) * 8,
      (_random.nextDouble() - 0.5) * 8,
    );

    gameRef.add(
      buildSmokePuff(
        position: origin + jitter,
        velocity: back * (18 + 30 * load) + jitter * 1.5,
        random: _random,
        priority: priority + 1,
        intensity: load,
      ),
    );
  }

  @override
  void onJoystickChangeDirectional(JoystickDirectionalEvent event) {
    _keyDirectional = event.directional;
    super.onJoystickChangeDirectional(event);
  }

  @override
  void onJoystickAction(JoystickActionEvent event) {
    if (event.id == LogicalKeyboardKey.space) {
      _handbrake = event.event == ActionEvent.DOWN;
    }
    super.onJoystickAction(event);
  }

  void _drive(double dt) {
    var throttle = 0.0;
    var steer = 0.0;

    switch (_keyDirectional) {
      case JoystickMoveDirectional.MOVE_UP:
        throttle += 1;
        break;
      case JoystickMoveDirectional.MOVE_UP_LEFT:
        throttle += 1;
        steer -= 1;
        break;
      case JoystickMoveDirectional.MOVE_UP_RIGHT:
        throttle += 1;
        steer += 1;
        break;
      case JoystickMoveDirectional.MOVE_DOWN:
        throttle -= 1;
        break;
      case JoystickMoveDirectional.MOVE_DOWN_LEFT:
        throttle -= 1;
        steer -= 1;
        break;
      case JoystickMoveDirectional.MOVE_DOWN_RIGHT:
        throttle -= 1;
        steer += 1;
        break;
      case JoystickMoveDirectional.MOVE_LEFT:
        steer -= 1;
        break;
      case JoystickMoveDirectional.MOVE_RIGHT:
        steer += 1;
        break;
      case JoystickMoveDirectional.IDLE:
        break;
    }

    final handbrake = _handbrake;

    // On-screen controls add to the keyboard input.
    if (touch.gas) throttle += 1;
    if (touch.brake) throttle -= 1;
    if (touch.left) steer -= 1;
    if (touch.right) steer += 1;
    throttle = throttle.clamp(-1.0, 1.0);
    steer = steer.clamp(-1.0, 1.0);

    // Braking hard enough to leave a mark (the handbrake always does).
    _braking = (throttle < 0 && _speed > 20) || handbrake;

    // Kerb, run-off and grass all scrub speed; only full asphalt is fast.
    final offTrack = track.cellAt(center) != TrackCell.asphalt;
    final topSpeed = offTrack ? spec.maxGrassSpeed : spec.maxSpeed;

    if (throttle > 0) {
      _speed += spec.accelRate * dt * (_speed < 0 ? 3 : 1);
    } else if (throttle < 0) {
      _speed -= (_speed > 5 ? spec.brakeRate : spec.accelRate * 0.6) * dt;
    } else {
      // Coasting drag.
      _speed -= _speed * (offTrack ? 2.5 : 0.45) * dt;
    }
    if (handbrake) {
      _speed -= _speed.sign * math.min(_speed.abs(), spec.brakeRate * dt);
    }
    if (_speed > topSpeed) {
      _speed = math.max(topSpeed, _speed - 700 * dt);
    }
    _speed = _speed.clamp(-spec.maxReverse, spec.maxSpeed);

    final grip = (_speed / 140).clamp(-1.0, 1.0);
    // Less steering lock at high speed.
    final lock = 1 - 0.55 * (_speed.abs() / spec.maxSpeed);
    _heading += steer * spec.turnRate * lock * grip * dt;

    if (_speed.abs() < 1) {
      _speed = 0;
      stop();
    } else {
      moveByAngle(_speed >= 0 ? _heading : _heading + math.pi,
          speed: _speed.abs());

      // The barriers are analytic: the tile map is flat grass, so Bonfire has
      // nothing to collide against out there. Clamping the centre instead of
      // using tile collision keeps the barrier smooth on corners instead of
      // following a 64 px staircase.
      final fixed = track.constrain(center, _bodySize / 2);
      if (fixed != null) {
        position = fixed - Vector2.all(_bodySize / 2);
        _speed *= 0.6;
      }
    }
  }

  /// Leaves two black strips behind the rear wheels while the brake is on.
  void _emitSkids() {
    final marks = skids;
    if (marks == null) return;

    final leaving = _braking &&
        _speed.abs() > 40 &&
        track.cellAt(center) == TrackCell.asphalt;
    if (!leaving) {
      _lastSkidLeft = null;
      _lastSkidRight = null;
      return;
    }

    final forward = Vector2(math.cos(_heading), math.sin(_heading));
    final side = Vector2(-forward.y, forward.x);
    final rear = center - forward * 11;
    final left = rear - side * 9;
    final right = rear + side * 9;

    final lastLeft = _lastSkidLeft;
    final lastRight = _lastSkidRight;
    if (lastLeft != null && lastRight != null) {
      marks.addMark(lastLeft, left);
      marks.addMark(lastRight, right);
    }

    _lastSkidLeft = left;
    _lastSkidRight = right;
  }

  void _trackRace(double dt) {
    race.tick(
      dt,
      _speed.abs() / Track.pxPerMetre * 3.6,
      signedSpeedPx: _speed,
    );
    if (!race.started && _speed.abs() > 10) {
      // Timer starts on the first throttle press.
      race.startRace();
    }

    final progress = track.progressAt(center);
    final previous = _progress;
    _progress = progress;
    if (previous == null) return;

    // The lap ticks when progress wraps past the start/finish line. Crossing it
    // the other way (0.1 -> 0.9) does not match, so driving backwards never
    // scores a lap.
    final lap = track.length;
    if (previous > lap * 0.75 && progress < lap * 0.25) {
      if (race.started) race.completeLap();
    }
  }

  @override
  void render(Canvas canvas) {
    super.render(canvas);
    final visual = _visual;
    if (visual == null) return;
    canvas.save();
    canvas.translate(size.x / 2, size.y / 2);
    visual.paint(canvas, _heading - math.pi / 2);
    canvas.restore();
  }
}
