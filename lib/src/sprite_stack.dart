import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/services.dart' show rootBundle;

import 'baked_sprite_stack.dart';
import 'slice_cut.dart';
import 'sprite_stack_bounds.dart';
import 'sprite_stack_motion.dart';
import 'sprite_stack_volume.dart';

/// Where [SpriteStack.render] puts its `position` relative to the sprite.
///
/// A sprite stack is a strip of cross-sections, so the only rotation-invariant
/// point of the ground slice is its **centre**: it is what stays put when the
/// slices turn. Classic sprite anchoring uses the bottom edge instead, which is
/// the edge facing the viewer — fine for a lone sprite, wrong for a prop in a
/// scene, because the drawn footprint then swings around the scene point every
/// time the camera orbits.
enum SpriteStackAnchor {
  /// Bottom-centre of the ground slice, i.e. the front edge of the footprint.
  ///
  /// The historical behaviour of [SpriteStack.render], kept as the default so
  /// a plain sprite keeps its feet on the position it is given.
  bottomCentre,

  /// Centre of the opaque footprint: the union of every slice of the frame.
  ///
  /// `position` is then the point the prop stands on — the same point its
  /// footprint (and a `SpriteStackCollider`) is centred on — so the prop turns
  /// in place while the camera goes round it.
  footprintCentre,
}

/// One stack placed inside another stack's art space, for
/// [SpriteStack.renderComposite].
///
/// This is the engine type behind `SpriteStackGroup`: a stack plus where its
/// ground slice centre sits on the parent's ground plane, how high it starts
/// and how it is turned and scaled relative to the parent.
class SpriteStackPart {
  const SpriteStackPart({
    required this.stack,
    this.offset = Offset.zero,
    this.elevation = 0,
    this.yaw = 0,
    this.scale = 1,
    this.frame = 0,
  }) : assert(scale > 0, 'scale must be greater than 0');

  /// The attached stack: its own strip, slice grid, frames, outline and shadow.
  final SpriteStack stack;

  /// Ground slice centre of the part, in the parent's art pixels, measured
  /// from the centre of the parent's ground slice.
  final Offset offset;

  /// The parent slice the part starts on: its height above the ground plane,
  /// in parent slices (`0` = the parent's own ground slice).
  final double elevation;

  /// Local rotation around the vertical axis, added to the parent's `yaw`.
  final double yaw;

  /// Scale relative to the parent's `scale`.
  final double scale;

  /// Row of the part's frame atlas to draw (clamped like [SpriteStack.render]).
  final int frame;
}

/// A sprite-stacked prop.
///
/// The asset is a **horizontal strip of cross-sections**, ground slice first
/// (left). Slice `0` is the bottom of the object and the last slice is the top.
/// Each slice has the same size, so a strip of `N` slices is
/// `(N * sliceWidth) x sliceHeight` pixels.
///
/// A stack can also hold several **frames**: stack the strips vertically and
/// the atlas becomes `(N * sliceWidth) x (frameCount * sliceHeight)`, frame `0`
/// on top. All frames share the slice geometry; only the frame index changes
/// what is drawn. Use [SpriteStackAnimation] to drive that index over time.
///
/// Rendering is done at runtime in a 1x art-pixel buffer exactly like the
/// reference `viewer.html`: every slice is inverse-mapped per screen pixel with
/// nearest sampling, the finished stack is outlined once and the whole buffer
/// is then scaled up with integer pixels. That gives the same uniform,
/// seam-free pixel-art silhouette as the HTML preview.
class SpriteStack {
  SpriteStack._(
    this.image,
    this.sliceCount,
    this.frameCount,
    this._pixels,
    this._footprintMasks,
  )   : sliceWidth = image.width ~/ sliceCount,
        sliceHeight = image.height ~/ frameCount;

  /// Builds a stack from an already decoded strip (or frame atlas) image.
  ///
  /// Throws [ArgumentError] when [sliceCount] or [frameCount] is not positive,
  /// when the image width is not divisible by [sliceCount], or when its height
  /// is not divisible by [frameCount].
  ///
  /// Stacks created this way do not have pre-extracted pixels, so [render]
  /// falls back to the older per-slice `drawImageRect` path (and the ground
  /// slice is used for [shadow]).
  factory SpriteStack.fromImage(
    Image image, {
    required int sliceCount,
    int frameCount = 1,
  }) {
    _validate(
      sliceCount: sliceCount,
      frameCount: frameCount,
      width: image.width,
      height: image.height,
    );
    return SpriteStack._(image, sliceCount, frameCount, null, null);
  }

  /// Loads and decodes a strip from a Flutter asset.
  static Future<SpriteStack> load(
    String assetPath, {
    required int sliceCount,
    int frameCount = 1,
  }) async {
    final data = await rootBundle.load(assetPath);
    return decode(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      sliceCount: sliceCount,
      frameCount: frameCount,
    );
  }

  /// Decodes a strip (or a vertical atlas of frames) from raw image bytes.
  static Future<SpriteStack> decode(
    Uint8List bytes, {
    required int sliceCount,
    int frameCount = 1,
  }) async {
    if (sliceCount <= 0) {
      throw ArgumentError.value(
          sliceCount, 'sliceCount', 'must be greater than 0');
    }
    if (frameCount <= 0) {
      throw ArgumentError.value(
          frameCount, 'frameCount', 'must be greater than 0');
    }

    final codec = await instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    final image = frame.image;
    if (image.width % sliceCount != 0 || image.height % frameCount != 0) {
      image.dispose();
      codec.dispose();
      throw ArgumentError(
        'Image ${image.width}x${image.height} does not split into '
        '$sliceCount slices x $frameCount frames',
      );
    }
    final byteData = await image.toByteData(format: ImageByteFormat.rawRgba);
    final pixels = byteData?.buffer.asUint8List();
    final sliceWidth = image.width ~/ sliceCount;
    final sliceHeight = image.height ~/ frameCount;

    final footprintMasks = pixels == null
        ? null
        : _buildFootprintMasks(
            pixels,
            sliceCount: sliceCount,
            sliceWidth: sliceWidth,
            sliceHeight: sliceHeight,
            frameCount: frameCount,
          );

    return SpriteStack._(
      image,
      sliceCount,
      frameCount,
      pixels,
      footprintMasks,
    );
  }

  static void _validate({
    required int sliceCount,
    required int frameCount,
    required int width,
    required int height,
  }) {
    if (sliceCount <= 0) {
      throw ArgumentError.value(
          sliceCount, 'sliceCount', 'must be greater than 0');
    }
    if (frameCount <= 0) {
      throw ArgumentError.value(
          frameCount, 'frameCount', 'must be greater than 0');
    }
    if (width % sliceCount != 0) {
      throw ArgumentError(
        'Image width $width is not divisible by sliceCount $sliceCount',
      );
    }
    if (height % frameCount != 0) {
      throw ArgumentError(
        'Image height $height is not divisible by frameCount $frameCount',
      );
    }
  }

  /// The strip: slices side by side, ground slice on the left.
  final Image image;

  /// How many cross-sections the strip contains.
  final int sliceCount;

  /// How many animation frames the asset holds, stacked vertically.
  final int frameCount;

  /// Width of a single slice, in source pixels.
  final int sliceWidth;

  /// Height of a single slice (one frame row), in source pixels.
  final int sliceHeight;

  /// Raw RGBA pixels of the whole atlas, when the stack was built with [load]
  /// or [decode]. Used by the software rasterizer.
  final Uint8List? _pixels;

  /// Union of every slice's alpha (one byte per art pixel) for each frame, used
  /// as the projected ground shadow by the software rasterizer.
  final Uint8List? _footprintMasks;

  /// GPU quad path state, built on the first [renderQuads] call and kept for
  /// the stack's lifetime.
  ImageShader? _quadShader;
  Paint? _quadPaint;
  Paint? _quadOutlinePaint;
  List<Image?>? _footprintImages;

  /// Default pitch: `asin(0.75)`, the same 0.75 vertical squash the reference
  /// viewer uses for its angled top-down camera.
  static const double defaultPitch = 0.848062078981481;

  /// Size of one slice in source pixels.
  Size get sliceSize => Size(sliceWidth.toDouble(), sliceHeight.toDouble());

  /// Converts a [pitch] angle into the vertical squash applied to each slice.
  ///
  /// `0` looks at the object edge-on and `pi / 2` looks straight down. The
  /// result is clamped to `0.08..1` so the stack never collapses completely.
  static double squashFor(double pitch) {
    final clamped = pitch.clamp(0.0, math.pi / 2).toDouble();
    return math.sin(clamped).clamp(0.08, 1.0).toDouble();
  }

  /// Height of the rendered stack, in source pixels.
  double heightFor({double pitch = defaultPitch, double spacing = 1}) =>
      sliceHeight * squashFor(pitch) + (sliceCount - 1) * spacing;

  /// Union of the opaque rectangles of every slice in [frame], in source
  /// pixels, or `null` when the stack has no readable pixels.
  ///
  /// This is the 2D footprint of the art. Its centre is the pivot
  /// [SpriteStackAnchor.footprintCentre] uses, so a rotating prop turns around
  /// the middle of what is actually drawn instead of around the transparent
  /// padding of the strip.
  ///
  /// Stacks built with [fromImage] cannot be read back and return `null`.
  Rect? footprintFor({int frame = 0}) {
    final opaque = _opaqueBounds;
    if (opaque == null) return null;
    final index = frameCount == 1 ? 0 : frame.clamp(0, frameCount - 1);
    final cache = _footprints ??= List<Rect?>.filled(frameCount, null);
    final cached = cache[index];
    if (cached != null) return cached;

    var minX = sliceWidth;
    var minY = sliceHeight;
    var maxX = -1;
    var maxY = -1;
    for (var slice = 0; slice < sliceCount; slice++) {
      final at = (index * sliceCount + slice) * 4;
      if (opaque[at + 2] < opaque[at]) continue; // fully transparent slice
      if (opaque[at] < minX) minX = opaque[at];
      if (opaque[at + 1] < minY) minY = opaque[at + 1];
      if (opaque[at + 2] > maxX) maxX = opaque[at + 2];
      if (opaque[at + 3] > maxY) maxY = opaque[at + 3];
    }
    if (maxX < minX || maxY < minY) return null;
    return cache[index] = Rect.fromLTRB(
      minX.toDouble(),
      minY.toDouble(),
      maxX + 1.0,
      maxY + 1.0,
    );
  }

  List<Rect?>? _footprints;

  /// Offset from `position` to the point [anchor] puts on it, in device pixels.
  ///
  /// [SpriteStackAnchor.bottomCentre] is `Offset.zero`. The footprint anchor
  /// shifts the drawing so the centre of [footprintFor] lands on `position`;
  /// the shift depends on [yaw] because the slices turn around their centre,
  /// which is exactly the term that used to make a prop drift across its own
  /// footprint as the camera orbited.
  Offset anchorOffset({
    SpriteStackAnchor anchor = SpriteStackAnchor.bottomCentre,
    double yaw = 0,
    double pitch = defaultPitch,
    double scale = 1,
    int frame = 0,
  }) {
    if (anchor == SpriteStackAnchor.bottomCentre) return Offset.zero;
    final footprint = footprintFor(frame: frame);
    final u = footprint == null ? 0.0 : footprint.center.dx - sliceWidth / 2;
    final v = footprint == null ? 0.0 : footprint.center.dy - sliceHeight / 2;
    final ca = math.cos(yaw);
    final sa = math.sin(yaw);
    final squash = squashFor(pitch);
    return Offset(
      -(u * ca - v * sa) * scale,
      (sliceHeight / 2 - (u * sa + v * ca)) * squash * scale,
    );
  }

  /// Reconstructs the voxel volume of this stack, for 3D scenes and tooling.
  ///
  /// Every slice is a horizontal cross-section, so stacking them in order
  /// rebuilds the object's volume. [frame] selects an atlas row (clamped, like
  /// [render]) and [alphaThreshold] decides which pixels count as solid: a
  /// pixel is solid when its alpha is `>=` the threshold.
  ///
  /// Only stacks built with [load] or [decode] keep their raw pixels. A stack
  /// built with [fromImage] cannot be read back synchronously, so this throws
  /// a [StateError] for it.
  ///
  /// ```dart
  /// final volume = stack.toVolume();
  /// final mesh = const SpriteStackMesher().build(volume);
  /// ```
  SpriteStackVolume toVolume({int frame = 0, int alphaThreshold = 128}) {
    final pixels = _pixels;
    if (pixels == null) {
      throw StateError(
        'SpriteStack.toVolume() needs raw pixels; build the stack with '
        'SpriteStack.load() or SpriteStack.decode() instead of '
        'SpriteStack.fromImage().',
      );
    }
    return SpriteStackVolume.fromPixels(
      pixels,
      sliceWidth: sliceWidth,
      sliceHeight: sliceHeight,
      sliceCount: sliceCount,
      frameCount: frameCount,
      frame: frame,
      alphaThreshold: alphaThreshold,
    );
  }

