import 'sprite_stack.dart';
import 'sprite_stack_animation.dart';
import 'sprite_stack_animator.dart';

/// One state of a [SpriteStackStateMachine]: the clip it plays and how.
class SpriteStackState {
  const SpriteStackState(
    this.clip, {
    this.speed = 1,
    this.reverse = false,
    this.restart = false,
  });

  /// The animator clip this state plays.
  final String clip;

  /// Playback rate for this state (see [SpriteStackAnimator.speed]).
  final double speed;

  /// Whether this state plays its clip backwards.
  final bool reverse;

  /// Whether entering this state restarts the clip even when it is the clip
  /// that is already running.
  final bool restart;

  @override
  String toString() =>
      'SpriteStackState($clip, speed: $speed${reverse ? ', reverse' : ''})';
}

/// A rule that moves a [SpriteStackStateMachine] from one state to another.
class _Transition {
  const _Transition(
    this.from,
    this.to, {
    this.when,
    this.onTrigger,
    this.onComplete = false,
  });

  final String from;
  final String to;
  final bool Function(SpriteStackStateMachine machine)? when;
  final String? onTrigger;
  final bool onComplete;
}

/// Drives a [SpriteStackAnimator] through named states — `idle`, `run`,
/// `attack` — with transitions guarded by parameters, one-shot triggers or a
/// finished clip.
///
/// The animator knows how to play one clip at a time and leaves the decisions
/// to the caller (`play('run')` when moving). A state machine turns those
/// decisions into data:
///
/// ```dart
/// final hero = SpriteStackAnimator({
///   'idle': SpriteStackClip(idleStack, frameDuration: 0.14),
///   'run': SpriteStackClip(runStack, frameDuration: 0.07),
///   'attack': SpriteStackClip(attackStack, frameDuration: 0.05, loop: false),
/// });
///
/// final machine = SpriteStackStateMachine(hero)
///   ..addState('idle')
///   ..addState('run')
///   ..addState('attack', speed: 1.4)
///   ..addTransition('idle', 'run', when: (m) => m.isTrue('moving'))
///   ..addTransition('run', 'idle', when: (m) => !m.isTrue('moving'))
///   ..addTransition('idle', 'attack', onTrigger: 'attack')
///   ..addTransition('attack', 'idle', onComplete: true);
///
/// // Every tick:
/// machine.setParameter('moving', walking);
/// machine.trigger('attack');            // one-shot
/// machine.update(dt);                    // or assign it to `object.animation`
/// ```
///
/// [addState] takes the state's name and, optionally, the clip it plays
/// (default: the same name). Entering a state sets [SpriteStackAnimator.speed]
/// and [SpriteStackAnimator.reverse] to the state's own and calls
/// [SpriteStackAnimator.play]; when the new state names the clip that is
/// already running the clock is kept, unless the state sets `restart`.
///
/// Transitions are declared per `from → to` pair and checked **after**
/// [SpriteStackAnimator.update] runs, in declaration order: the first one
/// whose conditions all hold wins, and at most one transition is taken per
/// update. A transition needs at least one condition — `when`, `onTrigger` or
/// `onComplete`:
///
/// * `when(machine)` is evaluated every update; `isTrue(key)` and
///   `number(key)` read the parameters.
/// * `onTrigger: 'attack'` fires when `trigger('attack')` was called since the
///   last update. Triggers are one-shot and cleared at the end of every
///   update, whether or not a transition consumed them.
/// * `onComplete: true` fires when the state's clip is a non-looping one that
///   finished ([SpriteStackAnimator.isFinished]). Do not also set
///   [SpriteStackAnimator.onComplete] to hand over clips yourself when a state
///   machine drives the animator — the callback would switch clips before the
///   machine sees `isFinished`.
///
/// The machine implements [SpriteStackFramePlayer], so it can be assigned to
/// `object.animation` directly: `scene.update(dt)` then steps the machine, and
/// both renderers draw [stack] at [frame] exactly as they would for the
/// animator. Driving [SpriteStackAnimator.update] yourself as well would
/// advance the clock twice. It has no ticker of its own.
class SpriteStackStateMachine implements SpriteStackFramePlayer {
  SpriteStackStateMachine(this.animator, {String? initial})
      : _initial = initial;

  /// The animator whose clips the states play.
  final SpriteStackAnimator animator;

  String? _initial;
  String? _state;
  final Map<String, SpriteStackState> _states = {};
  final List<_Transition> _transitions = [];
  final Map<String, Object> _parameters = {};
  final Set<String> _triggers = {};

  /// The state the machine is in, or `null` before the first [update].
  String? get state => _state;

  /// Whether the machine is currently in [name].
  bool isIn(String name) => _state == name;

