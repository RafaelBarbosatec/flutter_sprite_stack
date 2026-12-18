import 'dart:math' as math;

import 'package:bonfire/bonfire.dart';
import 'package:flutter/services.dart';
import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';

import 'bot_controller.dart';
import 'car_collision.dart';
import 'car_controller.dart';
import '../../app_theme.dart';
import '../../garage/car_spec.dart';
import '../../garage/livery.dart';
import '../race_entry.dart';
import '../race_state.dart';
import '../fx/skid_marks.dart';
import '../fx/smoke.dart';
import '../touch_controls.dart';
import '../track/track.dart';

/// Player-controlled Formula 1 car drawn with a sprite stack.
///
/// The stack art faces *down* at yaw 0, so `yaw = heading - pi / 2`.
class F1Car extends Player with WithCollision implements BumpableBody {
  F1Car({
    required Vector2 center,
    required this.spec,
    required this.track,
    required this.race,
    this.touch,
    this.controller,
    this.isPlayer = true,
    this.holdOnGrid = false,
    this.buckets = 90,
    this.skids,
    this.smoke,
    this.onError,
    double heading = 0,
  })  : _heading = heading,
        super(
          position: center - Vector2.all(_bodySize / 2),
          size: Vector2.all(_bodySize),
          speed: 0,
        ) {
    setupMovementByJoystick(enabled: false);
    entry = RaceEntry(
      name: spec.name,
      isPlayer: isPlayer,
      lapLength: track.length,
    )..position = Offset(center.x, center.y);
    race.addEntry(entry);
  }

  /// Collision box and everything the car's looks and physics come from.
  static const double _bodySize = 36;

  final CarSpec spec;
  final Track track;
  final RaceState race;

  /// On-screen controls (steering buttons and pedals). `null` for a bot.
  final DriveInput? touch;

  /// Who decides throttle and steering. `null` means the keyboard and [touch]
  /// drive this car; a [BotController] makes it an opponent.
  final CarController? controller;

  /// Whether this is the car the player drives: only it feeds the HUD
  /// telemetry and counts laps for [RaceState.lap].
  final bool isPlayer;

  /// Keeps the car on the grid until [RaceState.started]. The race screen
  /// turns this on for every car and starts the race when the lights go out.
  final bool holdOnGrid;

  /// Turntable buckets baked for the sprite. Bots have no reason to pay for
  /// 90 of them, so the race screen passes a smaller number.
  final int buckets;

  /// This car's line on the timing board.
  late final RaceEntry entry;

  /// Marks left on the asphalt while braking.
  final SkidMarks? skids;

  /// Shared exhaust smoke pool. Every car feeds the same component: one
  /// component for the race instead of a particle system per puff.
  final SmokeTrail? smoke;

  /// Called if the car's sprite stack fails to load, instead of rethrowing.
  final void Function(Object error)? onError;

  /// Either the whole car baked per yaw, or (when the front wheels are their
  /// own stacks) the chassis plus wheels baked per yaw × steering.
  SpriteStackImageTurntable? _visual;
  SpriteStackGroupImageTurntable? _group;

  /// Every stack this car owns: the chassis and, when split, the two wheels.
  final List<SpriteStack> _stacks = [];

  double _heading;
  double _speed = 0;
  bool _braking = false;

  /// Steering command of the last frame, -1..1, kept for the wheel pose.
  double _steer = 0;

  /// Rear-wheel positions of the previous frame, for the next skid segment.
  /// Plain numbers on purpose: braking every frame would otherwise allocate
  /// four vectors per car per frame.
  double? _lastSkidLeftX;
  double? _lastSkidLeftY;
  double? _lastSkidRightX;
  double? _lastSkidRightY;

  JoystickMoveDirectional _keyDirectional = JoystickMoveDirectional.IDLE;
  bool _handbrake = false;

  final math.Random _random = math.Random();
  double _smokeClock = 0;

  /// Time between two puffs per wheel while the brakes are locked. Fast enough
  /// to read as a continuous wisp, slow enough to stay a handful of puffs.
  static const double _smokeInterval = 0.07;

  /// Whether the last [_emitSkids] call actually laid a mark down: the smoke
  /// keys off it so both effects come from exactly the same condition.
  bool _skidLeaving = false;

  /// Lap progress (pixels from the start/finish line) on the previous frame.
  double? _progress;

  /// Whether this car has already crossed the line. Cars on the grid behind
  /// the line cross it once without completing a lap.
  bool _crossedStart = true;