  /// Draws the stack with its **bottom-center** at [position].
  ///
  /// [yaw] is the rotation around the vertical axis, in radians.
  /// [pitch] tilts the camera (`0`..`pi / 2`).
  /// [spacing] is the lift between slices, in source pixels.
  /// [scale] scales the whole prop. Keep it an integer for crisp pixels.
  /// [outline] draws a crisp 1 px outer outline around the finished stack, the
  /// same way the reference viewer does.
  /// [shadow] draws the projected ground shadow (the union of all slices)
  /// before the stack.
  /// [pixelSnap] rounds the ground anchor (and the per-slice lifts of the
  /// fallback path) to whole pixels, so an integer [scale] lands exactly on the
  /// device pixel grid instead of blurring every edge.
  /// [outlineColor] and [shadowColor] control those two passes; the shadow
  /// defaults to black at 33% alpha, which reads on a bright or a dark ground.
  /// [frame] selects the row of a frame atlas; it is clamped to the available
  /// frames and ignored when [frameCount] is `1`.
  /// [motion] deforms each slice (sway, lean); [time] is the clock it reads, in
  /// seconds. Motion shifts slices in whole art pixels in the software
  /// rasterizer and continuously in the fallback path.
  /// [cut] hides slices above (or below) a frontier, for roof-off cutaways.
  /// [roll] tilts the finished sprite in screen space, around a pivot
  /// [rollPivot] of the way up the body (`0` = the ground point, `1` = the
  /// top). Like [pitch], it is a drawing effect, not a re-projection: the
  /// silhouette rotates but no new side of the prop is revealed.
  ///
  /// [anchor] selects which point of the sprite lands on [position]. The
  /// default [SpriteStackAnchor.bottomCentre] is classic sprite anchoring;
  /// [SpriteStackAnchor.footprintCentre] pivots on the centre of the drawn
  /// footprint, so a stack that turns with the camera stays in place instead of
  /// swinging around its front edge.
  ///
  /// [sliceStep] draws every `N`th cross-section instead of all of them, always
  /// keeping the ground slice and the top one. Each drawn slice stays at its
  /// true height, so the silhouette and [heightFor] do not change: what goes
  /// away are cross-sections that sit `N * spacing` art pixels apart, which is
  /// worth doing when that spacing lands below a device pixel. `1` draws every
  /// slice. The scene picks this automatically for distant props.
  void render(
    Canvas canvas, {
    required Offset position,
    double yaw = 0,
    double pitch = defaultPitch,
    double scale = 1,
    double spacing = 1,
    int frame = 0,
    StackMotion? motion,
    double time = 0,
    SliceCut? cut,
    Paint? paint,
    bool outline = true,
    bool shadow = true,
    bool pixelSnap = true,
    Color outlineColor = const Color(0xFF181C24),
    Color shadowColor = const Color(0x55000000),
    double roll = 0,
    double rollPivot = 0,
    int sliceStep = 1,
    SpriteStackAnchor anchor = SpriteStackAnchor.bottomCentre,
  }) {
    final squash = squashFor(pitch);
    final frameIndex = frameCount == 1 ? 0 : frame.clamp(0, frameCount - 1);
    // `position` names the point the caller wants the prop to occupy; the
    // renderer works from the bottom-centre of the ground slice, so the anchor
    // translates between the two. Zero for [SpriteStackAnchor.bottomCentre].
    final drawPosition = anchor == SpriteStackAnchor.bottomCentre
        ? position
        : position +
            anchorOffset(
              anchor: anchor,
              yaw: yaw,
              pitch: pitch,
              scale: scale,
              frame: frameIndex,
            );

    // Roll tilts the finished sprite in screen space, around a pivot
    // `rollPivot` of the way up the body (`0` keeps the ground point planted).
    // It is a 2D effect like the pitch squash, not a re-projection: the shadow
    // and the slices move together.
    final pivot = roll == 0
        ? null
        : Offset(
            drawPosition.dx,
            drawPosition.dy -
                heightFor(pitch: pitch, spacing: spacing) * scale * rollPivot,
          );
    if (pivot != null) {
      canvas.save();
      canvas.translate(pivot.dx, pivot.dy);
      canvas.rotate(roll);
      canvas.translate(-pivot.dx, -pivot.dy);
    }
    final activeMotion = (motion == null || motion.isEmpty) ? null : motion;
    final activeCut = (cut == null || !cut.isActive) ? null : cut;

    if (_pixels != null && paint == null) {
      _renderSoftware(
        canvas,
        position: drawPosition,
        yaw: yaw,
        squash: squash,
        scale: scale,
        spacing: spacing,
        frame: frameIndex,
        motion: activeMotion,
        time: time,
        cut: activeCut,
        outline: outline,
        shadow: shadow,
        pixelSnap: pixelSnap,
        outlineColor: outlineColor,
        shadowColor: shadowColor,
        sliceStep: sliceStep,
      );
    } else {
      _renderSlices(
        canvas,
        position: drawPosition,
        yaw: yaw,
        squash: squash,
        scale: scale,
        spacing: spacing,
        frame: frameIndex,
        motion: activeMotion,
        time: time,
        cut: activeCut,
        paint: paint,
        outline: outline,
        shadow: shadow,
        pixelSnap: pixelSnap,
        outlineColor: outlineColor,
        shadowColor: shadowColor,
        sliceStep: sliceStep,
      );
    }
    if (pivot != null) canvas.restore();
  }

  // ---------------------------------------------------------------------
  // GPU quad path (experimental)
  // ---------------------------------------------------------------------

  /// Largest strip width, in source pixels, that [renderQuads] will sample as
  /// one GPU texture.
  ///
  /// WebGL and some mobile GPUs cap a texture at 4096 px; the 70-slice
  /// grandstand strip is 8400 px wide and would not fit. A stack above the cap
  /// keeps using the software rasterizer — [renderQuads] falls back to
  /// [render] for it. Raise the value on a target that allows more.
  static int maxGpuTextureWidth = 4096;

  /// Whether [renderQuads] can sample the whole strip as one GPU texture.
  bool get fitsGpuTexture => image.width <= maxGpuTextureWidth;

  /// Draws this stack as **textured quads on the GPU** (experimental).
  ///
  /// The same picture as [render], through a different machine: every drawn
  /// slice is a quad in a single [Vertices] batch whose texture coordinates
  /// point into the strip's [image], and the canvas samples that texture with
  /// nearest filtering. No pixel is looped over in Dart.
  ///
  /// When a pitch so shallow makes a slice project shorter than the lift to
  /// the next drawn slice, the quad is stretched to cover the step so no line
  /// of background opens between slices — the same thing the 1x rasterizer
  /// gets from rounding a slice out to a whole art-pixel row.
  ///
  /// It is a separate entry point while the path is being measured; [render]
  /// stays the reference for bounds, picking and the pixel tests. Known
  /// differences:
  ///
  ///  * a [SliceCut] fade is a cut: a slice is drawn or skipped, there is no
  ///    ordered dither per art pixel;
  ///  * the 1 px ink ring is four offset copies of the silhouette (the same
  ///    technique as the `drawImageRect` fallback), not a dilation of a merged
  ///    buffer — same thickness, slightly different corners;
  ///  * sampling happens on the device pixel grid, so a rotated slice's edge
  ///    can land a pixel away from the 1x rasterizer's;
  ///  * a strip wider than [maxGpuTextureWidth] is drawn by [render].
  ///
  /// With [stepped] the quads are first rasterised into a 1x art-pixel tile
  /// (an offscreen `Picture.toImageSync`, one small texture per call) and that
  /// tile is drawn scaled up with nearest filtering — the same quantisation the
  /// software rasterizer gets from its 1x buffer, so the silhouette keeps the
  /// pixel-art staircase instead of a smooth device-pixel edge. The tile costs
  /// one extra offscreen pass per call; when `toImageSync` is unavailable the
  /// call falls back to drawing the quads directly, unstepped.
  void renderQuads(
    Canvas canvas, {
    required Offset position,
    double yaw = 0,
    double pitch = defaultPitch,
    double scale = 1,
    double spacing = 1,
    int frame = 0,
    StackMotion? motion,
    double time = 0,
    SliceCut? cut,
    bool outline = true,
    bool shadow = true,
    bool pixelSnap = true,
    Color outlineColor = const Color(0xFF181C24),
    Color shadowColor = const Color(0x55000000),
    double roll = 0,
    double rollPivot = 0,
    int sliceStep = 1,
    SpriteStackAnchor anchor = SpriteStackAnchor.bottomCentre,
    bool stepped = false,
  }) {
    if (!fitsGpuTexture) {
      render(
        canvas,
        position: position,
        yaw: yaw,
        pitch: pitch,
        scale: scale,
        spacing: spacing,
        frame: frame,
        motion: motion,
        time: time,
        cut: cut,
        outline: outline,
        shadow: shadow,
        pixelSnap: pixelSnap,
        outlineColor: outlineColor,
        shadowColor: shadowColor,
        roll: roll,
        rollPivot: rollPivot,
        sliceStep: sliceStep,
        anchor: anchor,
      );
      return;
    }

    final squash = squashFor(pitch);
    final frameIndex = frameCount == 1 ? 0 : frame.clamp(0, frameCount - 1);
    final drawPosition = anchor == SpriteStackAnchor.bottomCentre
        ? position
        : position +
            anchorOffset(
              anchor: anchor,
              yaw: yaw,
              pitch: pitch,
              scale: scale,
              frame: frameIndex,
            );

    final pivot = roll == 0
        ? null
        : Offset(
            drawPosition.dx,
            drawPosition.dy -
                heightFor(pitch: pitch, spacing: spacing) * scale * rollPivot,
          );
    if (pivot != null) {
      canvas.save();
      canvas.translate(pivot.dx, pivot.dy);
      canvas.rotate(roll);
      canvas.translate(-pivot.dx, -pivot.dy);
    }

    // The ground slice centre, on the same snapped grid the software
    // rasterizer uses, so both paths put the prop in the same place.
    final rawAnchorY = drawPosition.dy - sliceHeight * squash * scale / 2;
    final originX =
        pixelSnap ? drawPosition.dx.roundToDouble() : drawPosition.dx;
    final originY = pixelSnap ? rawAnchorY.roundToDouble() : rawAnchorY;

    if (stepped) {
      _paintQuadsStepped(
        canvas,
        originX: originX,
        originY: originY,
        scale: scale,
        yaw: yaw,
        pitch: pitch,
        squash: squash,
        spacing: spacing,
        frame: frameIndex,
        motion: motion,
        time: time,
        cut: cut,
        outline: outline,
        shadow: shadow,
        outlineColor: outlineColor,
        shadowColor: shadowColor,
        sliceStep: sliceStep,
      );
      if (pivot != null) canvas.restore();
      return;
    }

    _paintQuads(
      canvas,
      originX: originX,
      originY: originY,
      scale: scale,
      yaw: yaw,
      squash: squash,
      spacing: spacing,
      frame: frameIndex,
      motion: motion,
      time: time,
      cut: cut,
      outline: outline,
      shadow: shadow,
      outlineColor: outlineColor,
      shadowColor: shadowColor,
      sliceStep: sliceStep,
    );
    if (pivot != null) canvas.restore();
  }

  /// Rasterises the quad path at 1 art pixel into an offscreen tile and blits
  /// it scaled up with nearest filtering — the stepped silhouette.
  ///
  /// The tile's top-left lands at the origin the quads use (the ground slice
  /// centre) minus the bounds `boundsFor(scale: 1)` reports, so the tile and
  /// the direct path put the prop in the same place. Falls back to the direct
  /// quads when the platform cannot rasterise a picture synchronously.
  void _paintQuadsStepped(
    Canvas canvas, {
    required double originX,
    required double originY,
    required double scale,
    required double yaw,
    required double pitch,
    required double squash,
    required double spacing,
    required int frame,
    required StackMotion? motion,
    required double time,
    required SliceCut? cut,
    required bool outline,
    required bool shadow,
    required Color outlineColor,
    required Color shadowColor,
    required int sliceStep,
  }) {
    final bounds = boundsFor(
      yaw: yaw,
      pitch: pitch,
      scale: 1,
      spacing: spacing,
      cut: cut,
      outline: outline,
      shadow: shadow,
      frame: frame,
    );
    const pad = 3.0;
    final tw = (bounds.size.width + pad * 2).ceil();
    final th = (bounds.size.height + pad * 2).ceil();
    if (tw <= 0 || th <= 0) return;

    // In the tile, one unit is one art pixel; the anchor the quads use is the
    // ground slice centre, which sits half a footprint below `position`.
    // Rounding to whole art pixels keeps the tile's pixel blocks on the same
    // art grid the software rasterizer draws on (cells at integer offsets from
    // the anchor), so the staircase lines up with it.
    final tileOriginX = (pad + bounds.ground.dx).roundToDouble();
    final tileOriginY =
        (pad + bounds.ground.dy - sliceHeight * squash / 2).roundToDouble();

    final recorder = PictureRecorder();
    final tile = Canvas(recorder);
    _paintQuads(
      tile,
      originX: tileOriginX,
      originY: tileOriginY,
      scale: 1,
      yaw: yaw,
      squash: squash,
      spacing: spacing,
      frame: frame,
      motion: motion,
      time: time,
      cut: cut,
      outline: outline,
      shadow: shadow,
      outlineColor: outlineColor,
      shadowColor: shadowColor,
      sliceStep: sliceStep,
    );
    final picture = recorder.endRecording();
    final Image tileImage;
    try {
      tileImage = picture.toImageSync(tw, th);
    } catch (_) {
      picture.dispose();
      _paintQuads(
        canvas,
        originX: originX,
        originY: originY,
        scale: scale,
        yaw: yaw,
        squash: squash,
        spacing: spacing,
        frame: frame,
        motion: motion,
        time: time,
        cut: cut,
        outline: outline,
        shadow: shadow,
        outlineColor: outlineColor,
        shadowColor: shadowColor,
        sliceStep: sliceStep,
      );
      return;
    }
    picture.dispose();

    final paint = Paint()
      ..filterQuality = FilterQuality.none
      ..isAntiAlias = false;
    canvas.drawImageRect(
      tileImage,
      Rect.fromLTWH(0, 0, tw.toDouble(), th.toDouble()),
      Rect.fromLTWH(
        originX - tileOriginX * scale,
        originY - tileOriginY * scale,
        tw * scale,
        th * scale,
      ),
      paint,
    );
    tileImage.dispose();
  }

