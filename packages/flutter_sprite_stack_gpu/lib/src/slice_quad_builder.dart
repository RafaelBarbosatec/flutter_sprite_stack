import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';

/// Floats per vertex of the sprite-stack vertex stream:
///
/// ```
/// r, g, b, a   tint, straight alpha (white for a body slice, ink colour for
///              an outline quad)
/// x, y         screen position in pixels, origin top-left
/// u, v         atlas coordinate, 0..1
/// depth        0..1, larger paints in front
/// ```
///
/// The colour comes first so the `vec4` sits at offset 0 and the vertex is the
/// same 36 bytes whether the shader layout packs attributes sequentially or
/// aligns them (the `in` declarations of `shaders/slice.vert` follow this
/// order).
const int kSpriteStackVertexFloats = 9;

/// Vertices emitted per drawn cross-section: two triangles, no index buffer.
const int kSpriteStackVerticesPerSlice = 6;

/// Offset of the tint inside a vertex, in floats.
const int _kColorOffset = 0;

/// Offset of the screen position inside a vertex, in floats.
const int _kPositionOffset = 4;

/// Offset of the atlas coordinate inside a vertex, in floats.
const int _kUvOffset = 6;

/// Offset of the depth inside a vertex, in floats.
const int _kDepthOffset = 8;

/// Art-pixel offset of a ground shadow from the ground slice centre: the same
/// (+2, +3) the CPU rasteriser uses for the footprint it paints under a prop.
const double kGpuShadowOffsetX = 2;
const double kGpuShadowOffsetY = 3;

/// Builds the vertex stream one frame of sprite stacks is drawn from.
///
/// Every drawn cross-section becomes one textured quad in **screen space**,
/// matching the software rasterizer's grid: the ground slice centre sits at
/// `position - (0, sliceHeight * squash * scale / 2)`, each slice above it is
/// lifted by `round(z * spacing) * scale` pixels, and a slice's local pixel
/// `(u, v)` rotates around the slice centre by `yaw` and is squashed vertically
/// by `sin(pitch)` — the same forward mapping `SpriteStack.render` uses when it
/// inverts its tile grid.
///
/// [addInk] emits the outline the same way: four copies of every slice shifted
/// by one art pixel along the screen axes. Drawing them under the body is
/// exactly the four-connected ring the software rasterizer inks, in ink colour
/// instead of the texel colour.
///
/// Because the stream is plain floats, this half is engine-gated only by
/// `dart:ui` types: it is unit tested headless, and the GPU renderer job is
/// reduced to uploading the bytes and drawing them.
///
/// ```dart
/// final batch = SliceQuadBatch(atlas);
/// batch.addStack(car, position: const Offset(120, 200), yaw: 0.6);
/// final vertices = batch.vertices; // vertexCount * 9 floats
/// ```
class SliceQuadBatch {
  SliceQuadBatch(this.atlas);

  /// The atlas the source rectangles come from.
  final SpriteStackAtlas atlas;

  Float32List _vertices = Float32List(0);
  int _length = 0;
  int _sliceCount = 0;
  int _inkQuadCount = 0;
  int _footprintQuadCount = 0;

  /// Number of vertices written so far.
  int get vertexCount => _length ~/ kSpriteStackVertexFloats;

  /// Number of cross-sections written by [addStack] so far.
  int get sliceCount => _sliceCount;

  /// Number of outline quads written by [addInk] so far (four per slice).
  int get inkQuadCount => _inkQuadCount;

  /// Number of ground-shadow quads written by [addFootprint] so far.
  int get footprintQuadCount => _footprintQuadCount;

  /// Whether nothing has been written yet.
  bool get isEmpty =>
      _sliceCount == 0 && _inkQuadCount == 0 && _footprintQuadCount == 0;

  /// The vertex stream written so far: [vertexCount] vertices of
  /// [kSpriteStackVertexFloats] floats each. A view, not a copy.
  Float32List get vertices => Float32List.sublistView(_vertices, 0, _length);

  /// Forgets everything written so far, keeping the backing buffer.
  void clear() {
    _length = 0;
    _sliceCount = 0;
    _inkQuadCount = 0;
    _footprintQuadCount = 0;
  }

