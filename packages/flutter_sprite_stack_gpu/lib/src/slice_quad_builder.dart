import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';

/// Floats per vertex of the sprite-stack vertex stream:
///
/// ```
/// x, y    screen position in pixels, origin top-left
/// u, v    atlas coordinate, 0..1
/// depth   0..1, larger paints in front
/// ```
const int kSpriteStackVertexFloats = 5;

/// Vertices emitted per drawn cross-section: two triangles, no index buffer.
const int kSpriteStackVerticesPerSlice = 6;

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
/// Because the stream is plain floats, this half is engine-gated only by
/// `dart:ui` types: it is unit tested headless, and the GPU renderer job is
/// reduced to uploading the bytes and drawing them.
///
/// ```dart
/// final batch = SliceQuadBatch(atlas);
/// batch.addStack(car, position: const Offset(120, 200), yaw: 0.6);
/// final vertices = batch.vertices; // vertexCount * 5 floats
/// ```
class SliceQuadBatch {
  SliceQuadBatch(this.atlas);

  /// The atlas the source rectangles come from.
  final SpriteStackAtlas atlas;

  Float32List _vertices = Float32List(0);
  int _length = 0;
  int _sliceCount = 0;

  /// Number of vertices written so far.
  int get vertexCount => _length ~/ kSpriteStackVertexFloats;

  /// Number of cross-sections written so far.
  int get sliceCount => _sliceCount;

  /// Whether nothing has been written yet.
  bool get isEmpty => _sliceCount == 0;

  /// The vertex stream written so far: [vertexCount] vertices of
  /// [kSpriteStackVertexFloats] floats each. A view, not a copy.
  Float32List get vertices => Float32List.sublistView(_vertices, 0, _length);

  /// Forgets everything written so far, keeping the backing buffer.
  void clear() {
    _length = 0;
    _sliceCount = 0;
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
      final depth = depthLow + depthSpan * ((z + 0.5) / sliceCount);

      final su0 = source.left / atlasWidth;
      final sv0 = source.top / atlasHeight;
      final su1 = source.right / atlasWidth;
      final sv1 = source.bottom / atlasHeight;

      _ensure(
        _length + kSpriteStackVerticesPerSlice * kSpriteStackVertexFloats,
      );

      // Two triangles: TL, TR, BR and TL, BR, BL.
      _push(
        u0,
        v0,
        su0,
        sv0,
        anchorX,
        anchorY,
        ca,
        sa,
        squash,
        scale,
        lift,
        depth,
      );
      _push(
        u1,
        v0,
        su1,
        sv0,
        anchorX,
        anchorY,
        ca,
        sa,
        squash,
        scale,
        lift,
        depth,
      );
      _push(
        u1,
        v1,
        su1,
        sv1,
        anchorX,
        anchorY,
        ca,
        sa,
        squash,
        scale,
        lift,
        depth,
      );
      _push(
        u0,
        v0,
        su0,
        sv0,
        anchorX,
        anchorY,
        ca,
        sa,
        squash,
        scale,
        lift,
        depth,
      );
      _push(
        u1,
        v1,
        su1,
        sv1,
        anchorX,
        anchorY,
        ca,
        sa,
        squash,
        scale,
        lift,
        depth,
      );
      _push(
        u0,
        v1,
        su0,
        sv1,
        anchorX,
        anchorY,
        ca,
        sa,
        squash,
        scale,
        lift,
        depth,
      );
      _sliceCount++;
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
  ) {
    final at = _length;
    _vertices[at] = anchorX + (u * ca - v * sa) * scale;
    _vertices[at + 1] = anchorY + ((u * sa + v * ca) * squash - lift) * scale;
    _vertices[at + 2] = su;
    _vertices[at + 3] = sv;
    _vertices[at + 4] = depth;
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