  /// The quad path in art coordinates, anchored on the ground slice centre at
  /// ([originX], [originY]) and multiplied by [scale].
  void _paintQuads(
    Canvas canvas, {
    required double originX,
    required double originY,
    required double scale,
    required double yaw,
    required double squash,
    required double spacing,
    required int frame,
    required StackMotion? motion,
    required double time,
    required SliceCut? cut,
    required bool outline,
    required bool shadow,
    required Color outlineColor,
    required Color shadowColor,
    required int sliceStep,
  }) {
    final ca = math.cos(yaw);
    final sa = math.sin(yaw);
    final w = sliceWidth.toDouble();
    final h = sliceHeight.toDouble();
    final n = sliceCount;
    final step = sliceStep < 1 ? 1 : sliceStep;

    if (shadow) {
      _renderQuadShadow(
        canvas,
        frame: frame,
        originX: originX,
        originY: originY,
        yaw: yaw,
        squash: squash,
        scale: scale,
        color: shadowColor,
      );
    }

    final opaque = _opaqueBounds;
    final maxQuads = math.min(n, 16383);
    final positions = Float32List(maxQuads * 8);
    final texels = Float32List(maxQuads * 8);
    final colors = Int32List(maxQuads * 4);
    final indices = Uint16List(maxQuads * 6);
    var quads = 0;

    for (var z = 0; z < n; z++) {
      if (quads >= maxQuads) break;
      if (step > 1 && z % step != 0 && z != n - 1) continue;
      if (cut != null && cut.visibilityAt(z) < 0.5) continue;

      // Only the slice's opaque rectangle becomes a quad: the transparent
      // margin around the art would be shaded for nothing.
      double sx0 = 0;
      double sy0 = 0;
      double sx1 = w;
      double sy1 = h;
      if (opaque != null) {
        final at = (frame * n + z) * 4;
        final bx0 = opaque[at];
        final by0 = opaque[at + 1];
        final bx1 = opaque[at + 2];
        final by1 = opaque[at + 3];
        if (bx1 < bx0) continue; // fully transparent slice
        sx0 = bx0.toDouble();
        sy0 = by0.toDouble();
        sx1 = bx1 + 1.0;
        sy1 = by1 + 1.0;
      }

      // Lift and sway snap to the art-pixel grid first (like the software
      // rasterizer's buffer), then scale to device pixels.
      final shift = motion?.offsetAt(z, n, time) ?? Offset.zero;
      final lift = (z * spacing).roundToDouble() * scale;
      final cx = originX + shift.dx.roundToDouble() * scale;
      final cy = originY - lift + shift.dy.roundToDouble() * scale;

      final u0 = sx0 - w / 2;
      final u1 = sx1 - w / 2;
      final v0 = sy0 - h / 2;
      final v1 = sy1 - h / 2;
      final column = z * w;
      final top = frame * h;

      // At a shallow pitch a slice can project shorter than the lift to the
      // next drawn slice (the opaque box is only part of the slice height, and
      // [sliceStep] skips slices), so the quads would leave a line of
      // background between them. Stretch the quad to cover the step — the
      // rasterizer never had the gap: a slice always covers at least one
      // art-pixel row there and the lift is whole rows.
      final covered = _coverVertical(
        u0: u0,
        u1: u1,
        v0: v0,
        v1: v1,
        yaw: yaw,
        partScale: 1,
        squash: squash,
        coverage: spacing * step,
      );
      final gu0 = covered.$1;
      final gu1 = covered.$2;
      final gv0 = covered.$3;
      final gv1 = covered.$4;

      final base = quads * 4;
      final p = base * 2;
      positions[p] = cx + (gu0 * ca - gv0 * sa) * scale;
      positions[p + 1] = cy + (gu0 * sa + gv0 * ca) * squash * scale;
      positions[p + 2] = cx + (gu1 * ca - gv0 * sa) * scale;
      positions[p + 3] = cy + (gu1 * sa + gv0 * ca) * squash * scale;
      positions[p + 4] = cx + (gu1 * ca - gv1 * sa) * scale;
      positions[p + 5] = cy + (gu1 * sa + gv1 * ca) * squash * scale;
      positions[p + 6] = cx + (gu0 * ca - gv1 * sa) * scale;
      positions[p + 7] = cy + (gu0 * sa + gv1 * ca) * squash * scale;

      texels[p] = column + sx0;
      texels[p + 1] = top + sy0;
      texels[p + 2] = column + sx1;
      texels[p + 3] = top + sy0;
      texels[p + 4] = column + sx1;
      texels[p + 5] = top + sy1;
      texels[p + 6] = column + sx0;
      texels[p + 7] = top + sy1;

      colors[base] = 0xFFFFFFFF;
      colors[base + 1] = 0xFFFFFFFF;
      colors[base + 2] = 0xFFFFFFFF;
      colors[base + 3] = 0xFFFFFFFF;

      final i = quads * 6;
      indices[i] = base;
      indices[i + 1] = base + 1;
      indices[i + 2] = base + 2;
      indices[i + 3] = base;
      indices[i + 4] = base + 2;
      indices[i + 5] = base + 3;
      quads++;
    }

    if (quads == 0) {
      if (pivot != null) canvas.restore();
      return;
    }

    final vertices = Vertices.raw(
      VertexMode.triangles,
      Float32List.sublistView(positions, 0, quads * 8),
      colors: Int32List.sublistView(colors, 0, quads * 4),
      textureCoordinates: Float32List.sublistView(texels, 0, quads * 8),
      indices: Uint16List.sublistView(indices, 0, quads * 6),
    );
    final shader = _quadShader ??= ImageShader(
      image,
      TileMode.clamp,
      TileMode.clamp,
      _identityMatrix,
      filterQuality: FilterQuality.none,
    );

    try {
      if (outline) {
        final outlinePaint = (_quadOutlinePaint ??= Paint())
          ..shader = shader
          ..colorFilter = ColorFilter.mode(outlineColor, BlendMode.srcIn)
          ..isAntiAlias = false;
        for (final offset in _outlineOffsets) {
          canvas.save();
          canvas.translate(offset.dx * scale, offset.dy * scale);
          canvas.drawVertices(vertices, BlendMode.modulate, outlinePaint);
          canvas.restore();
        }
      }
      final bodyPaint = (_quadPaint ??= Paint())
        ..shader = shader
        ..colorFilter = null
        ..isAntiAlias = false;
      canvas.drawVertices(vertices, BlendMode.modulate, bodyPaint);
    } finally {
      vertices.dispose();
    }
  }

  /// Draws this stack and [parts] as textured quads, merged by height
  /// (experimental GPU sibling of [renderComposite]).
  ///
  /// Every slice of every part becomes its own textured quad, drawn in the
  /// same bottom-to-top order a merged strip would use, so the parts occlude
  /// each other like [renderComposite] does. The ground shadow is the union
  /// of the casters' footprints, composited once so overlapping footprints do
  /// not darken twice. Returns `false` (drawing nothing) when a strip is
  /// wider than [maxGpuTextureWidth], so the caller can fall back to the
  /// software path.
  /// With [stepped] the quads are rasterised into a 1x art-pixel tile first
  /// and that tile is blitted scaled up with nearest filtering, the same
  /// quantisation the merged software rasterizer gets from its 1x buffer (see
  /// [renderQuads]).
  bool renderCompositeQuads(
    Canvas canvas, {
    required Offset position,
    required List<SpriteStackPart> parts,
    double yaw = 0,
    double pitch = defaultPitch,
    double scale = 1,
    double spacing = 1,
    int frame = 0,
    StackMotion? motion,
    double time = 0,
    SliceCut? cut,
    bool outline = true,
    bool shadow = true,
    bool pixelSnap = true,
    Color outlineColor = const Color(0xFF181C24),
    Color shadowColor = const Color(0x55000000),
    int sliceStep = 1,
    bool stepped = false,
  }) {
    if (!fitsGpuTexture) return false;
    for (final part in parts) {
      if (!part.stack.fitsGpuTexture) return false;
    }

    final squash = math.max(squashFor(pitch), 0.1);
    final frameIndex = frameCount == 1 ? 0 : frame.clamp(0, frameCount - 1);
    final step = sliceStep < 1 ? 1 : sliceStep;

    // Every slice of the group, in the order a single strip would draw them.
    final pieces = <_QuadPiece>[];
    var order = 0;
    for (var z = 0; z < sliceCount; z++) {
      if (step > 1 && z % step != 0 && z != sliceCount - 1) continue;
      final visibility = cut?.visibilityAt(z) ?? 1.0;
      if (visibility < 0.5) continue;
      pieces.add(_QuadPiece(
        stack: this,
        slice: z,
        frame: frameIndex,
        offset: motion?.offsetAt(z, sliceCount, time) ?? Offset.zero,
        partYaw: 0,
        partScale: 1,
        z: z.toDouble(),
        order: order++,
      ));
    }
    for (final part in parts) {
      final stack = part.stack;
      final partFrame =
          stack.frameCount == 1 ? 0 : part.frame.clamp(0, stack.frameCount - 1);
      for (var k = 0; k < stack.sliceCount; k++) {
        pieces.add(_QuadPiece(
          stack: stack,
          slice: k,
          frame: partFrame,
          offset: part.offset,
          partYaw: part.yaw,
          partScale: part.scale,
          z: part.elevation + k * part.scale,
          order: order++,
        ));
      }
    }
    if (pieces.isEmpty) return true;
    pieces.sort((a, b) {
      final byHeight = a.z.compareTo(b.z);
      return byHeight != 0 ? byHeight : a.order.compareTo(b.order);
    });

    final rawAnchorY = position.dy - sliceHeight * squash * scale / 2;
    final originX = pixelSnap ? position.dx.roundToDouble() : position.dx;
    final originY = pixelSnap ? rawAnchorY.roundToDouble() : rawAnchorY;

    if (stepped) {
      _paintCompositeQuadsStepped(
        canvas,
        pieces: pieces,
        parts: parts,
        originX: originX,
        originY: originY,
        scale: scale,
        yaw: yaw,
        pitch: pitch,
        squash: squash,
        spacing: spacing,
        frame: frameIndex,
        step: step,
        outline: outline,
        shadow: shadow,
        outlineColor: outlineColor,
        shadowColor: shadowColor,
      );
      return true;
    }

    _paintCompositeQuads(
      canvas,
      pieces: pieces,
      parts: parts,
      originX: originX,
      originY: originY,
      scale: scale,
      yaw: yaw,
      squash: squash,
      spacing: spacing,
      frame: frameIndex,
      step: step,
      outline: outline,
      shadow: shadow,
      outlineColor: outlineColor,
      shadowColor: shadowColor,
    );
    return true;
  }

  /// Rasterises [renderCompositeQuads] at 1 art pixel into an offscreen tile
  /// and blits it scaled up with nearest filtering. Falls back to the direct
  /// composite quads when the platform cannot rasterise a picture
  /// synchronously.
  void _paintCompositeQuadsStepped(
    Canvas canvas, {
    required List<_QuadPiece> pieces,
    required List<SpriteStackPart> parts,
    required double originX,
    required double originY,
    required double scale,
    required double yaw,
    required double pitch,
    required double squash,
    required double spacing,
    required int frame,
    required int step,
    required bool outline,
    required bool shadow,
    required Color outlineColor,
    required Color shadowColor,
  }) {
    final bounds = _compositeBoundsFor(
      parts: parts,
      yaw: yaw,
      pitch: pitch,
      spacing: spacing,
      frame: frame,
      outline: outline,
      shadow: shadow,
    );
    const pad = 3.0;
    final tw = (bounds.size.width + pad * 2).ceil();
    final th = (bounds.size.height + pad * 2).ceil();
    if (tw <= 0 || th <= 0) return;

    final tileOriginX = (pad + bounds.ground.dx).roundToDouble();
    final tileOriginY =
        (pad + bounds.ground.dy - sliceHeight * squash / 2).roundToDouble();

    final recorder = PictureRecorder();
    final tile = Canvas(recorder);
    _paintCompositeQuads(
      tile,
      pieces: pieces,
      parts: parts,
      originX: tileOriginX,
      originY: tileOriginY,
      scale: 1,
      yaw: yaw,
      squash: squash,
      spacing: spacing,
      frame: frame,
      step: step,
      outline: outline,
      shadow: shadow,
      outlineColor: outlineColor,
      shadowColor: shadowColor,
    );
    final picture = recorder.endRecording();
    final Image tileImage;
    try {
      tileImage = picture.toImageSync(tw, th);
    } catch (_) {
      picture.dispose();
      _paintCompositeQuads(
        canvas,
        pieces: pieces,
        parts: parts,
        originX: originX,
        originY: originY,
        scale: scale,
        yaw: yaw,
        squash: squash,
        spacing: spacing,
        frame: frame,
        step: step,
        outline: outline,
        shadow: shadow,
        outlineColor: outlineColor,
        shadowColor: shadowColor,
      );
      return;
    }
    picture.dispose();

    final paint = Paint()
      ..filterQuality = FilterQuality.none
      ..isAntiAlias = false;
    canvas.drawImageRect(
      tileImage,
      Rect.fromLTWH(0, 0, tw.toDouble(), th.toDouble()),
      Rect.fromLTWH(
        originX - tileOriginX * scale,
        originY - tileOriginY * scale,
        tw * scale,
        th * scale,
      ),
      paint,
    );
    tileImage.dispose();
  }

  /// Bounds of a composite render at `scale` 1 (art units), measured from the
  /// `position` the render takes, for the stepped tile.
  SpriteStackBounds _compositeBoundsFor({
    required List<SpriteStackPart> parts,
    required double yaw,
    required double pitch,
    required double spacing,
    required int frame,
    required bool outline,
    required bool shadow,
  }) {
    final squash = squashFor(pitch);
    var box = boundsFor(
      yaw: yaw,
      pitch: pitch,
      scale: 1,
      spacing: spacing,
      outline: false,
      shadow: shadow,
      frame: frame,
    ).rectAt(Offset.zero);
    final ground = Offset(0, -sliceHeight * squash / 2);
    final ca = math.cos(yaw);
    final sa = math.sin(yaw);
    for (final part in parts) {
      final stack = part.stack;
      final partFrame =
          stack.frameCount == 1 ? 0 : part.frame.clamp(0, stack.frameCount - 1);
      final position = Offset(
        ground.dx + (part.offset.dx * ca - part.offset.dy * sa),
        ground.dy +
            (part.offset.dx * sa + part.offset.dy * ca) * squash -
            part.elevation * spacing +
            stack.sliceHeight * squash * part.scale / 2,
      );
      box = box.expandToInclude(
        stack
            .boundsFor(
              yaw: yaw + part.yaw,
              pitch: pitch,
              scale: part.scale,
              spacing: spacing,
              outline: false,
              shadow: shadow,
              frame: partFrame,
            )
            .rectAt(position),
      );
    }
    if (outline) box = box.inflate(1);
    return SpriteStackBounds(size: box.size, ground: -box.topLeft);
  }

  /// The composite quad path in the coordinates of the given [originX] and
  /// [originY] (the ground slice centre), multiplied by [scale].
  void _paintCompositeQuads(
    Canvas canvas, {
    required List<_QuadPiece> pieces,
    required List<SpriteStackPart> parts,
    required double originX,
    required double originY,
    required double scale,
    required double yaw,
    required double squash,
    required double spacing,
    required int frame,
    required int step,
    required bool outline,
    required bool shadow,
    required Color outlineColor,
    required Color shadowColor,
  }) {
    if (shadow) {
      _renderCompositeQuadShadow(
        canvas,
        originX: originX,
        originY: originY,
        yaw: yaw,
        squash: squash,
        scale: scale,
        color: shadowColor,
        frame: frame,
        parts: parts,
      );
    }

    final bodyPaint = Paint()
      ..filterQuality = FilterQuality.none
      ..isAntiAlias = false;

    if (outline) {
      final outlinePaint = Paint()
        ..filterQuality = FilterQuality.none
        ..isAntiAlias = false
        ..colorFilter = ColorFilter.mode(outlineColor, BlendMode.srcIn);
      for (final offset in _outlineOffsets) {
        for (final piece in pieces) {
          _drawQuadPiece(
            canvas,
            piece: piece,
            paint: outlinePaint,
            originX: originX,
            originY: originY,
            yaw: yaw,
            squash: squash,
            scale: scale,
            spacing: spacing,
            coverage: spacing * math.max(step.toDouble(), piece.partScale),
            shiftX: offset.dx * scale,
            shiftY: offset.dy * scale,
          );
        }
      }
    }

    for (final piece in pieces) {
      _drawQuadPiece(
        canvas,
        piece: piece,
        paint: bodyPaint,
        originX: originX,
        originY: originY,
        yaw: yaw,
        squash: squash,
        scale: scale,
        spacing: spacing,
        coverage: spacing * math.max(step.toDouble(), piece.partScale),
      );
    }
  }