  /// Appends the quads for [stack] at [position].
  ///
  /// Parameters mirror [SpriteStack.render]: [yaw], [pitch], [scale],
  /// [spacing], [frame] (clamped), [sliceStep] (the last slice is always
  /// drawn), [pixelSnap] (rounds the anchor to whole device pixels) and
  /// [anchor] (which point of the sprite lands on [position]).
  ///
  /// [depthLow]..[depthHigh] is the depth band this stack gets; slice `z`
  /// lands at `depthLow + (depthHigh - depthLow) * (z + 0.5) / sliceCount`,
  /// so higher slices win a `greaterEqual` depth test over lower ones, and the
  /// next stack's band wins over this one.
  void addStack(
    SpriteStack stack, {
    required Offset position,
    double yaw = 0,
    double pitch = SpriteStack.defaultPitch,
    double scale = 1,
    double spacing = 1,
    int frame = 0,
    int sliceStep = 1,
    bool pixelSnap = true,
    SpriteStackAnchor anchor = SpriteStackAnchor.bottomCentre,
    double depthLow = 0,
    double depthHigh = 1,
  }) {
    _emitSlices(
      stack,
      position: position,
      yaw: yaw,
      pitch: pitch,
      scale: scale,
      spacing: spacing,
      frame: frame,
      sliceStep: sliceStep,
      pixelSnap: pixelSnap,
      anchor: anchor,
      color: const Color(0xFFFFFFFF),
      depthLow: depthLow,
      depthHigh: depthHigh,
      shifts: const <Offset>[Offset.zero],
      fixedDepth: false,
      ink: false,
    );
  }

  /// Appends the outline of [stack]: every drawn slice four times, shifted by
  /// [shift] pixels along the screen axes, in one [color] at [depth].
  ///
  /// The four copies are the four-connected dilation of the silhouette: drawn
  /// in a pass before the body (with [depth] under the body's band), the body
  /// covers the interior and a one-art-pixel ring of ink is left around it —
  /// the same ring `SpriteStack.render(outline: true)` computes on the CPU.
  /// [shift] is the width of that ring in target pixels, i.e. the stack scale
  /// (the CPU rasteriser inks one art pixel and scales the buffer).
  ///
  /// All quads share the single [depth], so ink never occludes its own body;
  /// the outline of a nearer prop (higher [depth]) still covers a farther one.
  void addInk(
    SpriteStack stack, {
    required Offset position,
    required Color color,
    required double depth,
    double shift = 1,
    double yaw = 0,
    double pitch = SpriteStack.defaultPitch,
    double scale = 1,
    double spacing = 1,
    int frame = 0,
    int sliceStep = 1,
    bool pixelSnap = true,
    SpriteStackAnchor anchor = SpriteStackAnchor.bottomCentre,
  }) {
    if (shift <= 0) return;
    _emitSlices(
      stack,
      position: position,
      yaw: yaw,
      pitch: pitch,
      scale: scale,
      spacing: spacing,
      frame: frame,
      sliceStep: sliceStep,
      pixelSnap: pixelSnap,
      anchor: anchor,
      color: color,
      depthLow: depth,
      depthHigh: depth,
      shifts: <Offset>[
        Offset(shift, 0),
        Offset(-shift, 0),
        Offset(0, shift),
        Offset(0, -shift),
      ],
      fixedDepth: true,
      ink: true,
    );
  }

