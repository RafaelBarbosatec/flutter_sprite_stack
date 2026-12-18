import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';

/// Pre-renders a [SpriteStackGroup] once per pose: body yaw × steering.
///
/// The chassis and its front wheels are one group (see `WheelSplit`), so the
/// group renderer is what merges every slice into one buffer, one outline and
/// one shadow — a baked texture per pose keeps that look at the cost of a
/// single `drawImageRect`.
///
/// Steering has its own axis (the front wheels' yaw), so the cache is a grid
/// rather than a turntable: [buckets] yaws times [steerBuckets] steering
/// angles from `-steerLock` to `+steerLock`. Both are quantised — a few
/// degrees of body yaw and half-locks of steering are invisible on a 5 px
/// wheel — and the images are tiny (the cars are ~35x50 px at game scale).
class CachedGroup {
  CachedGroup(
    this.group, {
    this.scale = 1,
    this.buckets = 72,
    this.steerBuckets = 5,
    this.steerLock = 0.5,
    this.pitch = SpriteStack.defaultPitch,
    this.spacing = 1,
    this.shadowColor = const Color(0x55000000),
  }) : assert(
          steerBuckets.isOdd && steerBuckets >= 3,
          'steer buckets must straddle straight ahead (odd, at least 3)',
        );

  /// The chassis plus its wheel children.
  final SpriteStackGroup group;

  final double scale;

  /// Body yaw buckets around a full turn.
  final int buckets;

  /// Steering buckets from full left to full right, straight ahead in the
  /// middle.
  final int steerBuckets;

  /// Visual steering lock, in radians, at full lock.
  final double steerLock;

  final double pitch;
  final double spacing;
  final Color shadowColor;

  /// Keyed `yawBucket * steerBuckets + steerBucket`.
  final Map<int, _BakedFrame> _frames = {};

  /// Display-list fallback, same keys, for platforms where `Picture.toImage`
  /// is unavailable.
  final Map<int, Picture> _pictures = {};

  bool _imagesUnavailable = false;

  /// Frames rasterised into images so far.
  int get bakedFrames => _frames.length;

  /// Total frames the cache holds once fully baked.
  int get frameCount => buckets * steerBuckets;

  /// Size of the chassis' ground-slice footprint on screen.
  Size get footprint => Size(
        group.stack.sliceWidth * scale,
        group.stack.sliceHeight * SpriteStack.squashFor(pitch) * scale,
      );

  int _yawBucket(double yaw) {
    final turn = (yaw / (2 * math.pi)) % 1.0;
    return (turn * buckets).round() % buckets;
  }

  int _steerBucket(double steer) {
    final half = steerBuckets ~/ 2;
    final t = (steer / steerLock).clamp(-1.0, 1.0);
    return (t * half).round() + half;
  }

  int _keyFor(double yaw, double steer) =>
      _yawBucket(yaw) * steerBuckets + _steerBucket(steer);

  /// Points every child at the steering angle of bucket [steerBucket].
  void _applySteer(int steerBucket) {
    final half = steerBuckets ~/ 2;
    final angle = steerLock * (steerBucket - half) / half;
    for (final child in group.children) {
      child.yaw = angle;
    }
  }

  /// Rasterises every frame now. Call once in `onLoad`.
  Future<void> bake() async {
    for (var s = 0; s < steerBuckets; s++) {
      for (var b = 0; b < buckets; b++) {
        if (_imagesUnavailable) return;
        await _bakeFrame(b * steerBuckets + s);
      }
    }
    // Leave the children straight: the baked frames already captured every
    // pose, and a straight group is what a caller would render by hand.
    _applySteer(steerBuckets ~/ 2);
  }

  Future<void> _bakeFrame(int key) async {
    if (_frames.containsKey(key)) return;
    final yawBucket = key ~/ steerBuckets;
    final steerBucket = key % steerBuckets;
    _applySteer(steerBucket);
    final yaw = yawBucket * 2 * math.pi / buckets;

    try {
      final bounds = group.boundsFor(
        yaw: yaw,
        pitch: pitch,
        scale: scale,
        spacing: spacing,
      );
      const pad = 3.0;
      final width = (bounds.size.width + pad * 2).ceil();
      final height = (bounds.size.height + pad * 2).ceil();

      final recorder = PictureRecorder();
      final canvas = Canvas(recorder);
      group.render(
        canvas,
        position: bounds.ground + const Offset(pad, pad),
        yaw: yaw,
        pitch: pitch,
        scale: scale,
        spacing: spacing,
        shadowColor: shadowColor,
      );
      final picture = recorder.endRecording();
      final image = await picture.toImage(width, height);
      picture.dispose();

      _frames[key] = _BakedFrame(
        image,
        Rect.fromLTWH(
          -bounds.ground.dx - pad,
          -bounds.ground.dy - pad,
          width.toDouble(),
          height.toDouble(),
        ),
      );
    } catch (_) {
      // Some platforms cannot rasterise a Picture into an Image. Keep the
      // display-list path so the game still starts.
      _imagesUnavailable = true;
      _pictureFor(key);
    }
  }

  Picture _pictureFor(int key) {
    return _pictures.putIfAbsent(key, () {
      final yaw = (key ~/ steerBuckets) * 2 * math.pi / buckets;
      _applySteer(key % steerBuckets);
      final recorder = PictureRecorder();
      final canvas = Canvas(recorder);
      group.render(
        canvas,
        position: Offset(0, footprint.height / 2),
        yaw: yaw,
        pitch: pitch,
        scale: scale,
        spacing: spacing,
        shadowColor: shadowColor,
      );
      return recorder.endRecording();
    });
  }

  /// Draws the group with the chassis' ground-slice centre at the origin.
  void paint(Canvas canvas, double yaw, double steer) {
    final key = _keyFor(yaw, steer);
    final frame = _frames[key];
    if (frame != null) {
      // The frame is anchored on the ground contact point; shift it so the
      // centre of the ground slice lands on the origin, like the pictures.
      canvas.save();
      canvas.translate(0, footprint.height / 2);
      frame.paint(canvas);
      canvas.restore();
      return;
    }
    canvas.drawPicture(_pictureFor(key));
  }

  void dispose() {
    for (final frame in _frames.values) {
      frame.dispose();
    }
    _frames.clear();
    for (final picture in _pictures.values) {
      picture.dispose();
    }
    _pictures.clear();
  }
}

/// One baked pose: a texture plus where it lands relative to the ground point.
class _BakedFrame {
  _BakedFrame(this.image, this.destination);

  final Image image;
  final Rect destination;

  static final Paint _paint = Paint()
    ..filterQuality = FilterQuality.none
    ..isAntiAlias = false;

  void paint(Canvas canvas) {
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      destination,
      _paint,
    );
  }

  void dispose() => image.dispose();
}