  /// Draws one slice of a composite quad render with [paint].
  void _drawQuadPiece(
    Canvas canvas, {
    required _QuadPiece piece,
    required Paint paint,
    required double originX,
    required double originY,
    required double yaw,
    required double squash,
    required double scale,
    required double spacing,
    required double coverage,
    double shiftX = 0,
    double shiftY = 0,
  }) {
    final stack = piece.stack;
    final w = stack.sliceWidth.toDouble();
    final h = stack.sliceHeight.toDouble();
    double sx0 = 0;
    double sy0 = 0;
    double sx1 = w;
    double sy1 = h;
    final opaque = stack._opaqueBounds;
    if (opaque != null) {
      final at = (piece.frame * stack.sliceCount + piece.slice) * 4;
      final bx0 = opaque[at];
      final by0 = opaque[at + 1];
      final bx1 = opaque[at + 2];
      final by1 = opaque[at + 3];
      if (bx1 < bx0) return;
      sx0 = bx0.toDouble();
      sy0 = by0.toDouble();
      sx1 = bx1 + 1.0;
      sy1 = by1 + 1.0;
    }

    final covered = _coverVertical(
      u0: sx0 - w / 2,
      u1: sx1 - w / 2,
      v0: sy0 - h / 2,
      v1: sy1 - h / 2,
      yaw: yaw + piece.partYaw,
      partScale: piece.partScale,
      squash: squash,
      coverage: coverage,
    );

    canvas.save();
    if (shiftX != 0 || shiftY != 0) {
      canvas.translate(shiftX, shiftY);
    }
    canvas.translate(originX, originY);
    canvas.translate(0, -piece.z * spacing * scale);
    canvas.scale(scale, scale * squash);
    canvas.rotate(yaw);
    canvas.translate(piece.offset.dx, piece.offset.dy);
    if (piece.partScale != 1) {
      canvas.scale(piece.partScale, piece.partScale);
    }
    if (piece.partYaw != 0) {
      canvas.rotate(piece.partYaw);
    }
    canvas.drawImageRect(
      stack.image,
      Rect.fromLTWH(
        piece.slice * w + sx0,
        piece.frame * h + sy0,
        sx1 - sx0,
        sy1 - sy0,
      ),
      Rect.fromLTRB(covered.$1, covered.$3, covered.$2, covered.$4),
      paint,
    );
    canvas.restore();
  }

  /// The composite ground shadow of the quad path: every caster's footprint
  /// flattened, composited once so overlapping footprints do not darken
  /// twice — the same union the merged rasterizer paints.
  void _renderCompositeQuadShadow(
    Canvas canvas, {
    required double originX,
    required double originY,
    required double yaw,
    required double squash,
    required double scale,
    required Color color,
    required int frame,
    required List<SpriteStackPart> parts,
  }) {
    final ca = math.cos(yaw);
    final sa = math.sin(yaw);

    final casters = <({
      SpriteStack stack,
      int frame,
      Offset offset,
      double yaw,
      double scale,
    })>[
      (stack: this, frame: frame, offset: Offset.zero, yaw: 0, scale: 1),
      for (final part in parts)
        (
          stack: part.stack,
          frame: part.stack.frameCount == 1
              ? 0
              : part.frame.clamp(0, part.stack.frameCount - 1),
          offset: part.offset,
          yaw: part.yaw,
          scale: part.scale,
        ),
    ];

    // Where the union lands, for the layer's bounds.
    var minX = double.infinity;
    var minY = double.infinity;
    var maxX = double.negativeInfinity;
    var maxY = double.negativeInfinity;
    for (final caster in casters) {
      final w = caster.stack.sliceWidth.toDouble();
      final h = caster.stack.sliceHeight.toDouble();
      final cy = math.cos(caster.yaw);
      final sy = math.sin(caster.yaw);
      for (final u in <double>[-w / 2, w / 2]) {
        for (final v in <double>[-h / 2, h / 2]) {
          final lu = u * caster.scale;
          final lv = v * caster.scale;
          final pu = caster.offset.dx + lu * cy - lv * sy;
          final pv = caster.offset.dy + lu * sy + lv * cy;
          final x = originX + (pu * ca - pv * sa + 2) * scale;
          final y = originY + ((pu * sa + pv * ca) * squash + 3) * scale;
          if (x < minX) minX = x;
          if (x > maxX) maxX = x;
          if (y < minY) minY = y;
          if (y > maxY) maxY = y;
        }
      }
    }
    if (maxX < minX) return;

    // The layer carries the shadow's alpha: inside it the silhouettes are
    // opaque, so a pixel covered twice stays one shadow.
    final argb = color.toARGB32();
    final alpha = ((argb >> 24) & 0xFF) / 255.0;
    final opaque = Color(0xFF000000 | (argb & 0x00FFFFFF));
    final paint = Paint()
      ..filterQuality = FilterQuality.none
      ..isAntiAlias = false
      ..colorFilter = ColorFilter.mode(opaque, BlendMode.srcIn);

    canvas.saveLayer(
      Rect.fromLTRB(minX - 1, minY - 1, maxX + 1, maxY + 1),
      Paint()..color = Color.fromRGBO(0, 0, 0, alpha),
    );
    for (final caster in casters) {
      final stack = caster.stack;
      final w = stack.sliceWidth.toDouble();
      final h = stack.sliceHeight.toDouble();
      final footprint = stack._footprintImage(caster.frame);
      final Image source;
      final Rect src;
      if (footprint != null) {
        source = footprint;
        src = Rect.fromLTWH(0, 0, w, h);
      } else {
        source = stack.image;
        src = Rect.fromLTWH(0, caster.frame * h, w, h);
      }
      canvas.save();
      canvas.translate(originX, originY);
      canvas.translate(2 * scale, 3 * scale);
      canvas.scale(scale, scale * squash);
      canvas.rotate(yaw);
      canvas.translate(caster.offset.dx, caster.offset.dy);
      if (caster.scale != 1) {
        canvas.scale(caster.scale, caster.scale);
      }
      if (caster.yaw != 0) {
        canvas.rotate(caster.yaw);
      }
      canvas.drawImageRect(
        source,
        src,
        Rect.fromCenter(center: Offset.zero, width: w, height: h),
        paint,
      );
      canvas.restore();
    }
    canvas.restore();
  }

  /// The projected ground shadow of [renderQuads]: the frame's footprint mask
  /// (built once into an image) or, if that was not possible, the ground
  /// slice — the same fallback the `drawImageRect` path uses.
  void _renderQuadShadow(
    Canvas canvas, {
    required int frame,
    required double originX,
    required double originY,
    required double yaw,
    required double squash,
    required double scale,
    required Color color,
  }) {
    final footprint = _footprintImage(frame);
    final Image source;
    final Rect sourceRect;
    if (footprint != null) {
      source = footprint;
      sourceRect = Rect.fromLTWH(
        0,
        0,
        sliceWidth.toDouble(),
        sliceHeight.toDouble(),
      );
    } else {
      source = image;
      sourceRect = Rect.fromLTWH(
        0,
        frame * sliceHeight.toDouble(),
        sliceWidth.toDouble(),
        sliceHeight.toDouble(),
      );
    }

    final paint = Paint()
      ..filterQuality = FilterQuality.none
      ..isAntiAlias = false
      ..colorFilter = ColorFilter.mode(color, BlendMode.srcIn);
    canvas.save();
    canvas.translate(originX + 2 * scale, originY + 3 * scale);
    canvas.scale(scale, scale * squash);
    canvas.rotate(yaw);
    canvas.drawImageRect(
      source,
      sourceRect,
      Rect.fromCenter(
        center: Offset.zero,
        width: sliceWidth.toDouble(),
        height: sliceHeight.toDouble(),
      ),
      paint,
    );
    canvas.restore();
  }

  /// The footprint mask of [frame] as a white image with the mask's alpha,
  /// built on first use and kept for the stack's lifetime.
  ///
  /// Returns `null` when the stack has no pixel data ([fromImage]) or when the
  /// platform cannot rasterise a picture synchronously.
  Image? _footprintImage(int frame) {
    final masks = _footprintMasks;
    if (masks == null) return null;
    final cache = _footprintImages ??= List<Image?>.filled(frameCount, null);
    final cached = cache[frame];
    if (cached != null) return cached;

    final w = sliceWidth;
    final h = sliceHeight;
    final base = frame * w * h;
    try {
      final recorder = PictureRecorder();
      final canvas = Canvas(recorder);
      final paint = Paint()..color = const Color(0xFFFFFFFF);
      for (var y = 0; y < h; y++) {
        var x = 0;
        while (x < w) {
          if (masks[base + y * w + x] == 0) {
            x++;
            continue;
          }
          final start = x;
          while (x < w && masks[base + y * w + x] != 0) {
            x++;
          }
          canvas.drawRect(
            Rect.fromLTWH(
              start.toDouble(),
              y.toDouble(),
              (x - start).toDouble(),
              1,
            ),
            paint,
          );
        }
      }
      final picture = recorder.endRecording();
      final built = picture.toImageSync(w, h);
      picture.dispose();
      return cache[frame] = built;
    } catch (_) {
      return null;
    }
  }

  /// Projected bounds of the stack for a given camera and scale.
  ///
  /// The stack is anchored by its ground contact point, so [position] is not a
  /// corner. Feed this into culling and hit testing instead of
  /// `sliceWidth × heightFor`, which ignores both yaw and the ground shadow:
  ///
  /// ```dart
  /// final bounds = stack.boundsFor(yaw: yaw, scale: 4);
  /// final rect = bounds.rectAt(groundPosition);
  /// ```
  ///
  /// The ground shadow is included vertically (but not its 2 px sideways
  /// offset) when [shadow] is `true`, so culling never clips the drop shadow.
  /// The software rasterizer rounds the lift per slice, so allow one pixel of
  /// slack.
  ///
  /// Pass the same [anchor] (and [frame]) as [render] and the rectangle is the
  /// box the sprite is actually drawn in: the reported [SpriteStackBounds.ground]
  /// moves with the anchor, so `rectAt(position)` stays correct.
  SpriteStackBounds boundsFor({
    double yaw = 0,
    double pitch = defaultPitch,
    double scale = 1,
    double spacing = 1,
    SliceCut? cut,
    bool outline = true,
    bool shadow = true,
    double roll = 0,
    double rollPivot = 0,
    SpriteStackAnchor anchor = SpriteStackAnchor.bottomCentre,
    int frame = 0,
  }) {
    final ca = math.cos(yaw).abs();
    final sa = math.sin(yaw).abs();
    final squash = squashFor(pitch);
    final w = sliceWidth.toDouble();
    final h = sliceHeight.toDouble();

    // The 1 px outline is a 4-connected ring around the finished stack.
    final grow = outline ? 1.0 : 0.0;

    final width = (w * ca + h * sa) + grow * 2;
    final projectedSliceHeight = (w * sa + h * ca) * squash;
    final visibleSlices = cut == null || !cut.isActive
        ? sliceCount.toDouble()
        : cut.visibleSliceCount(sliceCount);
    final lift = math.max(0.0, visibleSlices - 1) * spacing;

    // Distance from the top of the bounds down to the ground point.
    final above = lift + projectedSliceHeight + grow;
    // Outline below the feet plus the projected ground shadow (+3 source px).
    final below = grow + (shadow ? 3 + projectedSliceHeight / 2 : 0.0);

    final boxW = width * scale;
    final boxH = (above + below) * scale;
    final gx = boxW / 2;
    final gy = above * scale;
    // `render` translates the drawing **by** this offset so the anchor point
    // lands on `position`. The bounds have to move with it: `rectAt` places the
    // box at `position - ground`, so a drawing that moved down by `dy` needs
    // `ground` reduced by `dy`, not increased. Adding it here shifted the box by
    // twice the offset in the opposite direction, which put the pick rectangle
    // above the art and made the base of a prop unclickable.
    final anchorShift = anchor == SpriteStackAnchor.bottomCentre
        ? Offset.zero
        : anchorOffset(
            anchor: anchor,
            yaw: yaw,
            pitch: pitch,
            scale: scale,
            frame: frame,
          );
    if (roll == 0) {
      return SpriteStackBounds(
        size: Size(boxW, boxH),
        ground: Offset(gx, gy) - anchorShift,
      );
    }

    // Rotate the box around the roll pivot and return its axis-aligned
    // envelope, plus where the ground point ends up inside it.
    final pivotY =
        gy - heightFor(pitch: pitch, spacing: spacing) * scale * rollPivot;
    final c = math.cos(roll);
    final s = math.sin(roll);
    final dx0 = -gx;
    final dx1 = boxW - gx;
    final dy0 = -pivotY;
    final dy1 = boxH - pivotY;
    final x0 = gx + dx0 * c - dy0 * s;
    final y0 = pivotY + dx0 * s + dy0 * c;
    final x1 = gx + dx1 * c - dy0 * s;
    final y1 = pivotY + dx1 * s + dy0 * c;
    final x2 = gx + dx1 * c - dy1 * s;
    final y2 = pivotY + dx1 * s + dy1 * c;
    final x3 = gx + dx0 * c - dy1 * s;
    final y3 = pivotY + dx0 * s + dy1 * c;
    final minX = math.min(math.min(x0, x1), math.min(x2, x3));
    final minY = math.min(math.min(y0, y1), math.min(y2, y3));
    final maxX = math.max(math.max(x0, x1), math.max(x2, x3));
    final maxY = math.max(math.max(y0, y1), math.max(y2, y3));
    final anchorDx = -(gy - pivotY) * s;
    final anchorDy = (gy - pivotY) * c;
    return SpriteStackBounds(
      size: Size(maxX - minX, maxY - minY),
      ground:
          Offset(gx + anchorDx - minX, pivotY + anchorDy - minY) - anchorShift,
    );
  }