  /// Appends the ground shadow of [stack]: a flat quad sampling its footprint
  /// mask ([uvRect] in the mask texture, the size of a slice), drawn like one
  /// more cross-section [kGpuShadowOffsetX], [kGpuShadowOffsetY] art pixels
  /// from the ground slice centre — the place and shape the CPU rasteriser
  /// paints the footprint.
  ///
  /// The texture's alpha channel is the coverage (the ink shader already reads
  /// `texture(...).a` as coverage), so [color] is the shadow colour and its
  /// alpha is its opacity, `0x55000000` by default in the core.
  ///
  /// [position] and [anchor] mean exactly what they mean in [addStack]: the
  /// shadow is placed relative to the ground slice centre the same way, so a
  /// prop anchored on its footprint centre still casts its shadow under it.
  /// [depth] has to sit under the stack's ink and body slots: the shadow lies
  /// on the floor.
  void addFootprint(
    SpriteStack stack, {
    required Offset position,
    required Rect uvRect,
    required Color color,
    double depth = 0,
    double yaw = 0,
    double pitch = SpriteStack.defaultPitch,
    double scale = 1,
    int frame = 0,
    bool pixelSnap = true,
    SpriteStackAnchor anchor = SpriteStackAnchor.bottomCentre,
  }) {
    final squash = SpriteStack.squashFor(pitch);
    final ca = math.cos(yaw);
    final sa = math.sin(yaw);
    final width = stack.sliceWidth.toDouble();
    final height = stack.sliceHeight.toDouble();
    final halfWidth = width / 2;
    final halfHeight = height / 2;
    final drawPosition = anchor == SpriteStackAnchor.bottomCentre
        ? position
        : position +
            stack.anchorOffset(
              anchor: anchor,
              yaw: yaw,
              pitch: pitch,
              scale: scale,
              frame: frame,
            );
    final anchorX =
        pixelSnap ? drawPosition.dx.roundToDouble() : drawPosition.dx;
    final rawAnchorY = drawPosition.dy - height * squash * scale / 2;
    final anchorY = pixelSnap ? rawAnchorY.roundToDouble() : rawAnchorY;
    // The rasteriser draws the footprint at the ground slice centre moved by
    // (+2, +3) art pixels in its buffer, and one buffer pixel maps to `scale`
    // screen pixels.
    final cx = anchorX + kGpuShadowOffsetX * scale;
    final cy = anchorY + kGpuShadowOffsetY * scale;

    _ensure(_length + kSpriteStackVerticesPerSlice * kSpriteStackVertexFloats);
    final u0 = -halfWidth;
    final u1 = halfWidth;
    final v0 = -halfHeight;
    final v1 = halfHeight;
    _push(u0, v0, uvRect.left, uvRect.top, cx, cy, ca, sa, squash, scale, 0,
        depth, color, Offset.zero);
    _push(u1, v0, uvRect.right, uvRect.top, cx, cy, ca, sa, squash, scale, 0,
        depth, color, Offset.zero);
    _push(u1, v1, uvRect.right, uvRect.bottom, cx, cy, ca, sa, squash, scale, 0,
        depth, color, Offset.zero);
    _push(u0, v0, uvRect.left, uvRect.top, cx, cy, ca, sa, squash, scale, 0,
        depth, color, Offset.zero);
    _push(u1, v1, uvRect.right, uvRect.bottom, cx, cy, ca, sa, squash, scale, 0,
        depth, color, Offset.zero);
    _push(u0, v1, uvRect.left, uvRect.bottom, cx, cy, ca, sa, squash, scale, 0,
        depth, color, Offset.zero);
    _footprintQuadCount++;
  }

