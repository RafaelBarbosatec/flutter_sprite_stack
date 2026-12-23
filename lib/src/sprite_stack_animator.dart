import 'dart:collection';
import 'dart:math' as math;

import 'sprite_stack.dart';
import 'sprite_stack_animation.dart';

/// One animation of a [SpriteStackAnimator]: a [stack] (or a range of its
/// frames) and how fast it plays.
///
/// The usual shape is one strip per animation — `idle.png`, `run.png` — each a
/// whole [SpriteStack] with its own frames:
///
/// ```dart
/// final idle = SpriteStackClip(idleStack, frameDuration: 0.14);
/// final run = SpriteStackClip(runStack, frameDuration: 0.07);
/// ```
///
/// Several clips can also share one stack by taking different ranges of its
/// frames — an atlas with every animation stacked vertically:
///
/// ```dart
/// final idle = SpriteStackClip(heroSheet, firstFrame: 0, frameCount: 4,
///     frameDuration: 0.14);
/// final run = SpriteStackClip(heroSheet, firstFrame: 4, frameCount: 8,
///     frameDuration: 0.07);
/// ```
class SpriteStackClip {
  SpriteStackClip(
    this.stack, {
    this.firstFrame = 0,
    int? frameCount,
    this.frameDuration = 0.1,
    this.loop = true,
    this.pingPong = false,
    Map<int, String> events = const {},
  })  : frameCount = frameCount ?? (stack.frameCount - firstFrame),
        events = Map<int, String>.unmodifiable(events),
        assert(firstFrame >= 0, 'firstFrame must not be negative'),
        assert(
          (frameCount ?? (stack.frameCount - firstFrame)) >= 1,
          'A clip needs at least one frame.',
        ),
        assert(
          firstFrame + (frameCount ?? (stack.frameCount - firstFrame)) <=
              stack.frameCount,
          'The clip runs past the frames of its stack.',
        ),
        assert(frameDuration > 0, 'frameDuration must be greater than 0'),
        assert(
          events.keys.every(
            (frame) =>
                frame >= 0 &&
                frame < (frameCount ?? (stack.frameCount - firstFrame)),
          ),
          'An event frame is outside the clip.',
        );

  /// The stack the clip draws; every frame it shows is a row of this stack's
  /// frame atlas.
  final SpriteStack stack;

  /// First frame of the clip inside [stack] (row of the frame atlas).
  final int firstFrame;

  /// How many frames of [stack] the clip plays, starting at [firstFrame].
  final int frameCount;

  /// How long each frame stays on screen, in seconds.
  final double frameDuration;

  /// Whether the clip restarts after its last frame.
  ///
  /// When `false`, [SpriteStackAnimator.update] stops on the last frame, sets
  /// [SpriteStackAnimator.isFinished] and calls
  /// [SpriteStackAnimator.onComplete] once — a one-shot attack or death clip.
  final bool loop;

  /// Whether playback bounces (`0 → n-1 → 0`) instead of wrapping.
  final bool pingPong;

  /// Named frame events, keyed by the frame's index **inside the clip** — `0`
  /// is [firstFrame] of [stack], not the stack's own row.
  ///
  /// [SpriteStackAnimator.update] calls [SpriteStackAnimator.onEvent] with the
  /// name every time the clock moves onto that frame, walking the frames a
  /// long `dt` skipped over instead of only reporting the landing frame:
  ///
  /// ```dart
  /// final attack = SpriteStackClip(
  ///   attackStack,
  ///   frameDuration: 0.05,
  ///   loop: false,
  ///   events: const {2: 'attackHit'},
  /// );
  /// ```
  ///
  /// With [SpriteStackAnimator.reverse] the frames are crossed backwards, so
  /// the same names fire in reverse order (and a `pingPong` clip fires them
  /// on the way back too).
  final Map<int, String> events;

  /// Index of the last frame of the clip in [stack].
  int get lastFrame => firstFrame + frameCount - 1;

  @override
  String toString() => 'SpriteStackClip($firstFrame..$lastFrame of '
      '${stack.frameCount}, ${frameDuration}s, loop: $loop'
      '${pingPong ? ', pingPong' : ''})';
}