  /// Renders this stack once into a [BakedSpriteStack].
  ///
  /// Replaying the result costs a single `drawPicture`, which makes this the
  /// cheap path for scenery drawn every frame. See also [SpriteStackTurntable]
  /// for a lazily baked set of yaw angles.
  BakedSpriteStack bake({
    double yaw = 0,
    double pitch = defaultPitch,
    double scale = 1,
    double spacing = 1,
    int frame = 0,
    StackMotion? motion,
    double time = 0,
    SliceCut? cut,
    bool outline = true,
    bool shadow = true,
    bool pixelSnap = true,
    Color outlineColor = const Color(0xFF181C24),
    Color shadowColor = const Color(0x55000000),
    double roll = 0,
    double rollPivot = 0,
    int sliceStep = 1,
    SpriteStackAnchor anchor = SpriteStackAnchor.bottomCentre,
  }) {
    final frameIndex = frameCount == 1 ? 0 : frame.clamp(0, frameCount - 1);
    final recorder = PictureRecorder();
    final canvas = Canvas(recorder);
    render(
      canvas,
      position: Offset.zero,
      yaw: yaw,
      pitch: pitch,
      scale: scale,
      spacing: spacing,
      frame: frameIndex,
      motion: motion,
      time: time,
      cut: cut,
      outline: outline,
      shadow: shadow,
      pixelSnap: pixelSnap,
      outlineColor: outlineColor,
      shadowColor: shadowColor,
      roll: roll,
      rollPivot: rollPivot,
      sliceStep: sliceStep,
      anchor: anchor,
    );
    return BakedSpriteStack.fromPicture(
      recorder.endRecording(),
      boundsFor(
        yaw: yaw,
        pitch: pitch,
        scale: scale,
        spacing: spacing,
        cut: cut,
        outline: outline,
        shadow: shadow,
        roll: roll,
        rollPivot: rollPivot,
        anchor: anchor,
        frame: frameIndex,
      ),
      yaw,
      frame: frameIndex,
    );
  }

  // ---------------------------------------------------------------------
  // Palette swap
  // ---------------------------------------------------------------------

  /// Returns a new stack with exact ARGB colour substitutions applied.
  ///
  /// Keys and values are `0xAARRGGBB`, the same encoding as `Color.value`.
  /// This is the **marker-colour** workflow: paint the swappable areas of the
  /// art in reserved colours, then map those keys to a paint job, a team colour,
  /// a damage state or a season — no re-export and no extra atlas.
  ///
  /// Only RGB is replaced: each pixel keeps its own alpha, and fully
  /// transparent pixels are skipped. Colours that are not keys in [colors] are
  /// left byte-identical, so shadows, outlines and glass stay untouched.
  ///
  /// Returns a **new** [SpriteStack] that owns its image; the source is not
  /// modified and remains the caller's to dispose. The cost is one RGBA pass
  /// plus one image decode, so do it at load time or when the variant changes —
  /// never per frame. Bake the result with `bake` / `bakeImage` if it is drawn
  /// every frame. See also [withHueShift] for art that has no marker colours.
  Future<SpriteStack> withPalette(Map<int, int> colors) async {
    final pixels = Uint8List.fromList(await _rgbaPixels());
    for (var i = 0; i < pixels.length; i += 4) {
      final alpha = pixels[i + 3];
      if (alpha == 0) continue;

      final key = (alpha << 24) |
          (pixels[i] << 16) |
          (pixels[i + 1] << 8) |
          pixels[i + 2];
      final replacement = colors[key];
      if (replacement == null) continue;

      pixels[i] = (replacement >> 16) & 0xFF;
      pixels[i + 1] = (replacement >> 8) & 0xFF;
      pixels[i + 2] = replacement & 0xFF;
    }
    return _withPixels(pixels);
  }

  /// Returns a new stack with the hues inside a window rotated.
  ///
  /// Unlike [withPalette], this needs no marker colours: every pixel whose hue
  /// is within [window] degrees of [fromHue] has its hue shifted by the same
  /// amount, so the result is [toHue]. Each pixel keeps its **saturation and
  /// brightness**, which is what preserves highlights, shadows and panel lines
  /// in the new colour instead of flattening the prop into a sticker.
  ///
  /// Pixels below [minSaturation] (greys, white, black, glass) are left alone,
  /// as are pixels darker than [minValue]. Because the whole window rotates,
  /// neighbouring shades stay neighbouring shades.
  ///
  /// Returns a **new** [SpriteStack]; the source is untouched and remains the
  /// caller's to dispose. Same cost profile as [withPalette]: do it once per
  /// variant, not per frame.
  Future<SpriteStack> withHueShift({
    required double fromHue,
    required double toHue,
    double window = 34,
    double minSaturation = 0.35,
    double minValue = 0.08,
  }) async {
    final pixels = Uint8List.fromList(await _rgbaPixels());
    for (var i = 0; i < pixels.length; i += 4) {
      if (pixels[i + 3] == 0) continue;

      final hsv = _rgbToHsv(
        pixels[i] / 255.0,
        pixels[i + 1] / 255.0,
        pixels[i + 2] / 255.0,
      );
      if (hsv.saturation < minSaturation || hsv.value < minValue) continue;

      final offset = _shortestHueDelta(hsv.hue, fromHue);
      if (offset.abs() > window) continue;

      final rgb = _hsvToRgb(
        (toHue + offset + 360) % 360,
        hsv.saturation,
        hsv.value,
      );
      pixels[i] = rgb.$1;
      pixels[i + 1] = rgb.$2;
      pixels[i + 2] = rgb.$3;
    }
    return _withPixels(pixels);
  }

  /// Raw RGBA of the whole atlas, reading it back from the image if needed.
  Future<Uint8List> _rgbaPixels() async {
    final cached = _pixels;
    if (cached != null) return cached;

    final data = await image.toByteData(format: ImageByteFormat.rawRgba);
    if (data == null) {
      throw StateError('Could not read the pixels of this stack');
    }
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }

  /// Builds a stack from modified RGBA, rebuilding the masks the rasterizer
  /// needs so the result is a first-class stack, not a `fromImage` fallback.
  Future<SpriteStack> _withPixels(Uint8List pixels) async {
    final width = image.width;
    final height = image.height;
    final newImage = await _decodeRgba(pixels, width, height);
    final masks = _buildFootprintMasks(
      pixels,
      sliceCount: sliceCount,
      sliceWidth: sliceWidth,
      sliceHeight: sliceHeight,
      frameCount: frameCount,
    );
    return SpriteStack._(newImage, sliceCount, frameCount, pixels, masks);
  }

  // ---------------------------------------------------------------------
  // Software rasterizer (matches viewer.html): 1x art-pixel buffer, nearest
  // inverse sampling, one outline pass, then integer scale-up.
  // ---------------------------------------------------------------------

  /// Tight opaque rectangle of each slice, as `[minX, minY, maxX, maxY]`
  /// quadruples indexed by `frame * sliceCount + slice`.
  ///
  /// The rasterizer rotates and squashes a whole slice rectangle, but a
  /// cross-section is mostly transparent around the art. Projecting this
  /// sub-rectangle gives the destination area that can actually receive a
  /// pixel, so the inner loop skips the empty margin instead of sampling it.
  ///
  /// Built on first use from [pixels]; `maxX < minX` marks an empty slice.
  Int32List? get _opaqueBounds {
    final cached = _opaqueBoundsCache;
    if (cached != null) return cached;
    final pixels = _pixels;
    if (pixels == null) return null;

    final w = sliceWidth;
    final h = sliceHeight;
    final stripWidth = sliceCount * w;
    final bounds = Int32List(frameCount * sliceCount * 4);
    for (var frame = 0; frame < frameCount; frame++) {
      for (var slice = 0; slice < sliceCount; slice++) {
        var minX = w;
        var minY = h;
        var maxX = -1;
        var maxY = -1;
        for (var y = 0; y < h; y++) {
          final row = (frame * h + y) * stripWidth + slice * w;
          for (var x = 0; x < w; x++) {
            if (pixels[(row + x) * 4 + 3] == 0) continue;
            if (x < minX) minX = x;
            if (x > maxX) maxX = x;
            if (y < minY) minY = y;
            if (y > maxY) maxY = y;
          }
        }
        final at = (frame * sliceCount + slice) * 4;
        bounds[at] = minX;
        bounds[at + 1] = minY;
        bounds[at + 2] = maxX;
        bounds[at + 3] = maxY;
      }
    }
    return _opaqueBoundsCache = bounds;
  }

  Int32List? _opaqueBoundsCache;

  Uint32List? _argbPixelsCache;

  /// Packed `0xAARRGGBB` pixels (with `alpha == 0` normalized to `0`), built
  /// lazily from [_pixels] so the software rasterizer can read and write one
  /// 32-bit word per pixel instead of four bytes.
  Uint32List? get _argbPixels {
    final cached = _argbPixelsCache;
    if (cached != null) return cached;
    final pixels = _pixels;
    if (pixels == null) return null;
    final count = pixels.length >> 2;
    final argb = Uint32List(count);
    for (var i = 0, p = 0; i < count; i++, p += 4) {
      final a = pixels[p + 3];
      if (a == 0) continue;
      argb[i] =
          (a << 24) | (pixels[p] << 16) | (pixels[p + 1] << 8) | pixels[p + 2];
    }
    return _argbPixelsCache = argb;
  }

  void _renderSoftware(
    Canvas canvas, {
    required Offset position,
    required double yaw,
    required double squash,
    required double scale,
    required double spacing,
    required int frame,
    required StackMotion? motion,
    required double time,
    required SliceCut? cut,
    required bool outline,
    required bool shadow,
    required bool pixelSnap,
    required Color outlineColor,
    required Color shadowColor,
    required int sliceStep,
  }) {
    final argbPixels = _argbPixels!;
    final w = sliceWidth;
    final h = sliceHeight;
    final n = sliceCount;
    final rowOffset = frame * h;
    final step = sliceStep < 1 ? 1 : sliceStep;

    final ca = math.cos(yaw);
    final sa = math.sin(yaw);

    final diag = math.sqrt((w * w + h * h).toDouble()).ceil() + 6;
    final liftMax = ((n - 1) * spacing).ceil();
    final shadowPad = shadow ? (n * 1.4).ceil() : 0;
    final cw = diag + 16 + shadowPad * 2;
    final ch =
        (diag * squash).ceil() + liftMax + 20 + (shadowPad * squash).ceil();
    final cx = cw >> 1;
    final baseY = ch -
        ((diag * squash) / 2).ceil() -
        8 -
        (shadowPad * squash * 0.45).ceil();

    final pixelCount = cw * ch;
    final scratch = _acquireScratch();
    try {
      scratch.ensureRaster(pixelCount, clearAlpha: outline);
      final out = scratch.out;
      final alpha = scratch.alpha;

      // Bounds of everything actually written into the buffer. The draw and
      // outline passes only need to visit this region; the rest is padding.
      var bodyMinX = cw;
      var bodyMinY = ch;
      var bodyMaxX = -1;
      var bodyMaxY = -1;
      var shadowMinX = cw;
      var shadowMinY = ch;
      var shadowMaxX = -1;
      var shadowMaxY = -1;

      // 1. Projected ground shadow: the union footprint rendered like one slice,
      // offset +2,+3 art px from the ground slice centre.
      if (shadow && _footprintMasks != null) {
        final shadowArgb = shadowColor.toARGB32();
        final box = _rasterFootprint(
          out,
          cw,
          ch,
          cx + 2,
          baseY + 3,
          ca,
          sa,
          squash,
          frame,
          rowOffset,
          shadowArgb,
        );
        if (box.$3 >= box.$1) {
          shadowMinX = box.$1;
          shadowMinY = box.$2;
          shadowMaxX = box.$3;
          shadowMaxY = box.$4;
        }
      }

      // 2. Body slices, bottom to top, overwriting.
      final invSquash = 1 / math.max(squash, 0.1);
      final halfW = (w * ca.abs() + h * sa.abs()) / 2;
      final halfH = (w * sa.abs() + h * ca.abs()) / 2 * squash;
      final stripWidth = n * w;
      final opaque = _opaqueBounds;
      for (var z = 0; z < n; z++) {
        if (step > 1 && z % step != 0 && z != n - 1) continue;
        final visibility = cut?.visibilityAt(z) ?? 1.0;
        if (visibility <= 0) continue;
        final zBase = z * w;
        final lift = (z * spacing).round();
        final shift = motion?.offsetAt(z, n, time) ?? Offset.zero;
        final sliceCx = cx + shift.dx.round();
        final yCenter = baseY - lift + shift.dy.round();

        final int xMin;
        final int xMax;
        final int yMin;
        final int yMax;
        if (opaque == null) {
          xMin = math.max(0, (sliceCx - halfW).floor() - 1);
          xMax = math.min(cw - 1, (sliceCx + halfW).ceil() + 1);
          yMin = math.max(0, (yCenter - halfH).floor() - 1);
          yMax = math.min(ch - 1, (yCenter + halfH).ceil() + 1);
        } else {
          final at = (frame * n + z) * 4;
          final bx0 = opaque[at];
          final by0 = opaque[at + 1];
          final bx1 = opaque[at + 2];
          final by1 = opaque[at + 3];
          if (bx1 < bx0) continue; // fully transparent slice

          final u0 = bx0 - w * 0.5;
          final u1 = bx1 + 1 - w * 0.5;
          final v0 = by0 - h * 0.5;
          final v1 = by1 + 1 - h * 0.5;
          final p0x = sliceCx + u0 * ca - v0 * sa;
          final p1x = sliceCx + u1 * ca - v0 * sa;
          final p2x = sliceCx + u1 * ca - v1 * sa;
          final p3x = sliceCx + u0 * ca - v1 * sa;
          final p0y = yCenter + (u0 * sa + v0 * ca) * squash;
          final p1y = yCenter + (u1 * sa + v0 * ca) * squash;
          final p2y = yCenter + (u1 * sa + v1 * ca) * squash;
          final p3y = yCenter + (u0 * sa + v1 * ca) * squash;
          xMin = math.max(
              0, math.min(math.min(p0x, p1x), math.min(p2x, p3x)).floor() - 1);
          xMax = math.min(cw - 1,
              math.max(math.max(p0x, p1x), math.max(p2x, p3x)).ceil() + 1);
          yMin = math.max(
              0, math.min(math.min(p0y, p1y), math.min(p2y, p3y)).floor() - 1);
          yMax = math.min(ch - 1,
              math.max(math.max(p0y, p1y), math.max(p2y, p3y)).ceil() + 1);
        }

        for (var y = yMin; y <= yMax; y++) {
          final dy = (y - yCenter) * invSquash;
          var sx = (xMin - sliceCx) * ca + dy * sa + w * 0.5;
          var sy = -(xMin - sliceCx) * sa + dy * ca + h * 0.5;
          var idx = y * cw + xMin;
          for (var x = xMin; x <= xMax; x++, idx++, sx += ca, sy -= sa) {
            if (sx < 0 || sy < 0) continue;
            final ix = sx.toInt();
            final iy = sy.toInt();
            if (ix >= w || iy >= h) continue;
            final pixel =
                argbPixels[(rowOffset + iy) * stripWidth + zBase + ix];
            if (pixel == 0) continue;
            if (visibility < 1 && !bayerAllows(x, y, visibility)) continue;
            out[idx] = pixel;
            if (outline) alpha[idx] = 1;
            if (x < bodyMinX) bodyMinX = x;
            if (x > bodyMaxX) bodyMaxX = x;
            if (y < bodyMinY) bodyMinY = y;
            if (y > bodyMaxY) bodyMaxY = y;
          }
        }
      }

      // 3. Crisp 1 px outer outline (4-connected ring outside the body).
      if (outline && bodyMaxX >= bodyMinX) {
        final outlineArgb = outlineColor.toARGB32();
        final ox0 = math.max(1, bodyMinX - 1);
        final ox1 = math.min(cw - 2, bodyMaxX + 1);
        final oy0 = math.max(1, bodyMinY - 1);
        final oy1 = math.min(ch - 2, bodyMaxY + 1);
        for (var y = oy0; y <= oy1; y++) {
          var idx = y * cw + ox0;
          for (var x = ox0; x <= ox1; x++, idx++) {
            if (alpha[idx] != 0) continue;
            if (alpha[idx - 1] != 0 ||
                alpha[idx + 1] != 0 ||
                alpha[idx - cw] != 0 ||
                alpha[idx + cw] != 0) {
              out[idx] = outlineArgb;
            }
          }
        }
      }

      final rawAnchorY = position.dy - h * squash * scale / 2;
      final anchorX = pixelSnap ? position.dx.roundToDouble() : position.dx;
      final anchorY = pixelSnap ? rawAnchorY.roundToDouble() : rawAnchorY;

      final drawMinX = math.min(bodyMinX, shadowMinX);
      final drawMinY = math.min(bodyMinY, shadowMinY);
      final drawMaxX = math.max(bodyMaxX, shadowMaxX);
      final drawMaxY = math.max(bodyMaxY, shadowMaxY);
      if (drawMaxX < drawMinX || drawMaxY < drawMinY) return;
      _drawBuffer(
        canvas,
        scratch,
        out,
        cw,
        cx,
        baseY,
        x0: math.max(0, drawMinX - 1),
        y0: math.max(0, drawMinY - 1),
        x1: math.min(cw - 1, drawMaxX + 1),
        y1: math.min(ch - 1, drawMaxY + 1),
        anchorX: anchorX,
        anchorY: anchorY,
        scale: scale,
      );
    } finally {
      scratch.inUse = false;
    }
  }

