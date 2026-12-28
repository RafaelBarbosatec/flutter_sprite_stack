import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'sprite_stack.dart';
import 'sprite_stack_group.dart';

/// A [SpriteStackGroup] rasterised once per pose: body yaw × steering.
///
/// A group is one strip as far as the renderer is concerned — the parent's
/// slices and every child's are merged into a single buffer, so the group
/// keeps one outline and one shadow. Steering is the reason a turntable is not
/// enough: the front wheels are [SpriteStackChild] stacks with a `yaw` of
/// their own, so the cache is a grid of [buckets] body yaws times
/// [steerBuckets] steering angles, from `-steerLock` to `+steerLock`.
///
/// Both axes are quantised. Pixel art hides it: a few degrees of body yaw and
/// half-locks of steering are invisible on a 5 px wheel, and a pose costs one
/// `drawImageRect` — the same as a single stack.
///
/// ```dart
/// final wheels = SpriteStackGroup(chassis, sockets: {...}, children: [...]);
/// final poses = SpriteStackGroupImageTurntable(wheels, buckets: 90);
/// await poses.warmUp();                     // in onLoad
/// // Per frame:
/// poses.draw(canvas, groundPosition, heading, steer);
/// ```
///
/// The group's children are mutated while baking: their `yaw` is set to each
/// steering bucket in turn. Leave the group to this cache while it is in use,
/// or set the children's `yaw` again afterwards.
///
/// The cache does not own the group: dispose the stacks as usual.
class SpriteStackGroupImageTurntable {
  SpriteStackGroupImageTurntable(
    this.group, {
    this.buckets = 72,
    this.steerBuckets = 5,
    this.steerLock = 0.5,
    this.pitch = SpriteStack.defaultPitch,
    this.scale = 1,
    this.spacing = 1,
    this.outline = true,
    this.shadow = SpriteStackShadowMode.cast,
    this.outlineColor = const ui.Color(0xFF181C24),
    this.shadowColor = const ui.Color(0x55000000),
    this.shadowOffset = const ui.Offset(2, 3),
    this.pixelSnap = true,
  })  : assert(buckets > 0, 'buckets must be greater than 0'),
        assert(
          steerBuckets.isOdd && steerBuckets >= 3,
          'steerBuckets must straddle straight ahead: odd and at least 3',
        ),
        assert(steerLock > 0, 'steerLock must be greater than 0');

  /// The chassis plus its children (the steerable parts).
  final SpriteStackGroup group;

  /// How many distinct body yaws are baked.
  final int buckets;

  /// How many steering angles are baked, from full left to full right, with
  /// straight ahead in the middle. Must be odd.
  final int steerBuckets;

  /// Steering angle baked for the outermost buckets, in radians.
  final double steerLock;

  /// Camera tilt used for every pose.
  final double pitch;

  /// Uniform scale used for every pose.
  final double scale;

  /// Lift between slices used for every pose.
  final double spacing;

  /// Whether baked poses include the 1 px outline.
  final bool outline;

  /// What baked poses draw of the prop and its ground shadow.
  final SpriteStackShadowMode shadow;

  /// Outline ink colour.
  final ui.Color outlineColor;

  /// Ground shadow colour.
  final ui.Color shadowColor;

  /// Where the ground shadow is thrown, in art pixels; see
  /// `SpriteStack.render`.
  final ui.Offset shadowOffset;

  /// Whether baked poses snap the ground point to whole pixels.
  final bool pixelSnap;

  /// Keyed `yawBucket * steerBuckets + steerBucket`.
  final Map<int, _GroupFrame> _frames = {};

  final Map<int, ui.Rect> _bounds = {};

  Future<void>? _warmUp;

  bool _disposed = false;

  /// Set when the platform cannot rasterise a `Picture` into an image.
  ///
  /// The turntable then stops baking and [draw] keeps rendering the group
  /// live: slower, but the car still shows up.
  bool _imagesUnavailable = false;

  /// Yaw covered by a single body bucket, in radians.
  double get yawStep => 2 * math.pi / buckets;

  /// Steering angle covered by a single steering bucket, in radians.
  double get steerStep => 2 * steerLock / (steerBuckets - 1);

  /// Size of the group's ground-slice footprint on screen.
  ///
  /// Only the parent's ground slice: the body reaches above it and the wheels
  /// to the sides, so culling has to use [paintBounds].
  ui.Size get footprint => ui.Size(
        group.stack.sliceWidth * scale,
        group.stack.sliceHeight * SpriteStack.squashFor(pitch) * scale,
      );

  /// How many poses the cache holds once fully baked.
  int get frameCount => buckets * steerBuckets;

  /// How many poses have been baked so far.
  int get bakedFrameCount => _frames.length;

  /// Whether every pose is baked and ready to draw.
  bool get isReady => _frames.length >= frameCount;

  /// Body-yaw bucket closest to [yaw].
  int bucketFor(double yaw) {
    final turn = (yaw / (2 * math.pi)) % 1.0;
    return (turn * buckets).round() % buckets;
  }

  /// Steering bucket closest to [steer], where `steer` is in `-1..1` times
  /// [steerLock].
  int steerBucketFor(double steer) {
    final half = steerBuckets ~/ 2;
    final t = (steer / steerLock).clamp(-1.0, 1.0);
    return (t * half).round() + half;
  }

  int _keyFor(double yaw, double steer) =>
      bucketFor(yaw) * steerBuckets + steerBucketFor(steer);

  /// Points every child at the steering angle of bucket [steerBucket].
  void _applySteer(int steerBucket) {
    final half = steerBuckets ~/ 2;
    final angle = steerLock * (steerBucket - half) / half;
    for (final child in group.children) {
      child.yaw = angle;
    }
  }