  @override
  Future<void> onLoad() async {
    try {
      final split = spec.wheels;
      if (split == null) {
        final stack = await _loadStack(spec.asset, spec.slices);
        final visual = SpriteStackImageTurntable(
          stack,
          scale: spec.scale,
          buckets: buckets,
          shadowColor: RaceColors.spriteShadow,
        );
        // Bake to a texture at load: the player car is drawn every frame, and
        // a picture would replay its colour-grouped points each time.
        await visual.warmUp();
        _visual = visual;
      } else {
        // The chassis keeps the rear tyres; the front pair is its own stack
        // on a socket, so its yaw can follow the steering while the body
        // keeps its heading. The group merges every slice back into one
        // buffer, one outline and one shadow.
        final chassis = await _loadStack(split.chassis, spec.slices);
        final wheelLeft = await _loadStack(split.left, split.slices);
        final wheelRight = await _loadStack(split.right, split.slices);
        final group = SpriteStackGroup(
          chassis,
          sockets: {
            'wheelFL': SpriteStackSocket(offset: split.leftOffset),
            'wheelFR': SpriteStackSocket(offset: split.rightOffset),
          },
          children: [
            SpriteStackChild(
                name: 'wheelFL', stack: wheelLeft, socket: 'wheelFL'),
            SpriteStackChild(
              name: 'wheelFR',
              stack: wheelRight,
              socket: 'wheelFR',
            ),
          ],
        );
        final visual = SpriteStackGroupImageTurntable(
          group,
          scale: spec.scale,
          buckets: buckets,
          shadowColor: RaceColors.spriteShadow,
        );
        await visual.warmUp();
        _group = visual;
      }
    } catch (e) {
      onError?.call(e);
    }
    return super.onLoad();
  }

  /// Loads one stack and, when a livery is picked, repaints it before the
  /// bake so every baked pose inherits the colour.
  Future<SpriteStack> _loadStack(String asset, int slices) async {
    var stack = await SpriteStack.load(asset, sliceCount: slices);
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
    _stacks.add(stack);
    return stack;
  }

  @override
  void onMount() {
    // No Bonfire hitbox on purpose: a blocking hitbox stops both cars dead
    // when they touch. Car-to-car contact is resolved by [CarCollisions],
    // which separates the bodies and trades momentum. Barriers are analytic
    // (`track.constrain`) and the scenery trunks sit outside them.
    super.onMount();
  }

  // --- BumpableBody ------------------------------------------------------

  @override
  double get radius => _bodySize / 2;

  @override
  Vector2 get velocity {
    final direction = Vector2(math.cos(_heading), math.sin(_heading));
    return direction * _speed;
  }

  @override
  void bump(Vector2 impulse) {
    final direction = Vector2(math.cos(_heading), math.sin(_heading));
    _speed = (_speed + impulse.dot(direction))
        .clamp(-spec.maxReverse, spec.maxSpeed)
        .toDouble();
  }

  @override
  void separateBy(Vector2 offset) {
    position += offset;
    // A push must not shove a car through the barrier.
    final fixed = track.constrain(center, _bodySize / 2);
    if (fixed != null) position = fixed - Vector2.all(_bodySize / 2);
  }