  // ---------------------------------------------------------------------
  // Composite render: this stack plus parts, drawn as one strip
  // ---------------------------------------------------------------------

  /// Draws this stack together with [parts] as if they were a single strip.
  ///
  /// Every slice of every part is placed in this stack's art space — offset,
  /// lifted by its `elevation`, turned by the parent's [yaw] plus its own,
  /// scaled by [scale] times its own — and the whole set goes into **one** 1x
  /// buffer, bottom slice first, with one outline pass and one shadow. Because
  /// the parts share the buffer, the z order and the ink pass, the result
  /// occludes exactly like one strip would: a tall part on the far side still
  /// shows above the parent's lower slices instead of vanishing behind the
  /// whole parent, and the outline runs around the union of all of them.
  ///
  /// This is the engine behind `SpriteStackGroup`. It returns `false` — and
  /// draws nothing — when this stack or any part has no raw pixels (a stack
  /// built with [SpriteStack.fromImage] cannot be read back); the caller then
  /// has to draw the stacks one at a time.
  ///
  /// [SliceCut], [StackMotion] and [sliceStep] apply to this stack's slices
  /// only: a part is always drawn whole.
  bool renderComposite(
    Canvas canvas, {
    required Offset position,
    required List<SpriteStackPart> parts,
    double yaw = 0,
    double pitch = defaultPitch,
    double scale = 1,
    double spacing = 1,
    int frame = 0,
    StackMotion? motion,
    double time = 0,
    SliceCut? cut,
    bool outline = true,
    bool shadow = true,
    bool pixelSnap = true,
    Color outlineColor = const Color(0xFF181C24),
    Color shadowColor = const Color(0x55000000),
    int sliceStep = 1,
  }) {
    if (_pixels == null) return false;
    for (final part in parts) {
      if (part.stack._pixels == null) return false;
    }

    final squash = math.max(squashFor(pitch), 0.1);
    final ca = math.cos(yaw);
    final sa = math.sin(yaw);
    final frameIndex = frameCount == 1 ? 0 : frame.clamp(0, frameCount - 1);
    final step = sliceStep < 1 ? 1 : sliceStep;

    // Every slice of the group, in the order a single strip would draw them.
    // `order` breaks ties so a part at the same height as one of this stack's
    // slices never jumps over it.
    final pieces = <_CompositePiece>[];
    var order = 0;
    final parentDp = ca;
    final parentDq = -sa;
    final parentRowDp = sa / squash;
    final parentRowDq = ca / squash;
    for (var z = 0; z < sliceCount; z++) {
      if (step > 1 && z % step != 0 && z != sliceCount - 1) continue;
      final visibility = cut?.visibilityAt(z) ?? 1.0;
      if (visibility <= 0) continue;
      pieces.add(_CompositePiece(
        stack: this,
        slice: z,
        frame: frameIndex,
        offset: motion?.offsetAt(z, sliceCount, time) ?? Offset.zero,
        scale: 1,
        z: z.toDouble(),
        order: order++,
        cy: 1,
        sy: 0,
        cc: 1,
        ss: 0,
        dp: parentDp,
        dq: parentDq,
        rowDp: parentRowDp,
        rowDq: parentRowDq,
        visibility: visibility,
      ));
    }
    for (final part in parts) {
      final stack = part.stack;
      final partFrame =
          stack.frameCount == 1 ? 0 : part.frame.clamp(0, stack.frameCount - 1);
      final cy = math.cos(part.yaw);
      final sy = math.sin(part.yaw);
      final cc = cy.abs();
      final ss = sy.abs();
      final screenYaw = yaw + part.yaw;
      final cs = math.cos(screenYaw);
      final sn = math.sin(screenYaw);
      final squashScale = squash * part.scale;
      final dp = cs / part.scale;
      final dq = -sn / part.scale;
      final rowDp = sn / squashScale;
      final rowDq = cs / squashScale;
      for (var k = 0; k < stack.sliceCount; k++) {
        pieces.add(_CompositePiece(
          stack: stack,
          slice: k,
          frame: partFrame,
          offset: part.offset,
          scale: part.scale,
          z: part.elevation + k * part.scale,
          order: order++,
          cy: cy,
          sy: sy,
          cc: cc,
          ss: ss,
          dp: dp,
          dq: dq,
          rowDp: rowDp,
          rowDq: rowDq,
        ));
      }
    }
    if (pieces.isEmpty) return true;
    pieces.sort((a, b) {
      final byHeight = a.z.compareTo(b.z);
      return byHeight != 0 ? byHeight : a.order.compareTo(b.order);
    });

    // Projected box of everything, in art pixels around the ground point.
    var minX = double.infinity;
    var maxX = double.negativeInfinity;
    var minY = double.infinity;
    var maxY = double.negativeInfinity;
    for (final piece in pieces) {
      final w = piece.stack.sliceWidth.toDouble();
      final h = piece.stack.sliceHeight.toDouble();
      final halfU = piece.scale * (piece.cc * w / 2 + piece.ss * h / 2);
      final halfV = piece.scale * (piece.ss * w / 2 + piece.cc * h / 2);
      final xMid = piece.offset.dx * ca - piece.offset.dy * sa;
      final xHalf = halfU * ca.abs() + halfV * sa.abs();
      final yMid = (piece.offset.dx * sa + piece.offset.dy * ca) * squash -
          piece.z * spacing;
      final yHalf = (halfU * sa.abs() + halfV * ca.abs()) * squash;
      minX = math.min(minX, xMid - xHalf);
      maxX = math.max(maxX, xMid + xHalf);
      minY = math.min(minY, yMid - yHalf);
      maxY = math.max(maxY, yMid + yHalf);
    }

    // One pixel of outline ring all round, plus the shadow's +2/+3 offset.
    final ix0 = minX.floor() - 1;
    final iy0 = minY.floor() - 1;
    final ix1 = maxX.ceil() + 1 + (shadow ? 3 : 0);
    final iy1 = maxY.ceil() + 1 + (shadow ? 4 : 0);
    final cw = ix1 - ix0;
    final ch = iy1 - iy0;
    if (cw <= 0 || ch <= 0) return true;

    final scratch = _acquireScratch();
    try {
      scratch.ensureRaster(cw * ch, clearAlpha: outline);
      final out = scratch.out;
      final alpha = scratch.alpha;
      final frameState = _CompositeFrame(
        out: out,
        alpha: alpha,
        cw: cw,
        ch: ch,
        ix0: ix0,
        iy0: iy0,
        ca: ca,
        sa: sa,
        squash: squash,
        spacing: spacing,
        yaw: yaw,
        trackAlpha: outline,
      );

      // 1. The shadow: the projected footprint of every caster, as one union.
      var shadowMinX = cw;
      var shadowMinY = ch;
      var shadowMaxX = -1;
      var shadowMaxY = -1;
      if (shadow) {
        final argb = shadowColor.toARGB32();
        final casters = <_CompositeCaster>[
          (stack: this, part: null),
          for (final part in parts) (stack: part.stack, part: part),
        ];
        for (final caster in casters) {
          final part = caster.part;
          final frameOfCaster = part == null
              ? frameIndex
              : (caster.stack.frameCount == 1
                  ? 0
                  : part.frame.clamp(0, caster.stack.frameCount - 1));
          final box = _rasterCompositeMask(
            frameState,
            caster.stack,
            frameOfCaster,
            part?.offset ?? Offset.zero,
            part?.yaw ?? 0.0,
            part?.scale ?? 1.0,
            argb,
          );
          if (box.$3 >= box.$1) {
            shadowMinX = math.min(shadowMinX, box.$1);
            shadowMinY = math.min(shadowMinY, box.$2);
            shadowMaxX = math.max(shadowMaxX, box.$3);
            shadowMaxY = math.max(shadowMaxY, box.$4);
          }
        }
      }

      // 2. The body: every slice of every stack, bottom to top.
      var bodyMinX = cw;
      var bodyMinY = ch;
      var bodyMaxX = -1;
      var bodyMaxY = -1;
      for (final piece in pieces) {
        final box = _rasterCompositeSlice(frameState, piece);
        if (box.$3 >= box.$1) {
          bodyMinX = math.min(bodyMinX, box.$1);
          bodyMinY = math.min(bodyMinY, box.$2);
          bodyMaxX = math.max(bodyMaxX, box.$3);
          bodyMaxY = math.max(bodyMaxY, box.$4);
        }
      }

      // 3. One crisp 1 px outline around the union of the group.
      if (outline && bodyMaxX >= bodyMinX) {
        final outlineArgb = outlineColor.toARGB32();
        final ox0 = math.max(1, bodyMinX - 1);
        final ox1 = math.min(cw - 2, bodyMaxX + 1);
        final oy0 = math.max(1, bodyMinY - 1);
        final oy1 = math.min(ch - 2, bodyMaxY + 1);
        for (var y = oy0; y <= oy1; y++) {
          var idx = y * cw + ox0;
          for (var x = ox0; x <= ox1; x++, idx++) {
            if (alpha[idx] != 0) continue;
            if (alpha[idx - 1] != 0 ||
                alpha[idx + 1] != 0 ||
                alpha[idx - cw] != 0 ||
                alpha[idx + cw] != 0) {
              out[idx] = outlineArgb;
            }
          }
        }
      }

      final drawMinX = math.min(bodyMinX, shadowMinX);
      final drawMinY = math.min(bodyMinY, shadowMinY);
      final drawMaxX = math.max(bodyMaxX, shadowMaxX);
      final drawMaxY = math.max(bodyMaxY, shadowMaxY);
      if (drawMaxX < drawMinX || drawMaxY < drawMinY) return true;

      final rawAnchorY = position.dy - sliceHeight * squash * scale / 2;
      final anchorX = pixelSnap ? position.dx.roundToDouble() : position.dx;
      final anchorY = pixelSnap ? rawAnchorY.roundToDouble() : rawAnchorY;
      _drawBuffer(
        canvas,
        scratch,
        out,
        cw,
        -ix0,
        -iy0,
        x0: math.max(0, drawMinX - 1),
        y0: math.max(0, drawMinY - 1),
        x1: math.min(cw - 1, drawMaxX + 1),
        y1: math.min(ch - 1, drawMaxY + 1),
        anchorX: anchorX,
        anchorY: anchorY,
        scale: scale,
      );
      return true;
    } finally {
      scratch.inUse = false;
    }
  }