/// Plays one of several named animations of a character — `idle`, `run`,
/// `attack` — switching between them with [play].
///
/// A [SpriteStackAnimation] is bound to one stack; a character needs several:
/// a walk cycle, an idle loop, a jump. Each animation is a [SpriteStackClip]
/// (its own strip, or a frame range of a shared sheet) and the animator keeps
/// the playback state of whichever clip is active, so [stack] and [frame] are
/// always the pair to draw:
///
/// ```dart
/// final hero = SpriteStackAnimator({
///   'idle': SpriteStackClip(idleStack, frameDuration: 0.14),
///   'run': SpriteStackClip(runStack, frameDuration: 0.07),
///   'attack': SpriteStackClip(attackStack, frameDuration: 0.05, loop: false),
/// });
/// hero.onComplete = (clip) {
///   if (clip == 'attack') hero.play('idle');
/// };
///
/// // Every tick:
/// hero.update(dt);
/// hero.play(speed > 10 ? 'run' : 'idle'); // keeps the clip's clock if it's
///                                        // already playing
/// // Draw `hero.stack` at `hero.frame` — on the canvas, or on the GPU:
/// // renderer.render(draws: [GpuSpriteStackDraw(stack: hero.stack,
/// //     frame: hero.frame, position: ...)]);
/// ```
///
/// On a core [SpriteStackScene], assign the animator to
/// `object.animation`: `scene.update(dt)` steps it, copies [frame] into the
/// object and points the object at [stack] when the clip changed stacks (so
/// one prop can play several animations, each with its own strip). All stacks
/// the clips use must be packed in the atlas the renderer draws from.
///
/// Switching clips with [play] starts the new clip at its first frame; calling
/// [play] with the clip that is already running is a no-op (a finished
/// one-shot clip restarts). The animator does not own the stacks: dispose them
/// yourself, as with a plain [SpriteStack].
class SpriteStackAnimator implements SpriteStackFramePlayer {
  SpriteStackAnimator(
    this.clips, {
    String? clip,
    bool autoPlay = true,
    this.speed = 1,
    this.reverse = false,
  })  : _playing = autoPlay,
        assert(speed > 0, 'speed must be greater than 0') {
    if (clips.isEmpty) {
      throw ArgumentError.value(clips, 'clips', 'must not be empty');
    }
    final initial = clip ?? clips.keys.first;
    if (!clips.containsKey(initial)) {
      throw ArgumentError.value(initial, 'clip', 'is not one of the clips');
    }
    _clip = initial;
  }

  /// Named animations, keyed by the name [play] switches to.
  ///
  /// Keys keep their insertion order, so the first key is the initial clip
  /// when none is given.
  final Map<String, SpriteStackClip> clips;

  /// Playback rate multiplier: `1` plays each frame for its `frameDuration`,
  /// `2` in half the time, `0.5` in twice the time. A state machine sets this
  /// per state, so a `run_fast` state can reuse the `run` clip without a
  /// second strip.
  ///
  /// Must be greater than `0`; `0` or less pauses the clock (see also [stop]).
  double speed;

  /// Whether the clip plays backwards.
  ///
  /// A looping clip still starts on its first frame and then walks back
  /// (`0 → n-1 → n-2 …`); a one-shot starts on its **last** frame and walks to
  /// its first, which is what "rewind this attack" means. Frame events fire in
  /// the order the frames are crossed.
  bool reverse;

  /// Called once when a non-looping clip reaches its last frame, with the
  /// name of the clip that finished.
  ///
  /// The call happens inside [update]; the callback may call [play] to move to
  /// another clip (the usual `attack` → `idle` transition).
  void Function(String clip)? onComplete;

  /// Called after each [update] that changes the visible frame.
  ///
  /// A single [update] that skips several frames (a long `dt`) reports only
  /// the frame it lands on, not every frame in between. Use
  /// [SpriteStackClip.events] + [onEvent] to hear about the frames in between.
  void Function(int frame)? onFrame;

  /// Called with the name of a frame event (see [SpriteStackClip.events])
  /// whenever [update] crosses the frame that declares it.
  ///
  /// Unlike [onFrame], a single [update] with a long `dt` walks every frame it
  /// crosses, in the order it crossed them: backwards with [reverse], both
  /// ways on a `pingPong` clip. Called inside [update]; the callback may call
  /// [play].
  void Function(String event)? onEvent;

  late String _clip;
  double _elapsed = 0;
  int _tick = 0;
  bool _playing;
  bool _finished = false;

  /// Name of the active clip.
  String get clip => _clip;

