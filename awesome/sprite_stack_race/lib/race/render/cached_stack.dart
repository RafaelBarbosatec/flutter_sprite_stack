import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';

import 'baked_stack_image.dart';

/// Pre-renders a [SpriteStack], one frame per yaw bucket.
///
/// The software rasterizer in [SpriteStack.render] is great for a single prop
/// but too heavy to run every frame for a whole scene. In a game the yaw only
/// has to be quantized (a few degrees is invisible with pixel art), so each
/// bucket is rendered once.
///
/// There are two caches:
///
/// - [_pictures], a recorded display list, used until [bake] runs;
/// - [_images], one rasterised [BakedStackImage] per bucket, which is what the
///   game draws.
///
/// The difference matters: replaying a picture re-executes every recorded op,
/// and a stack records one `drawPoints` per palette colour. A row of buildings
/// therefore costs hundreds of draw calls per frame. An image is a single
/// texture, so the same prop costs one `drawImageRect`.
///
/// Both caches are drawn around the **centre of the ground slice** (the
/// origin).
class CachedStack {
  CachedStack(
    this.stack, {
    this.scale = 1,
    this.buckets = 72,
    this.pitch = SpriteStack.defaultPitch,
    this.spacing = 1,
    this.shadowColor = const Color(0x55000000),
  });

  final SpriteStack stack;
  final double scale;
  final int buckets;
  final double pitch;
  final double spacing;
  final Color shadowColor;

  final Map<int, Picture> _pictures = {};
  final Map<int, BakedStackImage> _images = {};

  /// Set when `Picture.toImage` is unavailable on the platform.
  ///
  /// The game then keeps using the picture path: slower, but it still runs.
  bool _imagesUnavailable = false;

  /// How many buckets have been rasterised into images.
  int get bakedBuckets => _images.length;

  /// Whether every bucket is an image.
  bool get isBaked => _images.length == buckets;

  /// Size of the ground-slice footprint on screen.
  Size get footprint => Size(
        stack.sliceWidth * scale,
        stack.sliceHeight * SpriteStack.squashFor(pitch) * scale,
      );

  final Map<int, Rect> _bounds = {};

  /// Everything the prop paints, relative to [paint]'s origin: slices, outline
  /// and the ground shadow, with the same padding [BakedStackImage] bakes in.
  ///
  /// The footprint is only the ground slice, so a tall tree reaches far above
  /// it and a wide stand far to the sides. Culling has to use this rect — with
  /// `footprint` a prop would pop out while its body is still on screen.
  Rect paintBounds(double yaw) {
    final bucket = _bucketFor(yaw);
    return _bounds.putIfAbsent(bucket, () {
      final bounds = stack.boundsFor(
        yaw: bucket * 2 * math.pi / buckets,
        pitch: pitch,
        scale: scale,
        spacing: spacing,
        outline: true,
        shadow: true,
      );
      const pad = 3.0;
      return Rect.fromLTWH(
        -bounds.ground.dx - pad,
        -bounds.ground.dy - pad + footprint.height / 2,
        (bounds.size.width + pad * 2).ceilToDouble(),
        (bounds.size.height + pad * 2).ceilToDouble(),
      );
    });
  }

  int _bucketFor(double yaw) {
    final turn = (yaw / (2 * math.pi)) % 1.0;
    return (turn * buckets).round() % buckets;
  }

  /// Rasterises every bucket now. Call once in `onLoad`.
  Future<void> bake() async {
    for (var i = 0; i < buckets; i++) {
      await _bakeBucket(i);
    }
  }

  /// Rasterises only the bucket [yaw] falls into.
  ///
  /// World-aligned props that never turn (a grandstand row on a straight) use
  /// this: one image instead of the whole turntable.
  Future<void> bakeYaw(double yaw) => _bakeBucket(_bucketFor(yaw));

  Future<void> _bakeBucket(int bucket) async {
    if (_images.containsKey(bucket) || _imagesUnavailable) return;
    try {
      _images[bucket] = await BakedStackImage.bake(
        stack,
        yaw: bucket * 2 * math.pi / buckets,
        pitch: pitch,
        scale: scale,
        spacing: spacing,
        shadowColor: shadowColor,
      );
    } catch (_) {
      // Some platforms cannot rasterise a Picture into an Image. Keep the
      // display-list path so the game still starts.
      _imagesUnavailable = true;
      _pictureFor(bucket);
    }
  }

  Picture _pictureFor(int bucket) {
    return _pictures.putIfAbsent(bucket, () {
      final recorder = PictureRecorder();
      final canvas = Canvas(recorder);
      stack.render(
        canvas,
        position: Offset(0, footprint.height / 2),
        yaw: bucket * 2 * math.pi / buckets,
        pitch: pitch,
        scale: scale,
        spacing: spacing,
        shadowColor: shadowColor,
      );
      return recorder.endRecording();
    });
  }

  /// Records every bucket now, for callers that have not baked images.
  ///
  /// Prefer [bake]: this only avoids the first-render hitch, it does not turn
  /// the prop into a texture.
  void warmUp() {
    for (var i = 0; i < buckets; i++) {
      _pictureFor(i);
    }
  }

  /// Draws the stack with its ground-slice centre at the canvas origin.
  void paint(Canvas canvas, double yaw) {
    final bucket = _bucketFor(yaw);
    final baked = _images[bucket];
    if (baked != null) {
      // The image is anchored on the ground contact point; shift it so the
      // centre of the ground slice lands on the origin, like the pictures.
      canvas.save();
      canvas.translate(0, footprint.height / 2);
      baked.paint(canvas);
      canvas.restore();
      return;
    }
    canvas.drawPicture(_pictureFor(bucket));
  }

  void dispose() {
    for (final image in _images.values) {
      image.dispose();
    }
    _images.clear();
    for (final picture in _pictures.values) {
      picture.dispose();
    }
    _pictures.clear();
  }
}