  /// Bakes every pose, once, and shares the work between callers.
  ///
  /// Await this in `onLoad` so the first corner does not hitch.
  Future<void> warmUp() {
    if (_disposed) return Future<void>.value();
    return _warmUp ??= _warmUpAll();
  }

  Future<void> _warmUpAll() async {
    for (var s = 0; s < steerBuckets; s++) {
      for (var b = 0; b < buckets; b++) {
        if (_disposed || _imagesUnavailable) return;
        await _bakePose(b, s);
      }
    }
    // Every pose is captured; leave the children straight so a caller that
    // renders the group by hand afterwards does not get a full-lock car.
    _applySteer(steerBuckets ~/ 2);
  }

  Future<void> _bakePose(int yawBucket, int steerBucket) async {
    final key = yawBucket * steerBuckets + steerBucket;
    if (_disposed || _imagesUnavailable || _frames.containsKey(key)) return;

    _applySteer(steerBucket);
    final yaw = yawBucket * yawStep;

    try {
      final bounds = group.boundsFor(
        yaw: yaw,
        pitch: pitch,
        scale: scale,
        spacing: spacing,
        outline: outline,
        shadow: shadow,
      );
      // `boundsFor` rounds the per-slice lift, documents a possible 1 px
      // overhang and leaves the shadow's sideways offset out of the box; three
      // pixels of slack covers all of it, exactly like `bakeImage`.
      const pad = 3.0;
      final width = (bounds.size.width + pad * 2).ceil();
      final height = (bounds.size.height + pad * 2).ceil();

      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      group.render(
        canvas,
        position: bounds.ground + const ui.Offset(pad, pad),
        yaw: yaw,
        pitch: pitch,
        scale: scale,
        spacing: spacing,
        outline: outline,
        shadow: shadow,
        pixelSnap: pixelSnap,
        outlineColor: outlineColor,
        shadowColor: shadowColor,
        shadowOffset: shadowOffset,
      );
      final picture = recorder.endRecording();
      final image = await picture.toImage(width, height);
      picture.dispose();

      if (_disposed) {
        image.dispose();
        return;
      }
      _frames[key] = _GroupFrame(
        image,
        ui.Rect.fromLTWH(
          -bounds.ground.dx - pad,
          -bounds.ground.dy - pad,
          width.toDouble(),
          height.toDouble(),
        ),
      );
    } catch (_) {
      // No `Picture.toImage` on this platform: stop baking and let `draw` keep
      // rendering live.
      _imagesUnavailable = true;
    }
  }

  /// The baked pose for [yaw] and [steer], or `null` when it is not ready.
  ///
  /// [steer] is in `-1..1` and is measured in [steerLock] steps; it is
  /// clamped, so passing the raw steering input is fine.
  ui.Image? imageFor(double yaw, double steer) =>
      _frames[_keyFor(yaw, steer)]?.image;

  /// Everything the group paints at [yaw] and [steer], relative to the
  /// `position` passed to [draw].
  ///
  /// The pose's own children are placed first: the wheels steer, so their
  /// bounds differ per steering bucket.
  ui.Rect paintBounds(double yaw, double steer) {
    final key = _keyFor(yaw, steer);
    return _bounds.putIfAbsent(key, () {
      _applySteer(key % steerBuckets);
      final bounds = group.boundsFor(
        yaw: (key ~/ steerBuckets) * yawStep,
        pitch: pitch,
        scale: scale,
        spacing: spacing,
        outline: outline,
        shadow: shadow,
      );
      const pad = 3.0;
      return ui.Rect.fromLTWH(
        -bounds.ground.dx - pad,
        -bounds.ground.dy - pad,
        (bounds.size.width + pad * 2).ceilToDouble(),
        (bounds.size.height + pad * 2).ceilToDouble(),
      );
    });
  }

  /// Draws the group with its parent's ground point at [position].
  ///
  /// Falls back to a live `group.render` while that pose is still baking, so
  /// the car is never invisible; once [warmUp] finishes every draw is one
  /// texture.
  void draw(ui.Canvas canvas, ui.Offset position, double yaw, double steer) {
    assert(!_disposed, 'SpriteStackGroupImageTurntable used after dispose()');
    final frame = _frames[_keyFor(yaw, steer)];
    if (frame != null) {
      frame.draw(canvas, position);
      return;
    }
    _applySteer(steerBucketFor(steer));
    group.render(
      canvas,
      position: position,
      yaw: yaw,
      pitch: pitch,
      scale: scale,
      spacing: spacing,
      outline: outline,
      shadow: shadow,
      pixelSnap: pixelSnap,
      outlineColor: outlineColor,
      shadowColor: shadowColor,
      shadowOffset: shadowOffset,
    );
  }

  /// Releases every baked pose.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final frame in _frames.values) {
      frame.dispose();
    }
    _frames.clear();
    _bounds.clear();
  }
}

/// One baked pose: a texture plus where it lands relative to the ground point.
class _GroupFrame {
  _GroupFrame(this.image, this.destination);

  final ui.Image image;

  /// Where the image goes, relative to the ground contact point.
  final ui.Rect destination;

  static final ui.Paint _paint = ui.Paint()
    ..filterQuality = ui.FilterQuality.none
    ..isAntiAlias = false;

  void draw(ui.Canvas canvas, ui.Offset position) {
    canvas.drawImageRect(
      image,
      ui.Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      destination.shift(position),
      _paint,
    );
  }

  void dispose() => image.dispose();
}