  /// The active clip.
  SpriteStackClip get current => clips[_clip]!;

  /// The stack that belongs to the active clip — the one [frame] indexes.
  @override
  SpriteStack get stack => current.stack;

  /// How many frames the active clip plays.
  int get frameCount => current.frameCount;

  /// Index of the visible frame in [stack].
  @override
  int get frame {
    final active = current;
    final count = active.frameCount;
    if (count <= 1) return active.firstFrame;
    return active.firstFrame + _localFrame(active);
  }

  /// The frame inside [active] (0..frameCount-1) that the clock shows right
  /// now: [reverse] mirrors the walk, and a reversed one-shot starts on its
  /// last frame so it counts down to the first.
  int _localFrame(SpriteStackClip active) {
    final count = active.frameCount;
    if (count <= 1) return 0;
    if (!active.pingPong) {
      if (!active.loop) {
        final tick = math.min(_tick, count - 1);
        return reverse ? count - 1 - tick : tick;
      }
      final tick = _tick % count;
      return reverse ? (count - tick) % count : tick;
    }
    final cycle = 2 * (count - 1);
    final tick = active.loop ? _tick % cycle : math.min(_tick, cycle);
    final local = tick < count ? tick : cycle - tick;
    return reverse ? count - 1 - local : local;
  }

  /// Whether [update] currently advances playback.
  @override
  bool get isPlaying => _playing;

  /// Whether a non-looping clip reached its last frame.
  @override
  bool get isFinished => _finished;

  /// How long the active clip has been playing, in seconds.
  @override
  double get elapsed => _elapsed;

  /// The distinct stacks the clips draw from, in clip order.
  ///
  /// Handy for the atlas: `SpriteStackAtlas.pack(character.stacks)` packs
  /// every strip a clip uses, and a stack shared by several clips (frame
  /// ranges) appears once.
  List<SpriteStack> get stacks {
    final seen = LinkedHashSet<SpriteStack>.identity();
    for (final clip in clips.values) {
      seen.add(clip.stack);
    }
    return seen.toList(growable: false);
  }

  /// Switches to the clip named [name].
  ///
  /// Starting a different clip resets the clock to its first frame and starts
  /// playing. Calling [play] with the clip that is already active only resumes
  /// it — its clock keeps running — unless [restart] is `true` or the clip had
  /// finished (a non-looping clip starts again). An unknown name throws
  /// [ArgumentError].
  void play(String name, {bool restart = false}) {
    if (!clips.containsKey(name)) {
      throw ArgumentError.value(name, 'name', 'is not one of the clips');
    }
    if (!restart && name == _clip && !_finished) {
      _playing = true;
      return;
    }
    _clip = name;
    _tick = 0;
    _elapsed = 0;
    _finished = false;
    _playing = true;
  }

  /// Pauses playback, keeping the current frame.
  void stop() => _playing = false;

  /// Rewinds the active clip to its first frame and pauses.
  void reset() {
    _tick = 0;
    _elapsed = 0;
    _playing = false;
    _finished = false;
  }

  /// Advances the active clip by [dt] seconds (scaled by [speed]).
  @override
  void update(double dt) {
    if (!_playing || _finished || dt <= 0 || speed <= 0) return;
    final active = current;
    if (active.frameDuration <= 0) return;

    final previous = frame;
    var previousLocal = _localFrame(active);
    _elapsed += dt * speed;
    var steps = 0;
    while (_elapsed >= active.frameDuration && steps++ < 240) {
      _elapsed -= active.frameDuration;
      if (!active.loop && _tick >= _lastTick) {
        _finish();
        break;
      }
      _tick++;
      // Walk the frames this step crossed instead of only the landing one, so
      // a frame event is not lost when `dt` spans several frames.
      final local = _localFrame(active);
      if (local != previousLocal) {
        previousLocal = local;
        final event = active.events[local];
        if (event != null) {
          onEvent?.call(event);
          // The callback may have switched clips; the rest of this update
          // belongs to the old clock, so stop here.
          if (!identical(current, active)) break;
        }
      }
    }

    final visible = frame;
    if (visible != previous) onFrame?.call(visible);
  }

  int get _lastTick {
    final count = current.frameCount;
    if (!current.pingPong) return count - 1;
    return 2 * (count - 1);
  }

  void _finish() {
    _playing = false;
    _finished = true;
    onComplete?.call(_clip);
  }
}