  void _emitSlices(
    SpriteStack stack, {
    required Offset position,
    required double yaw,
    required double pitch,
    required double scale,
    required double spacing,
    required int frame,
    required int sliceStep,
    required bool pixelSnap,
    required SpriteStackAnchor anchor,
    required Color color,
    required double depthLow,
    required double depthHigh,
    required List<Offset> shifts,
    required bool fixedDepth,
    required bool ink,
  }) {
    final squash = SpriteStack.squashFor(pitch);
    final frameIndex =
        stack.frameCount == 1 ? 0 : frame.clamp(0, stack.frameCount - 1);
    final sliceCount = stack.sliceCount;
    final width = stack.sliceWidth.toDouble();
    final height = stack.sliceHeight.toDouble();
    final halfWidth = width / 2;
    final halfHeight = height / 2;
    final ca = math.cos(yaw);
    final sa = math.sin(yaw);
    // The rasterizer works from the bottom-centre of the ground slice, the
    // same point [SpriteStack.render] moves to `position` for any other anchor.
    final drawPosition = anchor == SpriteStackAnchor.bottomCentre
        ? position
        : position +
            stack.anchorOffset(
              anchor: anchor,
              yaw: yaw,
              pitch: pitch,
              scale: scale,
              frame: frameIndex,
            );
    final anchorX =
        pixelSnap ? drawPosition.dx.roundToDouble() : drawPosition.dx;
    final rawAnchorY = drawPosition.dy - height * squash * scale / 2;
    final anchorY = pixelSnap ? rawAnchorY.roundToDouble() : rawAnchorY;
    final step = sliceStep < 1 ? 1 : sliceStep;
    final atlasWidth = atlas.width.toDouble();
    final atlasHeight = atlas.height.toDouble();
    final depthSpan = depthHigh - depthLow;

    for (var z = 0; z < sliceCount; z++) {
      if (step > 1 && z % step != 0 && z != sliceCount - 1) continue;
      final bounds = stack.sliceBoundsFor(z, frame: frameIndex);
      if (bounds == null) continue;
      final source = atlas.sliceRect(stack, slice: z, frame: frameIndex);

      final u0 = bounds.left - halfWidth;
      final u1 = bounds.right - halfWidth;
      final v0 = bounds.top - halfHeight;
      final v1 = bounds.bottom - halfHeight;

      final lift = (z * spacing).roundToDouble();
      final depth = fixedDepth
          ? depthLow
          : depthLow + depthSpan * ((z + 0.5) / sliceCount);

      final su0 = (source.left + bounds.left) / atlasWidth;
      final sv0 = (source.top + bounds.top) / atlasHeight;
      final su1 = (source.left + bounds.right) / atlasWidth;
      final sv1 = (source.top + bounds.bottom) / atlasHeight;

      // A band thinner than one art pixel (a shallow pitch, or a slice whose
      // opaque box is a few pixels tall) can fall between pixel centres and
      // leave a gap to its neighbours. The CPU rasteriser never shows that
      // because it paints whole art rows, so grow such a band about its centre
      // until it covers a whole art pixel — and the lift step, when `spacing`
      // rounds up, so consecutive slices still touch.
      final minBand = spacing < 1 ? 1.0 : spacing.ceilToDouble();
      final bandArt = (v1 - v0) * squash;
      var vy0 = v0;
      var vy1 = v1;
      if (bandArt < minBand) {
        final grow = (minBand - bandArt) / (2 * squash);
        vy0 = v0 - grow;
        vy1 = v1 + grow;
      }

      _ensure(
        _length +
            shifts.length *
                kSpriteStackVerticesPerSlice *
                kSpriteStackVertexFloats,
      );

      for (final shift in shifts) {
        // Two triangles: TL, TR, BR and TL, BR, BL, each corner shifted by the
        // same offset so the copy is a pure translation of the quad.
        _push(u0, vy0, su0, sv0, anchorX, anchorY, ca, sa, squash, scale, lift,
            depth, color, shift);
        _push(u1, vy0, su1, sv0, anchorX, anchorY, ca, sa, squash, scale, lift,
            depth, color, shift);
        _push(u1, vy1, su1, sv1, anchorX, anchorY, ca, sa, squash, scale, lift,
            depth, color, shift);
        _push(u0, vy0, su0, sv0, anchorX, anchorY, ca, sa, squash, scale, lift,
            depth, color, shift);
        _push(u1, vy1, su1, sv1, anchorX, anchorY, ca, sa, squash, scale, lift,
            depth, color, shift);
        _push(u0, vy1, su0, sv1, anchorX, anchorY, ca, sa, squash, scale, lift,
            depth, color, shift);
      }
      if (ink) {
        _inkQuadCount += shifts.length;
      } else {
        _sliceCount++;
      }
    }
  }

  void _push(
    double u,
    double v,
    double su,
    double sv,
    double anchorX,
    double anchorY,
    double ca,
    double sa,
    double squash,
    double scale,
    double lift,
    double depth,
    Color color,
    Offset shift,
  ) {
    final at = _length;
    _vertices[at + _kColorOffset] = color.r;
    _vertices[at + _kColorOffset + 1] = color.g;
    _vertices[at + _kColorOffset + 2] = color.b;
    _vertices[at + _kColorOffset + 3] = color.a;
    _vertices[at + _kPositionOffset] =
        anchorX + (u * ca - v * sa) * scale + shift.dx;
    _vertices[at + _kPositionOffset + 1] =
        anchorY + ((u * sa + v * ca) * squash - lift) * scale + shift.dy;
    _vertices[at + _kUvOffset] = su;
    _vertices[at + _kUvOffset + 1] = sv;
    _vertices[at + _kDepthOffset] = depth;
    _length = at + kSpriteStackVertexFloats;
  }

  void _ensure(int floats) {
    if (_vertices.length >= floats) return;
    var capacity = _vertices.isEmpty ? 256 : _vertices.length * 2;
    while (capacity < floats) {
      capacity *= 2;
    }
    final next = Float32List(capacity)..setRange(0, _length, _vertices);
    _vertices = next;
  }
}