  /// Declares a state: the clip it plays (default: [name]) and how.
  ///
  /// Throws [ArgumentError] when the name is already taken, when the clip is
  /// not one of [animator]'s clips, or when [speed] is not greater than zero.
  SpriteStackStateMachine addState(
    String name, {
    String? clip,
    double speed = 1,
    bool reverse = false,
    bool restart = false,
  }) {
    if (_states.containsKey(name)) {
      throw ArgumentError.value(name, 'name', 'is already a state');
    }
    final target = clip ?? name;
    if (!animator.clips.containsKey(target)) {
      throw ArgumentError.value(
          target, 'clip', 'is not a clip of the animator');
    }
    if (speed <= 0) {
      throw ArgumentError.value(speed, 'speed', 'must be greater than 0');
    }
    _states[name] = SpriteStackState(
      target,
      speed: speed,
      reverse: reverse,
      restart: restart,
    );
    _initial ??= name;
    return this;
  }

  /// Declares a transition from [from] to [to].
  ///
  /// At least one condition is required: [when] (a parameter test),
  /// [onTrigger] (a one-shot trigger name) or `onComplete: true` (the state's
  /// non-looping clip finished). When several apply they must all hold. The
  /// first matching transition in declaration order is taken.
  ///
  /// Throws [ArgumentError] for an unknown state or no condition at all.
  SpriteStackStateMachine addTransition(
    String from,
    String to, {
    bool Function(SpriteStackStateMachine machine)? when,
    String? onTrigger,
    bool onComplete = false,
  }) {
    if (!_states.containsKey(from)) {
      throw ArgumentError.value(from, 'from', 'is not a state');
    }
    if (!_states.containsKey(to)) {
      throw ArgumentError.value(to, 'to', 'is not a state');
    }
    if (when == null && onTrigger == null && !onComplete) {
      throw ArgumentError(
        'A transition needs a condition: when, onTrigger or onComplete.',
      );
    }
    _transitions.add(_Transition(
      from,
      to,
      when: when,
      onTrigger: onTrigger,
      onComplete: onComplete,
    ));
    return this;
  }

  /// Sets a parameter read by transition conditions.
  ///
  /// The usual shapes are `bool` (read with [isTrue]) and `num` (read with
  /// [number]).
  void setParameter(String key, Object value) => _parameters[key] = value;

  /// Removes a parameter; [isTrue] sees it as `false`, [number] as `0`.
  void removeParameter(String key) => _parameters.remove(key);

  /// The raw value of a parameter, or `null` when it was never set.
  Object? parameter(String key) => _parameters[key];

  /// Whether the parameter [key] is the boolean `true`.
  bool isTrue(String key) => _parameters[key] == true;

  /// The parameter [key] as a number, or [fallback] when it is not one.
  double number(String key, {double fallback = 0}) {
    final value = _parameters[key];
    return value is num ? value.toDouble() : fallback;
  }

  /// Fires a one-shot trigger, consumed by the next [update] that matches a
  /// transition on it (and cleared at the end of that update either way).
  void trigger(String name) => _triggers.add(name);

  /// Whether [name] is waiting to be consumed by the next [update].
  bool isTriggered(String name) => _triggers.contains(name);

  /// Steps the animator and then applies at most one transition.
  ///
  /// The first call enters the initial state (the one named in the
  /// constructor, or the first declared). A transition is taken after the
  /// clip has advanced, so `onComplete` sees the finished clip. Triggers are
  /// cleared at the end.
  @override
  void update(double dt) {
    if (_states.isEmpty) {
      throw StateError('Add at least one state before calling update.');
    }
    if (_state == null) _enter(_initial!, restart: true);
    animator.update(dt);
    for (final transition in _transitions) {
      if (transition.from != _state) continue;
      if (!_matches(transition)) continue;
      _enter(transition.to);
      break;
    }
    _triggers.clear();
  }

  bool _matches(_Transition transition) {
    final guard = transition.when;
    if (guard != null && !guard(this)) return false;
    final trigger = transition.onTrigger;
    if (trigger != null && !_triggers.contains(trigger)) return false;
    if (transition.onComplete && !animator.isFinished) return false;
    return true;
  }

  void _enter(String name, {bool restart = false}) {
    final next = _states[name]!;
    _state = name;
    animator
      ..speed = next.speed
      ..reverse = next.reverse
      ..play(next.clip, restart: restart || next.restart);
  }

  /// The stack of the active clip — what both renderers draw.
  @override
  SpriteStack get stack => animator.stack;

  /// Index of the visible frame in [stack].
  @override
  int get frame => animator.frame;

  /// Whether the animator is currently advancing.
  @override
  bool get isPlaying => animator.isPlaying;

  /// Whether the active clip is a non-looping one that finished.
  @override
  bool get isFinished => animator.isFinished;

  /// How long the active clip has been playing, in seconds.
  @override
  double get elapsed => animator.elapsed;
}