  /// Rasterises one placed slice into the composite buffer.
  ///
  /// Finds the part pixel behind each buffer pixel with the same inverse
  /// mapping the single-stack path uses, only with the part's own turn and
  /// scale folded in: a step of one buffer column moves `cos(θ+ψ)/s` columns
  /// in the part's slice and `-sin(θ+ψ)/s` rows, so the inner loop is still
  /// four additions per pixel.
  ///
  /// Returns the box it touched as `(minX, minY, maxX, maxY)`, with
  /// `maxX < minX` when it drew nothing.
  (int, int, int, int) _rasterCompositeSlice(
    _CompositeFrame frameState,
    _CompositePiece piece,
  ) {
    final stack = piece.stack;
    final argbPixels = stack._argbPixels!;
    final w = stack.sliceWidth;
    final h = stack.sliceHeight;
    final stripWidth = stack.sliceCount * w;
    final rowOffset = piece.frame * h;
    final cw = frameState.cw;
    final ch = frameState.ch;
    final ca = frameState.ca;
    final sa = frameState.sa;
    final squash = frameState.squash;

    final int bx0;
    final int bx1;
    final int by0;
    final int by1;
    final opaque = stack._opaqueBounds;
    if (opaque == null) {
      final halfU = piece.scale * (piece.cc * w / 2 + piece.ss * h / 2);
      final halfV = piece.scale * (piece.ss * w / 2 + piece.cc * h / 2);
      final xMid = piece.offset.dx * ca - piece.offset.dy * sa;
      final xHalf = halfU * ca.abs() + halfV * sa.abs();
      final yMid = (piece.offset.dx * sa + piece.offset.dy * ca) * squash -
          piece.z * frameState.spacing;
      final yHalf = (halfU * sa.abs() + halfV * ca.abs()) * squash;
      bx0 = math.max(0, (xMid - xHalf).floor() - frameState.ix0 - 1);
      bx1 = math.min(cw - 1, (xMid + xHalf).ceil() - frameState.ix0 + 1);
      by0 = math.max(0, (yMid - yHalf).floor() - frameState.iy0 - 1);
      by1 = math.min(ch - 1, (yMid + yHalf).ceil() - frameState.iy0 + 1);
    } else {
      final at = (piece.frame * stack.sliceCount + piece.slice) * 4;
      final obx0 = opaque[at];
      final oby0 = opaque[at + 1];
      final obx1 = opaque[at + 2];
      final oby1 = opaque[at + 3];
      if (obx1 < obx0) return (1, 1, 0, 0);

      final u0 = (obx0 - w * 0.5) * piece.scale;
      final u1 = (obx1 + 1 - w * 0.5) * piece.scale;
      final v0 = (oby0 - h * 0.5) * piece.scale;
      final v1 = (oby1 + 1 - h * 0.5) * piece.scale;
      final cy = piece.cy;
      final sy = piece.sy;
      final ox = piece.offset.dx;
      final oy = piece.offset.dy;
      final pu0 = ox + u0 * cy - v0 * sy;
      final pv0 = oy + u0 * sy + v0 * cy;
      final pu1 = ox + u1 * cy - v0 * sy;
      final pv1 = oy + u1 * sy + v0 * cy;
      final pu2 = ox + u1 * cy - v1 * sy;
      final pv2 = oy + u1 * sy + v1 * cy;
      final pu3 = ox + u0 * cy - v1 * sy;
      final pv3 = oy + u0 * sy + v1 * cy;
      final zLift = piece.z * frameState.spacing;
      final p0x = pu0 * ca - pv0 * sa;
      final p1x = pu1 * ca - pv1 * sa;
      final p2x = pu2 * ca - pv2 * sa;
      final p3x = pu3 * ca - pv3 * sa;
      final p0y = (pu0 * sa + pv0 * ca) * squash - zLift;
      final p1y = (pu1 * sa + pv1 * ca) * squash - zLift;
      final p2y = (pu2 * sa + pv2 * ca) * squash - zLift;
      final p3y = (pu3 * sa + pv3 * ca) * squash - zLift;
      bx0 = math.max(
          0,
          math.min(math.min(p0x, p1x), math.min(p2x, p3x)).floor() -
              frameState.ix0 -
              1);
      bx1 = math.min(
          cw - 1,
          math.max(math.max(p0x, p1x), math.max(p2x, p3x)).ceil() -
              frameState.ix0 +
              1);
      by0 = math.max(
          0,
          math.min(math.min(p0y, p1y), math.min(p2y, p3y)).floor() -
              frameState.iy0 -
              1);
      by1 = math.min(
          ch - 1,
          math.max(math.max(p0y, p1y), math.max(p2y, p3y)).ceil() -
              frameState.iy0 +
              1);
    }
    if (bx1 < bx0 || by1 < by0) return (1, 1, 0, 0);

    final dp = piece.dp;
    final dq = piece.dq;
    final rowDp = piece.rowDp;
    final rowDq = piece.rowDq;

    // Buffer pixel (bx0, by0) sits at art pixel (ix0 + bx0, iy0 + by0).
    final x0 = (frameState.ix0 + bx0).toDouble();
    final y0 = (frameState.iy0 + by0).toDouble();
    final rise = (y0 + piece.z * frameState.spacing) / squash;
    final u = x0 * ca + rise * sa;
    final v = -x0 * sa + rise * ca;
    final du = u - piece.offset.dx;
    final dv = v - piece.offset.dy;
    final cy = piece.cy;
    final sy = piece.sy;
    var pRow = (du * cy + dv * sy) / piece.scale + w * 0.5;
    var qRow = (-du * sy + dv * cy) / piece.scale + h * 0.5;

    final out = frameState.out;
    final alpha = frameState.alpha;
    final trackAlpha = frameState.trackAlpha;
    final slot = piece.slice * w;
    var minX = cw;
    var minY = ch;
    var maxX = -1;
    var maxY = -1;
    for (var by = by0; by <= by1; by++, pRow += rowDp, qRow += rowDq) {
      var p = pRow;
      var q = qRow;
      var idx = by * cw + bx0;
      for (var bx = bx0; bx <= bx1; bx++, idx++, p += dp, q += dq) {
        if (p < 0 || q < 0) continue;
        final ip = p.toInt();
        final iq = q.toInt();
        if (ip >= w || iq >= h) continue;
        final pixel = argbPixels[(rowOffset + iq) * stripWidth + slot + ip];
        if (pixel == 0) continue;
        if (piece.visibility < 1 && !bayerAllows(bx, by, piece.visibility)) {
          continue;
        }
        out[idx] = pixel;
        if (trackAlpha) alpha[idx] = 1;
        if (bx < minX) minX = bx;
        if (bx > maxX) maxX = bx;
        if (by < minY) minY = by;
        if (by > maxY) maxY = by;
      }
    }
    return (minX, minY, maxX, maxY);
  }

  /// Rasterises the projected footprint of one caster into the shadow layer.
  ///
  /// Same placement as [_rasterCompositeSlice] at height zero, shifted by the
  /// `+2, +3` art pixels the single-stack shadow uses, writing [argb] flat.
  (int, int, int, int) _rasterCompositeMask(
    _CompositeFrame frameState,
    SpriteStack stack,
    int frameIndex,
    Offset offset,
    double partYaw,
    double partScale,
    int argb,
  ) {
    final mask = stack._footprintMasks;
    if (mask == null) return (1, 1, 0, 0);
    final w = stack.sliceWidth;
    final h = stack.sliceHeight;
    final rowOffset = frameIndex * h;
    final cw = frameState.cw;
    final ch = frameState.ch;
    final ca = frameState.ca;
    final sa = frameState.sa;
    final squash = frameState.squash;

    final cy = math.cos(partYaw);
    final sy = math.sin(partYaw);
    final cc = cy.abs();
    final ss = sy.abs();
    final halfU = partScale * (cc * w / 2 + ss * h / 2);
    final halfV = partScale * (ss * w / 2 + cc * h / 2);
    final xMid = offset.dx * ca - offset.dy * sa + 2;
    final xHalf = halfU * ca.abs() + halfV * sa.abs();
    final yMid = (offset.dx * sa + offset.dy * ca) * squash + 3;
    final yHalf = (halfU * sa.abs() + halfV * ca.abs()) * squash;
    final bx0 = math.max(0, (xMid - xHalf).floor() - frameState.ix0 - 1);
    final bx1 = math.min(cw - 1, (xMid + xHalf).ceil() - frameState.ix0 + 1);
    final by0 = math.max(0, (yMid - yHalf).floor() - frameState.iy0 - 1);
    final by1 = math.min(ch - 1, (yMid + yHalf).ceil() - frameState.iy0 + 1);
    if (bx1 < bx0 || by1 < by0) return (1, 1, 0, 0);

    final screenYaw = frameState.yaw + partYaw;
    final cs = math.cos(screenYaw);
    final sn = math.sin(screenYaw);
    final dp = cs / partScale;
    final dq = -sn / partScale;
    final rowDp = sn / (squash * partScale);
    final rowDq = cs / (squash * partScale);

    // Undo the shadow's own +2, +3 shift before mapping back to the mask.
    final x0 = (frameState.ix0 + bx0).toDouble() - 2;
    final y0 = (frameState.iy0 + by0).toDouble() - 3;
    final rise = y0 / squash;
    final u = x0 * ca + rise * sa;
    final v = -x0 * sa + rise * ca;
    final du = u - offset.dx;
    final dv = v - offset.dy;
    var pRow = (du * cy + dv * sy) / partScale + w * 0.5;
    var qRow = (-du * sy + dv * cy) / partScale + h * 0.5;

    final out = frameState.out;
    var minX = cw;
    var minY = ch;
    var maxX = -1;
    var maxY = -1;
    for (var by = by0; by <= by1; by++, pRow += rowDp, qRow += rowDq) {
      var p = pRow;
      var q = qRow;
      var idx = by * cw + bx0;
      for (var bx = bx0; bx <= bx1; bx++, idx++, p += dp, q += dq) {
        if (p < 0 || q < 0) continue;
        final ip = p.toInt();
        final iq = q.toInt();
        if (ip >= w || iq >= h) continue;
        if (mask[(rowOffset + iq) * w + ip] == 0) continue;
        out[idx] = argb;
        if (bx < minX) minX = bx;
        if (bx > maxX) maxX = bx;
        if (by < minY) minY = by;
        if (by > maxY) maxY = by;
      }
    }
    return (minX, minY, maxX, maxY);
  }

  (int, int, int, int) _rasterFootprint(
    Uint32List out,
    int cw,
    int ch,
    int fcx,
    int fcy,
    double ca,
    double sa,
    double squash,
    int frame,
    int rowOffset,
    int argb,
  ) {
    final w = sliceWidth;
    final h = sliceHeight;
    final mask = _footprintMasks!;
    final invSquash = 1 / math.max(squash, 0.1);
    final int xMin;
    final int xMax;
    final int yMin;
    final int yMax;
    final footprint = footprintFor(frame: frame);
    if (footprint == null) {
      return (1, 1, 0, 0);
    } else {
      final u0 = footprint.left - w * 0.5;
      final u1 = footprint.right - w * 0.5;
      final v0 = footprint.top - h * 0.5;
      final v1 = footprint.bottom - h * 0.5;
      final p0x = fcx + u0 * ca - v0 * sa;
      final p1x = fcx + u1 * ca - v0 * sa;
      final p2x = fcx + u1 * ca - v1 * sa;
      final p3x = fcx + u0 * ca - v1 * sa;
      final p0y = fcy + (u0 * sa + v0 * ca) * squash;
      final p1y = fcy + (u1 * sa + v0 * ca) * squash;
      final p2y = fcy + (u1 * sa + v1 * ca) * squash;
      final p3y = fcy + (u0 * sa + v1 * ca) * squash;
      xMin = math.max(
          0, math.min(math.min(p0x, p1x), math.min(p2x, p3x)).floor() - 1);
      xMax = math.min(
          cw - 1, math.max(math.max(p0x, p1x), math.max(p2x, p3x)).ceil() + 1);
      yMin = math.max(
          0, math.min(math.min(p0y, p1y), math.min(p2y, p3y)).floor() - 1);
      yMax = math.min(
          ch - 1, math.max(math.max(p0y, p1y), math.max(p2y, p3y)).ceil() + 1);
    }

    var minX = cw;
    var minY = ch;
    var maxX = -1;
    var maxY = -1;
    for (var y = yMin; y <= yMax; y++) {
      final dy = (y - fcy) * invSquash;
      var sx = (xMin - fcx) * ca + dy * sa + w * 0.5;
      var sy = -(xMin - fcx) * sa + dy * ca + h * 0.5;
      var idx = y * cw + xMin;
      for (var x = xMin; x <= xMax; x++, idx++, sx += ca, sy -= sa) {
        if (sx < 0 || sy < 0) continue;
        final ix = sx.toInt();
        final iy = sy.toInt();
        if (ix >= w || iy >= h) continue;
        if (mask[(rowOffset + iy) * w + ix] == 0) continue;
        out[idx] = argb;
        if (x < minX) minX = x;
        if (x > maxX) maxX = x;
        if (y < minY) minY = y;
        if (y > maxY) maxY = y;
      }
    }
    return (minX, minY, maxX, maxY);
  }

  static final Paint _vertexPaint = Paint()
    ..color = const Color(0xFFFFFFFF)
    ..isAntiAlias = false;

  void _drawBuffer(
    Canvas canvas,
    _RasterScratch scratch,
    Uint32List out,
    int cw,
    int cx,
    int baseY, {
    required int x0,
    required int y0,
    required int x1,
    required int y1,
    required double anchorX,
    required double anchorY,
    required double scale,
  }) {
    final maxQuads = math.min(16383, (x1 - x0 + 1) * (y1 - y0 + 1));
    scratch.ensureQuads(maxQuads);
    final pos = scratch.positions;
    final cols = scratch.colors;
    final idxs = scratch.indices;

    var quadCount = 0;

    void flush() {
      if (quadCount == 0) return;
      final vertices = Vertices.raw(
        VertexMode.triangles,
        Float32List.sublistView(pos, 0, quadCount * 8),
        colors: Int32List.sublistView(cols, 0, quadCount * 4),
        indices: Uint16List.sublistView(idxs, 0, quadCount * 6),
      );
      canvas.drawVertices(vertices, BlendMode.modulate, _vertexPaint);
      vertices.dispose();
      quadCount = 0;
    }

    final strokeWidth = math.max(scale, 0.01);
    for (var y = y0; y <= y1; y++) {
      final top = anchorY + (y - baseY) * scale;
      final bottom = top + strokeWidth;
      var idx = y * cw + x0;
      var x = x0;
      while (x <= x1) {
        final color = out[idx];
        if (color == 0) {
          x++;
          idx++;
          continue;
        }
        final runStart = x;
        x++;
        idx++;
        while (x <= x1 && out[idx] == color) {
          x++;
          idx++;
        }
        final left = anchorX + (runStart - cx) * scale;
        final right = anchorX + (x - 1 - cx) * scale + strokeWidth;

        final p = quadCount * 8;
        pos[p] = left;
        pos[p + 1] = top;
        pos[p + 2] = right;
        pos[p + 3] = top;
        pos[p + 4] = right;
        pos[p + 5] = bottom;
        pos[p + 6] = left;
        pos[p + 7] = bottom;

        final c = quadCount * 4;
        cols[c] = color;
        cols[c + 1] = color;
        cols[c + 2] = color;
        cols[c + 3] = color;

        final i = quadCount * 6;
        idxs[i] = c;
        idxs[i + 1] = c + 1;
        idxs[i + 2] = c + 2;
        idxs[i + 3] = c;
        idxs[i + 4] = c + 2;
        idxs[i + 5] = c + 3;

        quadCount++;
        if (quadCount == 16383) flush();
      }
    }
    flush();
  }

