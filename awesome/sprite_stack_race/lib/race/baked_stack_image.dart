import 'dart:ui' as ui;

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';

/// A sprite stack rendered once into a [ui.Image].
///
/// A `Picture` is a **display list**: replaying it re-executes every recorded
/// op, and a stack records one `drawPoints` per palette colour. That is fine
/// for one prop, but a row of buildings multiplies both the colour groups and
/// the vertex count every frame. An image is a single texture, so the same prop
/// costs one `drawImageRect` no matter how many slices or colours it has.
///
/// Bake these once in `onLoad`; [paint] is then the whole per-frame cost.
class BakedStackImage {
  BakedStackImage._(this.image, this.destination);

  final ui.Image image;

  /// Where the image goes, relative to the ground contact point.
  final ui.Rect destination;

  /// Rasterises one stack frame at [yaw].
  static Future<BakedStackImage> bake(
    SpriteStack stack, {
    required double yaw,
    double pitch = SpriteStack.defaultPitch,
    double scale = 1,
    double spacing = 1,
    int frame = 0,
    bool outline = true,
    bool shadow = true,
    ui.Color shadowColor = const ui.Color(0xFFBAC6D4),
  }) async {
    final bounds = stack.boundsFor(
      yaw: yaw,
      pitch: pitch,
      scale: scale,
      spacing: spacing,
      frame: frame,
      outline: outline,
      shadow: shadow,
    );

    // `boundsFor` rounds the per-slice lift, documents a possible 1 px
    // overhang, and leaves the shadow's 2 px sideways offset out of the box.
    // Three pixels of slack covers all of it.
    const pad = 3.0;
    final width = (bounds.size.width + pad * 2).ceil();
    final height = (bounds.size.height + pad * 2).ceil();

    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    stack.render(
      canvas,
      position: bounds.ground + const ui.Offset(pad, pad),
      yaw: yaw,
      pitch: pitch,
      scale: scale,
      spacing: spacing,
      frame: frame,
      outline: outline,
      shadow: shadow,
      shadowColor: shadowColor,
    );

    final picture = recorder.endRecording();
    final image = await picture.toImage(width, height);
    picture.dispose();

    return BakedStackImage._(
      image,
      ui.Rect.fromLTWH(
        -bounds.ground.dx - pad,
        -bounds.ground.dy - pad,
        width.toDouble(),
        height.toDouble(),
      ),
    );
  }

  /// Draws the image with its ground point at the canvas origin.
  ///
  /// Nearest-neighbour on purpose: pixel art must stay crisp, and the cache is
  /// baked at exactly the scale it is drawn at.
  void paint(ui.Canvas canvas) {
    canvas.drawImageRect(
      image,
      ui.Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      destination,
      ui.Paint()
        ..filterQuality = ui.FilterQuality.none
        ..isAntiAlias = false,
    );
  }

  void dispose() => image.dispose();
}