  @override
  void onRemove() {
    _visual?.dispose();
    _group?.dispose();
    for (final stack in _stacks) {
      stack.dispose();
    }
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

  /// Tyre smoke: only while the wheels are locked, and from the same contact
  /// patches the skid marks are drawn from — a wisp of rubber smoke, not an
  /// exhaust cloud following the car around.
  void _emitSmoke(double dt) {
    final trail = smoke;
    if (trail == null) return;

    if (!_skidLeaving) {
      // Reset so the first locked frame puffs immediately: the smoke is the
      // feedback that the brakes bit.
      _smokeClock = 0;
      return;
    }

    _smokeClock += dt;
    if (_smokeClock < _smokeInterval) return;
    _smokeClock = 0;

    final load = (_speed.abs() / spec.maxSpeed).clamp(0.0, 1.0);

    // Same rear-wheel contact points as [_emitSkids]: 11 px behind the centre,
    // 9 px either side of it along the heading.
    final fx = math.cos(_heading);
    final fy = math.sin(_heading);
    final sx = -fy;
    final sy = fx;
    final cx = center.x - fx * 11;
    final cy = center.y - fy * 11;
    final drift = _speed >= 0 ? 1.0 : -1.0;
    final push = (8 + 16 * load) * drift;

    for (var side = -1.0; side <= 1.0; side += 2.0) {
      final jitterX = (_random.nextDouble() - 0.5) * 4;
      final jitterY = (_random.nextDouble() - 0.5) * 4;
      trail.puff(
        x: cx + sx * 9 * side + jitterX,
        y: cy + sy * 9 * side + jitterY,
        // Trails behind the wheel, then the puff's own drag + rise takes over.
        vx: fx * push + jitterX * 1.5,
        vy: fy * push + jitterY * 1.5,
        random: _random,
        intensity: load,
      );
    }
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
    var handbrake = _handbrake;

    final controller = this.controller;
    if (race.finished || (holdOnGrid && !race.started)) {
      // Held on the grid until the lights, parked once the race is over.
      handbrake = true;
    } else if (controller != null) {
      _driveWith(controller, dt);
      throttle = controller.throttle;
      steer = controller.steer;
      handbrake = controller.handbrake;
    } else {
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

      // On-screen controls add to the keyboard input.
      if (touch?.gas ?? false) throttle += 1;
      if (touch?.brake ?? false) throttle -= 1;
      if (touch?.left ?? false) steer -= 1;
      if (touch?.right ?? false) steer += 1;
      throttle = throttle.clamp(-1.0, 1.0);
      steer = steer.clamp(-1.0, 1.0);
    }

    // Braking hard enough to leave a mark (the handbrake always does).
    _braking = (throttle < 0 && _speed > 20) || handbrake;

    // Kept for the render: the front wheels turn with the steering input, at
    // the same lock the car's yaw model uses.
    _steer = steer;

    // Grass and run-off scrub speed; the kerb is still track, so a wheel on
    // the red-and-white does not slow the car like the lawn does.
    final offTrack = !Track.isRacingSurface(track.cellAt(center));
    final topSpeed = offTrack ? spec.maxGrassSpeed : spec.maxSpeed;

    if (throttle > 0) {
      // Pedals are analogue: the bot trims the throttle near its target speed
      // instead of switching between nothing and full power. The keyboard and
      // the touch buttons still send ±1, so a human feels no difference.
      // The pull fades with speed: full strength off the line, a quarter of it
      // at the rev limit — see [CarSpec.accelAt].
      _speed += spec.accelAt(_speed) * throttle * dt * (_speed < 0 ? 3 : 1);
    } else if (throttle < 0) {
      final rate = _speed > 5 ? spec.brakeRate : spec.accelRate * 0.6;
      _speed += rate * throttle * dt;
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

    // Full-lock yaw rate at this speed: steering at the bottom, the tyres'
    // lateral grip at the top (see [CarSpec.yawRateAt]). Reverses the steering
    // when the car is going backwards.
    final yaw = spec.yawRateAt(_speed) * (_speed < 0 ? -1.0 : 1.0);
    _heading += steer * yaw * dt;

    // Stop the car only when nobody is asking for drive — see [CarSpec.shouldStop].
    if (spec.shouldStop(_speed, throttle)) {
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

  /// Asks [controller] for this frame's pedals, applying rubber-banding first.
  void _driveWith(CarController controller, double dt) {
    if (controller is BotController) {
      final player = race.playerEntry;
      if (player != null) {
        // A bot that is behind gets a little more top speed, one that is far
        // ahead a little less, so the pack stays together. Difficulty scales
        // the pull: an easy opponent is not allowed to hunt you down.
        controller.boost =
            (((player.raceDistance - entry.raceDistance) / 8000) *
                    controller.rubberBand)
                .clamp(-0.12, 0.15)
                .toDouble();
      }
    }
    controller.update(
      position: center,
      heading: _heading,
      speed: _speed,
      dt: dt,
      traffic: controller is BotController ? _traffic() : const [],
    );
  }

  /// Other cars' positions, reused every frame so a bot can go around them
  /// without allocating: the vectors are written in place instead of rebuilt.
  final List<Vector2> _trafficScratch = <Vector2>[];

  List<Vector2> _traffic() {
    var used = 0;
    for (final other in race.entries) {
      if (identical(other, entry)) continue;
      if (used < _trafficScratch.length) {
        _trafficScratch[used].setValues(other.position.dx, other.position.dy);
      } else {
        _trafficScratch.add(Vector2(other.position.dx, other.position.dy));
      }
      used++;
    }
    if (_trafficScratch.length > used) {
      _trafficScratch.removeRange(used, _trafficScratch.length);
    }
    return _trafficScratch;
  }

  /// Leaves two black strips behind the rear wheels while the brake is on.
  void _emitSkids() {
    final marks = skids;
    if (marks == null) {
      _skidLeaving = false;
      return;
    }

    final leaving = _braking &&
        _speed.abs() > 40 &&
        track.cellAt(center) == TrackCell.asphalt;
    // The smoke shares this condition, so a puff can never appear without a
    // matching mark (or on grass, where the wheels do not lock).
    _skidLeaving = leaving;
    if (!leaving) {
      _lastSkidLeftX = null;
      _lastSkidLeftY = null;
      _lastSkidRightX = null;
      _lastSkidRightY = null;
      return;
    }

    final fx = math.cos(_heading);
    final fy = math.sin(_heading);
    final sx = -fy; // side = (-forward.y, forward.x)
    final sy = fx;
    final cx = center.x - fx * 11;
    final cy = center.y - fy * 11;
    final leftX = cx - sx * 9;
    final leftY = cy - sy * 9;
    final rightX = cx + sx * 9;
    final rightY = cy + sy * 9;

    final lastLeftX = _lastSkidLeftX;
    final lastLeftY = _lastSkidLeftY;
    final lastRightX = _lastSkidRightX;
    final lastRightY = _lastSkidRightY;
    if (lastLeftX != null &&
        lastLeftY != null &&
        lastRightX != null &&
        lastRightY != null) {
      marks.addMarkAt(lastLeftX, lastLeftY, leftX, leftY);
      marks.addMarkAt(lastRightX, lastRightY, rightX, rightY);
    }

    _lastSkidLeftX = leftX;
    _lastSkidLeftY = leftY;
    _lastSkidRightX = rightX;
    _lastSkidRightY = rightY;
  }

  void _trackRace(double dt) {
    if (isPlayer) {
      race.tick(
        dt,
        _speed.abs() / Track.pxPerMetre * 3.6,
        signedSpeedPx: _speed,
      );
      if (!race.started && _speed.abs() > 10) {
        // Timer starts on the first throttle press.
        race.startRace();
      }
    }

    final progress = track.progressAt(center);
    entry.position = Offset(center.x, center.y);
    final lap = track.length;
    final previous = _progress;
    _progress = progress;

    if (previous == null) {
      // The bots line up behind the line: on the first frame their progress is
      // almost a full lap, which is not distance covered yet.
      _crossedStart = progress <= lap * 0.5;
      entry.progress = _crossedStart ? progress : 0;
      return;
    }

    if (!_crossedStart) {
      // Rolling up to the line on the grid does not complete a lap — it
      // starts this car's lap clock.
      if (previous > lap * 0.75 && progress < lap * 0.25) {
        _crossedStart = true;
        entry.lastLapAt = race.elapsed;
      }
      entry.progress = 0;
      return;
    }

    entry.progress = progress;

    // The lap ticks when progress wraps past the start/finish line. Crossing it
    // the other way (0.1 -> 0.9) does not match, so driving backwards never
    // scores a lap.
    if (previous > lap * 0.75 && progress < lap * 0.25) {
      _completeLap();
    }
  }

  void _completeLap() {
    final lapTime = race.elapsed - entry.lastLapAt;
    entry
      ..lastLapAt = race.elapsed
      ..laps += 1;

    // The very first lap of a car that started behind the line can be a few
    // hundred milliseconds long; it is still a real lap for the timing board.
    if (lapTime > 0) {
      entry.lastLap = lapTime;
      final best = entry.bestLap;
      if (best == null || lapTime < best) entry.bestLap = lapTime;
    }

    if (entry.laps >= race.totalLaps && entry.finishTime == null) {
      entry.finishTime = race.elapsed;
    }

    if (isPlayer && race.started) race.completeLap();
    race.checkFinish();
  }

  @override
  void render(Canvas canvas) {
    super.render(canvas);
    final group = _group;
    final visual = _visual;
    if (group == null && visual == null) return;
    canvas.save();
    canvas.translate(size.x / 2, size.y / 2);
    if (group != null) {
      // `draw` anchors the ground point, which sits half a footprint below
      // the centre the canvas was moved to.
      group.draw(
        canvas,
        Offset(0, group.footprint.height / 2),
        _heading - math.pi / 2,
        _steer,
      );
    } else {
      visual!.draw(
        canvas,
        Offset(0, visual.footprint.height / 2),
        _heading - math.pi / 2,
      );
    }
    canvas.restore();
  }
}