  // ---------------------------------------------------------------------
  // Fallback: per-slice drawImageRect path (used by fromImage / custom paint).
  // ---------------------------------------------------------------------
  void _renderSlices(
    Canvas canvas, {
    required Offset position,
    required double yaw,
    required double squash,
    required double scale,
    required double spacing,
    required int frame,
    required StackMotion? motion,
    required double time,
    required SliceCut? cut,
    Paint? paint,
    required bool outline,
    required bool shadow,
    required bool pixelSnap,
    required Color outlineColor,
    required Color shadowColor,
    required int sliceStep,
  }) {
    final effectivePaint = paint ??
        (Paint()
          ..filterQuality = FilterQuality.none
          ..isAntiAlias = false);
    final step = sliceStep < 1 ? 1 : sliceStep;

    final ground = pixelSnap
        ? Offset(position.dx.roundToDouble(), position.dy.roundToDouble())
        : position;
    double snapY(double value) => pixelSnap ? value.roundToDouble() : value;

    final sourceWidth = sliceWidth.toDouble();
    final sourceHeight = sliceHeight.toDouble();
    final sourceTop = frame * sourceHeight;
    final groundSliceCenterY = ground.dy - sourceHeight * squash * scale / 2;

    if (shadow && sliceCount > 0) {
      final shadowPaint = Paint()
        ..filterQuality = FilterQuality.none
        ..isAntiAlias = false
        ..colorFilter = ColorFilter.mode(shadowColor, BlendMode.srcIn);
      final shadowCenter = Offset(
        ground.dx + 2 * scale,
        ground.dy + 3 * scale - sourceHeight * squash * scale / 2,
      );
      _drawSliceAt(
        canvas,
        image,
        Rect.fromLTWH(0, sourceTop, sourceWidth, sourceHeight),
        shadowCenter,
        yaw,
        squash,
        scale,
        shadowPaint,
      );
    }

    if (outline && sliceCount > 0) {
      final outlinePaint = Paint()
        ..filterQuality = FilterQuality.none
        ..isAntiAlias = false
        ..colorFilter = ColorFilter.mode(outlineColor, BlendMode.srcIn);
      for (final offset in _outlineOffsets) {
        final ox = offset.dx * scale;
        final oy = offset.dy * scale;
        for (var slice = 0; slice < sliceCount; slice++) {
          if (step > 1 && slice % step != 0 && slice != sliceCount - 1) {
            continue;
          }
          if (cut != null && cut.visibilityAt(slice) < 0.5) continue;
          final shift =
              motion?.offsetAt(slice, sliceCount, time) ?? Offset.zero;
          final center = Offset(
            ground.dx + ox + shift.dx * scale,
            snapY(groundSliceCenterY -
                slice * spacing * scale +
                oy +
                shift.dy * scale),
          );
          _drawSliceAt(
            canvas,
            image,
            Rect.fromLTWH(
                slice * sourceWidth, sourceTop, sourceWidth, sourceHeight),
            center,
            yaw,
            squash,
            scale,
            outlinePaint,
          );
        }
      }
    }

    for (var slice = 0; slice < sliceCount; slice++) {
      if (step > 1 && slice % step != 0 && slice != sliceCount - 1) continue;
      if (cut != null && cut.visibilityAt(slice) < 0.5) continue;
      final shift = motion?.offsetAt(slice, sliceCount, time) ?? Offset.zero;
      final center = Offset(
        ground.dx + shift.dx * scale,
        snapY(groundSliceCenterY - slice * spacing * scale + shift.dy * scale),
      );
      _drawSliceAt(
        canvas,
        image,
        Rect.fromLTWH(
            slice * sourceWidth, sourceTop, sourceWidth, sourceHeight),
        center,
        yaw,
        squash,
        scale,
        effectivePaint,
      );
    }
  }

  void _drawSliceAt(
    Canvas canvas,
    Image sliceImage,
    Rect source,
    Offset center,
    double yaw,
    double squash,
    double scale,
    Paint paint,
  ) {
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.scale(scale, scale * squash);
    canvas.rotate(yaw);
    canvas.drawImageRect(
      sliceImage,
      source,
      Rect.fromCenter(
        center: Offset.zero,
        width: source.width,
        height: source.height,
      ),
      paint,
    );
    canvas.restore();
  }

  static const List<Offset> _outlineOffsets = [
    Offset(0, -1),
    Offset(0, 1),
    Offset(-1, 0),
    Offset(1, 0),
  ];

  /// Releases the decoded image and the GPU quad path's caches. Do not use the
  /// stack afterwards.
  void dispose() {
    _quadShader?.dispose();
    _quadShader = null;
    final footprints = _footprintImages;
    if (footprints != null) {
      for (final footprint in footprints) {
        footprint?.dispose();
      }
      _footprintImages = null;
    }
    image.dispose();
  }
}

/// Reusable typed buffers for the software rasterizer, reducing per-frame
/// buffer allocations on the hot path.
class _RasterScratch {
  Uint32List out = Uint32List(0);
  Uint8List alpha = Uint8List(0);
  Float32List positions = Float32List(0);
  Int32List colors = Int32List(0);
  Uint16List indices = Uint16List(0);
  bool inUse = false;

  void ensureRaster(int pixelCount, {bool clearAlpha = true}) {
    if (out.length < pixelCount) {
      out = Uint32List(pixelCount);
      alpha = Uint8List(pixelCount);
    } else {
      out.fillRange(0, pixelCount, 0);
      if (clearAlpha) alpha.fillRange(0, pixelCount, 0);
    }
  }

  void ensureQuads(int quadCapacity) {
    final vertexCap = quadCapacity * 4;
    final posCap = vertexCap * 2;
    final idxCap = quadCapacity * 6;
    if (positions.length < posCap) {
      positions = Float32List(posCap);
      colors = Int32List(vertexCap);
      indices = Uint16List(idxCap);
    }
  }
}

/// Stretches a quad's rectangle (in its stack's art pixels, around the slice
/// centre) along the local axis that carries the screen-vertical direction so
/// its projection covers at least [coverage] parent art pixels.
///
/// The quad path needs it at a shallow pitch: a slice's opaque rectangle can
/// project shorter than the lift to the next drawn slice, and quads would
/// leave a line of background between slices. The 1x rasterizer never did —
/// it always paints at least one art-pixel row per slice and the lift is whole
/// rows. [yaw] is the effective screen yaw (the parent's, plus a part's own),
/// [partScale] the stack's scale relative to the parent, and [coverage] the
/// lift between drawn slices in parent art pixels.
(double, double, double, double) _coverVertical({
  required double u0,
  required double u1,
  required double v0,
  required double v1,
  required double yaw,
  required double partScale,
  required double squash,
  required double coverage,
}) {
  final cu = math.cos(yaw).abs();
  final su = math.sin(yaw).abs();
  final uExtent = u1 - u0;
  final vExtent = v1 - v0;
  final projected = (uExtent * su + vExtent * cu) * squash * partScale;
  if (projected <= 0 || projected >= coverage) return (u0, u1, v0, v1);

  final wanted = coverage / math.max(squash * partScale, 1e-6);
  if (cu >= su) {
    final factor = (wanted - uExtent * su) / (vExtent * cu);
    final mid = (v0 + v1) / 2;
    final half = vExtent * math.max(1.0, factor) / 2;
    return (u0, u1, mid - half, mid + half);
  }
  final factor = (wanted - vExtent * cu) / (uExtent * su);
  final mid = (u0 + u1) / 2;
  final half = uExtent * math.max(1.0, factor) / 2;
  return (mid - half, mid + half, v0, v1);
}

final _RasterScratch _sharedScratch = _RasterScratch();

/// Identity matrix for the quad path's [ImageShader]: texture coordinates are
/// already in strip pixels, so no mapping is needed.
final Float64List _identityMatrix = Float64List.fromList(<double>[
  1, 0, 0, 0, //
  0, 1, 0, 0, //
  0, 0, 1, 0, //
  0, 0, 0, 1, //
]);

_RasterScratch _acquireScratch() {
  if (!_sharedScratch.inUse) {
    _sharedScratch.inUse = true;
    return _sharedScratch;
  }
  return _RasterScratch()..inUse = true;
}

/// One slice of a composite quad render: which stack, which slice, where.
class _QuadPiece {
  const _QuadPiece({
    required this.stack,
    required this.slice,
    required this.frame,
    required this.offset,
    required this.partYaw,
    required this.partScale,
    required this.z,
    required this.order,
  });

  final SpriteStack stack;
  final int slice;
  final int frame;

  /// Ground-slice centre of the part, in the parent's art pixels.
  final Offset offset;

  /// The part's own rotation, added to the parent's yaw.
  final double partYaw;

  /// The part's scale relative to the parent.
  final double partScale;

  /// Height above the parent's ground plane, in parent slices.
  final double z;

  /// Tie-breaker: the parent's slices come before a part at the same height.
  final int order;
}

/// One slice of a composite render: which stack, which slice, where.
class _CompositePiece {
  const _CompositePiece({
    required this.stack,
    required this.slice,
    required this.frame,
    required this.offset,
    required this.scale,
    required this.z,
    required this.order,
    required this.cy,
    required this.sy,
    required this.cc,
    required this.ss,
    required this.dp,
    required this.dq,
    required this.rowDp,
    required this.rowDq,
    this.visibility = 1,
  });

  final SpriteStack stack;
  final int slice;
  final int frame;

  /// Ground slice centre in the parent's art pixels.
  final Offset offset;

  /// Scale relative to the parent's.
  final double scale;

  /// Height above the parent ground plane, in parent slices.
  final double z;

  /// Insertion index, to keep same-height slices in a deterministic order.
  final int order;

  /// Precomputed `cos(partYaw)`, `sin(partYaw)` and their absolute values.
  final double cy;
  final double sy;
  final double cc;
  final double ss;

  /// Precomputed inverse-mapping step deltas for this piece.
  final double dp;
  final double dq;
  final double rowDp;
  final double rowDq;

  /// `SliceCut` visibility, `1` for a slice the cut does not touch.
  final double visibility;
}

/// What one cast shadows: the parent (`part == null`) or an attached stack.
typedef _CompositeCaster = ({SpriteStack stack, SpriteStackPart? part});

/// The buffer and projection a composite render writes into.
class _CompositeFrame {
  const _CompositeFrame({
    required this.out,
    required this.alpha,
    required this.cw,
    required this.ch,
    required this.ix0,
    required this.iy0,
    required this.ca,
    required this.sa,
    required this.squash,
    required this.spacing,
    required this.yaw,
    required this.trackAlpha,
  });

  /// Packed `0xAARRGGBB` of the 1x buffer.
  final Uint32List out;

  /// Body occupancy, one byte per buffer pixel, for the outline pass.
  final Uint8List alpha;

  /// Whether [alpha] needs to be updated (true when `outline` is enabled).
  final bool trackAlpha;

  /// Buffer size.
  final int cw;
  final int ch;

  /// Art pixel that buffer pixel `(0, 0)` stands for, relative to the ground
  /// point.
  final int ix0;
  final int iy0;

  /// Parent projection: cos/sin of the yaw, vertical squash, slice lift.
  final double ca;
  final double sa;
  final double squash;
  final double spacing;
  final double yaw;
}

/// Builds a 1x art-pixel mask per frame: the union of every slice's alpha.
Uint8List _buildFootprintMasks(
  Uint8List pixels, {
  required int sliceCount,
  required int sliceWidth,
  required int sliceHeight,
  required int frameCount,
}) {
  final stripWidth = sliceCount * sliceWidth;
  final framePixels = sliceWidth * sliceHeight;
  final mask = Uint8List(framePixels * frameCount);
  for (var frame = 0; frame < frameCount; frame++) {
    final frameBase = frame * framePixels;
    final firstRow = frame * sliceHeight;
    for (var y = 0; y < sliceHeight; y++) {
      final rowBase = (firstRow + y) * stripWidth;
      for (var x = 0; x < sliceWidth; x++) {
        var opaque = false;
        for (var slice = 0; slice < sliceCount; slice++) {
          final alphaOffset = ((rowBase + slice * sliceWidth + x) * 4) + 3;
          if (pixels[alphaOffset] > 0) {
            opaque = true;
            break;
          }
        }
        if (opaque) mask[frameBase + y * sliceWidth + x] = 255;
      }
    }
  }
  return mask;
}

/// Decodes raw RGBA into an image without an encode round-trip.
Future<Image> _decodeRgba(Uint8List pixels, int width, int height) {
  final completer = Completer<Image>();
  decodeImageFromPixels(
    pixels,
    width,
    height,
    PixelFormat.rgba8888,
    completer.complete,
  );
  return completer.future;
}

typedef _Hsv = ({double hue, double saturation, double value});

/// [r], [g] and [b] in `0..1`; hue in degrees, saturation and value in `0..1`.
_Hsv _rgbToHsv(double r, double g, double b) {
  final maxC = math.max(r, math.max(g, b));
  final minC = math.min(r, math.min(g, b));
  final delta = maxC - minC;

  var hue = 0.0;
  if (delta != 0) {
    if (maxC == r) {
      hue = 60 * (((g - b) / delta) % 6);
    } else if (maxC == g) {
      hue = 60 * ((b - r) / delta + 2);
    } else {
      hue = 60 * ((r - g) / delta + 4);
    }
    if (hue < 0) hue += 360;
  }

  return (
    hue: hue,
    saturation: maxC == 0 ? 0.0 : delta / maxC,
    value: maxC,
  );
}

/// Hue in degrees; returns 8-bit RGB channels.
(int, int, int) _hsvToRgb(double h, double s, double v) {
  final c = v * s;
  final x = c * (1 - ((h / 60) % 2 - 1).abs());
  final m = v - c;

  double r = 0;
  double g = 0;
  double b = 0;
  if (h < 60) {
    r = c;
    g = x;
  } else if (h < 120) {
    r = x;
    g = c;
  } else if (h < 180) {
    g = c;
    b = x;
  } else if (h < 240) {
    g = x;
    b = c;
  } else if (h < 300) {
    r = x;
    b = c;
  } else {
    r = c;
    b = x;
  }

  return (
    ((r + m) * 255).round().clamp(0, 255),
    ((g + m) * 255).round().clamp(0, 255),
    ((b + m) * 255).round().clamp(0, 255),
  );
}

/// Signed distance between two hues, in degrees, in `(-180, 180]`.
double _shortestHueDelta(double a, double b) {
  var delta = (a - b) % 360;
  if (delta > 180) delta -= 360;
  if (delta <= -180) delta += 360;
  return delta;
}
