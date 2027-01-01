import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';

import 'footprint_atlas.dart';
import 'scene_depth_projection.dart';

/// Floats per vertex of the sprite-stack vertex stream:
///
/// ```
/// r, g, b, a   tint, straight alpha (white for a body slice, ink colour for
///              an outline quad; a `SliceCut` slice carries its visibility in
///              `a`)
/// x, y         screen position in pixels, origin top-left
/// u, v         atlas coordinate, 0..1
/// depth        0..1, larger paints in front
/// cut          1 when the prop is inside the scene's cutout window, else 0
/// shift        how far the outline pass slides this quad for its copy, in
///              screen pixels (0 for the body and the shadow; the direction
///              is a uniform of the ink draw, so the four copies of a slice
///              share one quad here)
/// ```
///
/// The remaining aligned attributes carry the UV gradient, UV bounds and
/// art-pixel grid, followed by the scene depth plane. Each 112-byte vertex
/// follows the attribute order in `shaders/slice.vert`.
const int kSpriteStackVertexFloats = 28;

/// How the GPU snaps sampling to the core's art-pixel grid.
///
/// The core rasteriser always works in whole art pixels: each screen pixel
/// reads the source pixel it lands on. On the GPU that quantisation is a
/// choice, because the same quads can also be sampled continuously.
enum GpuPixelArt {
  /// Continuous sampling: every fragment reads its own UV, as the renderer did
  /// before the grid existed. Nearest texels stay crisp, but slice edges land
  /// at sub-pixel positions.
  off(0),

  /// Snap to half an art pixel. Blocks are twice as fine as the core's, so
  /// silhouettes read smoother while the texture is still nearest-sampled and
  /// pixel-crisp — a middle ground between [off] and [grid].
  soft(0.5),

  /// Snap to the core's integer art grid: the exact blocks the software
  /// rasteriser draws.
  grid(1);

  const GpuPixelArt(this.cellFactor);

  /// Share of an art pixel a grid cell covers: `0.5` for [soft], `1` for
  /// [grid], `0` for [off] (no grid at all).
  final double cellFactor;
}

/// Vertices emitted per drawn cross-section: two triangles, no index buffer.
const int kSpriteStackVerticesPerSlice = 6;

/// Below this squash a slice band is drawn the way the CPU rasteriser draws
/// it: the full slice height on the art-row grid, with the same sampling
/// slope, instead of the opaque box's own height.
///
/// `squash = sin(pitch)`, so 0.3 is a pitch of about 17°, and at that pitch a
/// 32 px slice is already a ~10 art px band. Above it the opaque box gives
/// the same rows (the box is only skipped where it would jitter: bands of a
/// couple of art pixels whose height changes from slice to slice).
const double _shallowSquash = 0.3;

/// Offset of the tint inside a vertex, in floats.
const int _kColorOffset = 0;

/// Offset of the screen position inside a vertex, in floats.
const int _kPositionOffset = 4;

/// Offset of the atlas coordinate inside a vertex, in floats.
const int _kUvOffset = 6;

/// Offset of the depth inside a vertex, in floats.
const int _kDepthOffset = 8;

/// Offset of the cutout flag inside a vertex, in floats.
const int _kCutOffset = 9;

/// Offset of the outline shift inside a vertex, in floats.
const int _kShiftOffset = 10;

/// Default art-pixel offset of a ground shadow from the ground slice centre:
/// the same (+2, +3) the core rasteriser uses for the footprint it paints
/// under a prop. Pass `shadowOffset` to [SliceQuadBatch.addFootprint] /
/// [SliceQuadBatch.addGroupFootprint] to throw the shadow somewhere else — the
/// scene's `shadowOffset` and the prop's own go through there.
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
/// [addInk] emits the outline the same way: one quad per slice, with the
/// shift (one art pixel) in its `shift` attribute. The renderer draws that
/// stream four times, once per screen axis direction, and the vertex shader
/// applies it — drawing them under the body is exactly the four-connected ring
/// the software rasterizer inks, in ink colour instead of the texel colour.
///
/// Because the stream is plain floats, this half is engine-gated only by
/// `dart:ui` types: it is unit tested headless, and the GPU renderer job is
/// reduced to uploading the bytes and drawing them.
///
/// ```dart
/// final batch = SliceQuadBatch(atlas);
/// batch.addStack(car, position: const Offset(120, 200), yaw: 0.6);
/// final vertices = batch.vertices; // vertexCount * kSpriteStackVertexFloats floats
/// ```
///
/// A [SpriteStackGroup] — a parent stack with children that move on their own —
/// is drawn by [addGroup] / [addGroupInk] / [addGroupFootprint], which merge
/// every child's slices into the parent's height order and depth band the way
/// the core's `renderComposite` does.
class SliceQuadBatch {
  SliceQuadBatch(this.atlas, {this.pixelArt = GpuPixelArt.off})
      : _stride = kSpriteStackVertexFloats,
        _history = null,
        _tightEffects = false;

  SliceQuadBatch._packed(
      this.atlas, this.pixelArt, this._stride, bool retain, this._tightEffects)
      : _history = retain ? _History() : null;

  // Physical scene depth is scoped to a prop. Flat draws retain painter depth.
  SceneDepthProjection? _sceneDepth;
  double _baseZ = 0, _zScale = 1, _inverseNear = 1, _inverseFar = 0;
  double _depthBias = 0, _depthFactor = 1;
  _Plane? _plane;

  // A batch usually emits the same slice heights across many props. Keep
  // bounded slots per stream (body, ink, shadow), populated only on writes.
  // The slice number is just a hint. Heights can differ even at the same
  // index, e.g. group children with their own elevation or scale.
  late final _planes = List<_PlaneEntry?>.filled(128, null);
  SceneDepthProjection? _planeCamera;

  void setSceneDepth(
    SceneDepthProjection? projection, {
    double baseZ = 0,
    double zScale = 1,
    double inverseNear = 1,
    double inverseFar = 0,
    double bias = 0,
  }) {
    _sceneDepth = projection;
    _baseZ = baseZ;
    _zScale = zScale;
    _inverseNear = inverseNear;
    _inverseFar = inverseFar;
    _depthBias = bias;
    if (projection != null) _depthFactor = 0.96 / (inverseNear - inverseFar);
    _plane = null;
  }

  void _slicePlane(double z, [int slice = 0]) {
    final projection = _sceneDepth;
    if (projection == null) return;
    // Each scene submission owns an immutable camera projection.
    if (!identical(projection, _planeCamera)) {
      // Fresh projections often describe the same camera. Each slot also
      // checks world height, normalization and bias below.
      if (_planeCamera?.planeKey != projection.planeKey) {
        _planes.fillRange(0, _planes.length, null);
      }
      _planeCamera = projection;
    }
    final worldZ = _baseZ + z * _zScale;
    final slot = slice % _planes.length;
    final cached = _planes[slot];
    if (cached != null &&
        cached.worldZ == worldZ &&
        cached.factor == _depthFactor &&
        cached.far == _inverseFar &&
        cached.bias == _depthBias) {
      _plane = cached.plane;
      return;
    }
    final inverse = projection.inverseDepthPlane(worldZ);
    final plane = inverse == null
        ? (x: 0.0, y: 0.0, constant: -1.0)
        : (
            x: inverse.x * _depthFactor,
            y: inverse.y * _depthFactor,
            constant: 0.02 +
                (inverse.constant - _inverseFar) * _depthFactor +
                _depthBias,
          );
    _planes[slot] = (
      worldZ: worldZ,
      factor: _depthFactor,
      far: _inverseFar,
      bias: _depthBias,
      plane: plane
    );
    _plane = plane;
  }

  void _writePlane(Float32List data, int offset) {
    final plane = _plane;
    data[offset] = plane?.x ?? 0;
    data[offset + 1] = plane?.y ?? 0;
    data[offset + 2] = plane?.constant ?? 0;
    data[offset + 3] = plane == null ? 0 : 1;
  }

  final _History? _history;
  final bool _tightEffects;
  late final _shadowBounds = <(SpriteStack, int), Rect>{};

  // Group masks are already cropped by the footprint atlas. For single
  // stacks cache one tight, frame-specific rectangle in source coordinates.
  Rect _maskBounds(SpriteStack stack, int frame) {
    final index = frame.clamp(0, stack.frameCount - 1);
    return _shadowBounds.putIfAbsent((stack, index), () {
      final w = stack.sliceWidth, h = stack.sliceHeight;
      final mask = stack.footprintMaskFor(frame: index);
      var l = w, t = h, r = 0, b = 0;
      if (mask != null) {
        for (var y = 0; y < h; y++) {
          for (var x = 0; x < w; x++) {
            if (mask[y * w + x] == 0) continue;
            l = math.min(l, x);
            t = math.min(t, y);
            r = math.max(r, x + 1);
            b = math.max(b, y + 1);
          }
        }
      }
      if (l >= r) return Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble());
      return Rect.fromLTRB(
          l.toDouble(), t.toDouble(), r.toDouble(), b.toDouble());
    });
  }

  int _revision = 0;

  // Reuse only the exact interval still in the backing array. Writes are
  // sequential, so a hit at the current cursor cannot overlap an earlier write.
  bool _reuse(Record key, {required bool ink, bool shadow = false}) {
    final history = _history!;
    final cached = history.previous[_length];
    if (cached == null || cached.key != key) return false;
    history.current[_length] = cached;
    final count = (cached.end - _length) ~/ _stride;
    _length = cached.end;
    if (shadow) {
      _footprintQuadCount += count;
    } else if (ink) {
      _inkQuadCount += count;
    } else {
      _sliceCount += count;
    }
    return true;
  }

  void _remember(Record? key, int start) {
    if (key != null && _length > start) {
      _history!.current[start] = _Range(key, _length, _revision);
    }
  }

  final int _stride;
  bool get _instanced => _stride == sliceInstanceFloats;
  int _corner = 0;

  void _reserveQuad() {
    assert(_corner == 0);
    if (_history != null) _revision++;
    _ensure(_length +
        (_instanced ? _stride : kSpriteStackVerticesPerSlice * _stride));
  }

  /// How body and ink sampling snaps to the core's art-pixel grid.
  ///
  /// [GpuPixelArt.off] samples continuously; [GpuPixelArt.soft] and
  /// [GpuPixelArt.grid] snap to half an art pixel or a whole one.
  final GpuPixelArt pixelArt;
  _PixelGrid? _grid;

  /// The atlas the source rectangles come from.
  final SpriteStackAtlas atlas;

  Float32List _vertices = Float32List(0);
  int _length = 0;
  int _sliceCount = 0;
  int _inkQuadCount = 0;
  int _footprintQuadCount = 0;

  /// Cutout flag written to the vertices of the call in progress: 1 while
  /// emitting a prop the scene's cutout window cuts, 0 otherwise.
  double _cutout = 0;

  /// Number of vertex records (instance records for the internal packed batch).
  int get vertexCount => _length ~/ _stride;

  /// Number of cross-sections written by [addStack] so far.
  int get sliceCount => _sliceCount;

  /// Number of outline quads written by [addInk] so far (one per slice: the
  /// pass draws the stream four times, once per shift direction).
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
    // An interrupted scene draw may not have restored flat draw state.
    if (_sceneDepth != null) setSceneDepth(null);
    _history?.advance();
    _corner = 0;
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
    StackMotion? motion,
    double time = 0,
    SliceCut? cut,
    double roll = 0,
    double rollPivot = 0,
    bool cutout = false,
  }) {
    _cutout = cutout ? 1 : 0;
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
      shift: 0,
      fixedDepth: false,
      ink: false,
      motion: motion,
      time: time,
      cut: cut,
      roll: roll,
      rollPivot: rollPivot,
    );
  }

  /// Appends the outline of [stack]: one quad per drawn slice, in one [color]
  /// at [depth], carrying [shift] in its `shift` attribute.
  ///
  /// The ring itself is built by the pass, not here: the renderer draws this
  /// stream four times, each with a direction uniform (`±x`, `±y`) that the
  /// vertex shader multiplies by the attribute — the four copies are the
  /// four-connected dilation of the silhouette, drawn before the body (with
  /// [depth] under the body's band) so the body covers the interior and a
  /// one-art-pixel ring of ink is left around it. Same ring as
  /// `SpriteStack.render(outline: true)` computes on the CPU. [shift] is the
  /// width of that ring in target pixels, i.e. the stack scale (the CPU
  /// rasteriser inks one art pixel and scales the buffer); the direction
  /// belongs to the draw, so a slice is one quad here instead of four.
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
    StackMotion? motion,
    double time = 0,
    SliceCut? cut,
    double roll = 0,
    double rollPivot = 0,
    bool cutout = false,
  }) {
    if (shift <= 0) return;
    _cutout = cutout ? 1 : 0;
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
      shift: shift,
      fixedDepth: true,
      ink: true,
      motion: motion,
      time: time,
      cut: cut,
      roll: roll,
      rollPivot: rollPivot,
    );
  }

  /// Appends the ground shadow of [stack]: a flat quad sampling its footprint
  /// mask ([uvRect] in the mask texture, the size of a slice), drawn like one
  /// more cross-section [shadowOffset] art pixels from the ground slice centre
  /// — the place and shape the CPU rasteriser paints the footprint.
  ///
  /// [shadowOffset] defaults to the core's own (+2, +3) art pixels
  /// ([kGpuShadowOffsetX], [kGpuShadowOffsetY]): the scene's `shadowOffset` and
  /// `object.shadowOffset` arrive here through [GpuSceneBatch.addScene]. It is
  /// an art-pixel translation, so the shadow moves by `shadowOffset * scale`
  /// screen pixels; the mask is not stretched.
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
    double spacing = 1,
    int frame = 0,
    bool pixelSnap = true,
    SpriteStackAnchor anchor = SpriteStackAnchor.bottomCentre,
    double roll = 0,
    double rollPivot = 0,
    bool cutout = false,
    Offset shadowOffset = const Offset(kGpuShadowOffsetX, kGpuShadowOffsetY),
  }) {
    _cutout = cutout ? 1 : 0;
    final start = _length;
    final projection = _sceneDepth;
    final key = _history == null
        ? null
        : (
            projection == null
                ? null
                : (
                    projection.planeKey,
                    _baseZ,
                    _zScale,
                    _inverseNear,
                    _inverseFar,
                    _depthBias
                  ),
            stack,
            position,
            uvRect,
            color,
            depth,
            yaw,
            pitch,
            scale,
            spacing,
            frame,
            pixelSnap,
            anchor,
            roll,
            rollPivot,
            cutout,
            shadowOffset
          );
    if (key != null && _reuse(key, ink: false, shadow: true)) return;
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
    // the shadow offset in art pixels, and one art pixel maps to `scale`
    // screen pixels.
    final cx = anchorX + shadowOffset.dx * scale;
    final cy = anchorY + shadowOffset.dy * scale;
    final rollTransform = _rollTransform(
      roll: roll,
      rollPivot: rollPivot,
      pivotX: drawPosition.dx,
      pivotY: drawPosition.dy,
      stack: stack,
      pitch: pitch,
      spacing: spacing,
      scale: scale,
    );

    // The footprint is one quad on a single horizontal plane, so the plane is
    // evaluated once at the batch's base height (`zScale` is zero for shadows:
    // the whole quad shares the height it was placed at).
    if (_sceneDepth != null) _slicePlane(0);
    _reserveQuad();
    var u0 = -halfWidth, u1 = halfWidth;
    var v0 = -halfHeight, v1 = halfHeight;
    if (_tightEffects) {
      final rect = _maskBounds(stack, frame);
      u0 += rect.left;
      u1 = rect.right - halfWidth;
      v0 += rect.top;
      v1 = rect.bottom - halfHeight;
      uvRect = Rect.fromLTRB(
        uvRect.left + rect.left / width * uvRect.width,
        uvRect.top + rect.top / height * uvRect.height,
        uvRect.left + rect.right / width * uvRect.width,
        uvRect.top + rect.bottom / height * uvRect.height,
      );
    }
    _push(u0, v0, uvRect.left, uvRect.top, cx, cy, ca, sa, squash, scale, 0,
        depth, color, Offset.zero, 1, rollTransform, 0);
    _push(u1, v0, uvRect.right, uvRect.top, cx, cy, ca, sa, squash, scale, 0,
        depth, color, Offset.zero, 1, rollTransform, 0);
    _push(u1, v1, uvRect.right, uvRect.bottom, cx, cy, ca, sa, squash, scale, 0,
        depth, color, Offset.zero, 1, rollTransform, 0);
    if (!_instanced) {
      _push(u0, v0, uvRect.left, uvRect.top, cx, cy, ca, sa, squash, scale, 0,
          depth, color, Offset.zero, 1, rollTransform, 0);
      _push(u1, v1, uvRect.right, uvRect.bottom, cx, cy, ca, sa, squash, scale,
          0, depth, color, Offset.zero, 1, rollTransform, 0);
    }
    _push(u0, v1, uvRect.left, uvRect.bottom, cx, cy, ca, sa, squash, scale, 0,
        depth, color, Offset.zero, 1, rollTransform, 0);
    _footprintQuadCount++;
    _remember(key, start);
  }

  /// Appends the quads of a [SpriteStackGroup]: the parent stack and every
  /// visible child, in one depth band.
  ///
  /// Mirrors `SpriteStackGroup.render` (the core's `renderComposite`): every
  /// slice of every caster is placed in the parent's art space — a child's
  /// slice is scaled by the child's `scale`, turned by its `yaw`, moved to its
  /// `offset` (or to the socket's offset when it has one) and lifted by
  /// `elevation + slice * scale` — and the whole set is sorted by height, so
  /// the children take part in the parent's z order instead of being painted
  /// after it. Ties keep the parent's slices first, then the children in list
  /// order.
  ///
  /// [SliceCut], [StackMotion], [sliceStep] and [frame] apply to the parent
  /// stack only, like in the core group; a child is drawn whole at its own
  /// `frame` (clamped). The depth band is shared: piece `i` of `n` in height
  /// order lands at `depthLow + (depthHigh - depthLow) * (i + 0.5) / n`.
  void addGroup(
    SpriteStackGroup group, {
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
    StackMotion? motion,
    double time = 0,
    SliceCut? cut,
    double roll = 0,
    double rollPivot = 0,
    bool cutout = false,
  }) {
    final pieces = _groupPieces(
      group,
      frame: frame,
      sliceStep: sliceStep,
      motion: motion,
      time: time,
      cut: cut,
    );
    if (pieces.isEmpty) return;
    _cutout = cutout ? 1 : 0;
    _emitGroupPieces(
      group,
      pieces,
      position: position,
      yaw: yaw,
      pitch: pitch,
      scale: scale,
      spacing: spacing,
      frame: frame,
      pixelSnap: pixelSnap,
      anchor: anchor,
      color: const Color(0xFFFFFFFF),
      depthLow: depthLow,
      depthHigh: depthHigh,
      shift: 0,
      fixedDepth: false,
      ink: false,
      roll: roll,
      rollPivot: rollPivot,
    );
  }

  /// Appends the outline of a whole [SpriteStackGroup]: one quad per piece of
  /// [addGroup] at one [depth], in [color], carrying [shift] in its `shift`
  /// attribute (the renderer's four ink draws build the ring, as in [addInk]).
  ///
  /// The ring is the four-connected dilation of the union: the body covers the
  /// interior and leaves one art pixel around the group — the single outline
  /// `SpriteStackGroup.render` draws. A parent slice dissolved by a [SliceCut]
  /// is skipped, as in [addInk]; a child's slices are always whole.
  void addGroupInk(
    SpriteStackGroup group, {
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
    StackMotion? motion,
    double time = 0,
    SliceCut? cut,
    double roll = 0,
    double rollPivot = 0,
    bool cutout = false,
  }) {
    if (shift <= 0) return;
    final pieces = _groupPieces(
      group,
      frame: frame,
      sliceStep: sliceStep,
      motion: motion,
      time: time,
      cut: cut,
    ).where((piece) => piece.inkAllowed).toList();
    if (pieces.isEmpty) return;
    _cutout = cutout ? 1 : 0;
    _emitGroupPieces(
      group,
      pieces,
      position: position,
      yaw: yaw,
      pitch: pitch,
      scale: scale,
      spacing: spacing,
      frame: frame,
      pixelSnap: pixelSnap,
      anchor: anchor,
      color: color,
      depthLow: depth,
      depthHigh: depth,
      shift: shift,
      fixedDepth: true,
      ink: true,
      roll: roll,
      rollPivot: rollPivot,
    );
  }

  /// Appends the ground shadow of a [SpriteStackGroup]: one quad sampling the
  /// group's union footprint mask from [footprints] (`pack(groups: [...])`).
  ///
  /// The mask is the union of the parent's and every visible child's
  /// footprint, placed at each child's offset, `yaw` and `scale` in the
  /// parent's art space, so the shadow is a single quad — no overlap between
  /// the casters' shadows, exactly the union the CPU composite rasterises.
  /// The quad is placed like [addFootprint]: from the parent's ground slice
  /// centre, offset [shadowOffset] art pixels and squashed with the parent's
  /// `pitch`. Children's masks are taken at frame 0; the parent's follows
  /// [frame].
  ///
  /// Throws [ArgumentError] when [footprints] was not packed with [group].
  void addGroupFootprint(
    SpriteStackGroup group, {
    required Offset position,
    required SpriteStackFootprintAtlas footprints,
    required Color color,
    double depth = 0,
    double yaw = 0,
    double pitch = SpriteStack.defaultPitch,
    double scale = 1,
    double spacing = 1,
    int frame = 0,
    bool pixelSnap = true,
    SpriteStackAnchor anchor = SpriteStackAnchor.bottomCentre,
    double roll = 0,
    double rollPivot = 0,
    bool cutout = false,
    Offset shadowOffset = const Offset(kGpuShadowOffsetX, kGpuShadowOffsetY),
  }) {
    final parent = group.stack;
    final frameIndex =
        parent.frameCount == 1 ? 0 : frame.clamp(0, parent.frameCount - 1);
    final bounds = footprints.groupBoundsFor(group);
    final uvRect = footprints.groupUvRectFor(group, frame: frameIndex);
    _cutout = cutout ? 1 : 0;

    final squash = SpriteStack.squashFor(pitch);
    final ca = math.cos(yaw);
    final sa = math.sin(yaw);
    final drawPosition = anchor == SpriteStackAnchor.bottomCentre
        ? position
        : position +
            parent.anchorOffset(
              anchor: anchor,
              yaw: yaw,
              pitch: pitch,
              scale: scale,
              frame: frameIndex,
            );
    final anchorX =
        pixelSnap ? drawPosition.dx.roundToDouble() : drawPosition.dx;
    final rawAnchorY =
        drawPosition.dy - parent.sliceHeight * squash * scale / 2;
    final anchorY = pixelSnap ? rawAnchorY.roundToDouble() : rawAnchorY;
    final rollTransform = _rollTransform(
      roll: roll,
      rollPivot: rollPivot,
      pivotX: drawPosition.dx,
      pivotY: drawPosition.dy,
      stack: parent,
      pitch: pitch,
      spacing: spacing,
      scale: scale,
    );

    // A mask corner at ground-plane art coordinates (lx, ly) relative to the
    // parent's ground slice centre: squashed, turned by the parent's yaw,
    // scaled and shifted by the shadow offset in art pixels — the same place
    // the CPU composite paints the mask.
    Offset corner(double lx, double ly) {
      final x = anchorX + (lx * ca - ly * sa) * scale + shadowOffset.dx * scale;
      final y = anchorY +
          ((lx * sa + ly * ca) * squash) * scale +
          shadowOffset.dy * scale;
      return Offset(x, y);
    }

    final tl = corner(bounds.left, bounds.top);
    final tr = corner(bounds.right, bounds.top);
    final br = corner(bounds.right, bounds.bottom);
    final bl = corner(bounds.left, bounds.bottom);
    if (_sceneDepth != null) _slicePlane(0);
    _reserveQuad();
    _writeVertex(tl.dx, tl.dy, uvRect.left, uvRect.top, depth, color, 1,
        rollTransform, 0);
    _writeVertex(tr.dx, tr.dy, uvRect.right, uvRect.top, depth, color, 1,
        rollTransform, 0);
    _writeVertex(br.dx, br.dy, uvRect.right, uvRect.bottom, depth, color, 1,
        rollTransform, 0);
    if (!_instanced) {
      _writeVertex(tl.dx, tl.dy, uvRect.left, uvRect.top, depth, color, 1,
          rollTransform, 0);
      _writeVertex(br.dx, br.dy, uvRect.right, uvRect.bottom, depth, color, 1,
          rollTransform, 0);
    }
    _writeVertex(bl.dx, bl.dy, uvRect.left, uvRect.bottom, depth, color, 1,
        rollTransform, 0);
    _footprintQuadCount++;
  }

  /// Every slice of [group] as a piece, in the order the core composite draws
  /// them: sorted by height, ties keeping the parent's slices first and then
  /// the children in list order.
  List<_GroupPiece> _groupPieces(
    SpriteStackGroup group, {
    required int frame,
    required int sliceStep,
    StackMotion? motion,
    double time = 0,
    SliceCut? cut,
  }) {
    final pieces = <_GroupPiece>[];
    var order = 0;
    final parent = group.stack;
    final parentFrame =
        parent.frameCount == 1 ? 0 : frame.clamp(0, parent.frameCount - 1);
    final step = sliceStep < 1 ? 1 : sliceStep;
    for (var z = 0; z < parent.sliceCount; z++) {
      if (step > 1 && z % step != 0 && z != parent.sliceCount - 1) continue;
      final visibility = cut?.visibilityAt(z) ?? 1.0;
      if (visibility <= 0) continue;
      pieces.add(_GroupPiece(
        stack: parent,
        slice: z,
        frame: parentFrame,
        offset: motion?.offsetAt(z, parent.sliceCount, time) ?? Offset.zero,
        partYaw: 0,
        partScale: 1,
        z: z.toDouble(),
        order: order++,
        visibility: visibility,
        inkAllowed: visibility >= 1,
      ));
    }
    for (final child in group.children) {
      if (!child.visible) continue;
      final socket = child.socket == null ? null : group.sockets[child.socket!];
      assert(
        child.socket == null || socket != null,
        'SpriteStackGroup has no socket named "${child.socket}"',
      );
      final offset = socket?.offset ?? child.offset;
      final elevation = socket?.elevation ?? child.elevation;
      final stack = child.stack;
      final childFrame = stack.frameCount == 1
          ? 0
          : child.frame.clamp(0, stack.frameCount - 1);
      for (var k = 0; k < stack.sliceCount; k++) {
        pieces.add(_GroupPiece(
          stack: stack,
          slice: k,
          frame: childFrame,
          offset: offset,
          partYaw: child.yaw,
          partScale: child.scale,
          z: elevation + k * child.scale,
          order: order++,
          visibility: 1,
          inkAllowed: true,
        ));
      }
    }
    pieces.sort((a, b) {
      final byZ = a.z.compareTo(b.z);
      return byZ != 0 ? byZ : a.order.compareTo(b.order);
    });
    return pieces;
  }

  void _emitGroupPieces(
    SpriteStackGroup group,
    List<_GroupPiece> pieces, {
    required Offset position,
    required double yaw,
    required double pitch,
    required double scale,
    required double spacing,
    required int frame,
    required bool pixelSnap,
    required SpriteStackAnchor anchor,
    required Color color,
    required double depthLow,
    required double depthHigh,
    required double shift,
    required bool fixedDepth,
    required bool ink,
    required double roll,
    required double rollPivot,
  }) {
    final parent = group.stack;
    // Same floor as [_emitSlices]: the CPU rasteriser samples a slice with
    // `1 / max(squash, 0.1)`.
    final squash = math.max(SpriteStack.squashFor(pitch), 0.1);
    final parentFrame =
        parent.frameCount == 1 ? 0 : frame.clamp(0, parent.frameCount - 1);
    final ca = math.cos(yaw);
    final sa = math.sin(yaw);
    final drawPosition = anchor == SpriteStackAnchor.bottomCentre
        ? position
        : position +
            parent.anchorOffset(
              anchor: anchor,
              yaw: yaw,
              pitch: pitch,
              scale: scale,
              frame: parentFrame,
            );
    final anchorX =
        pixelSnap ? drawPosition.dx.roundToDouble() : drawPosition.dx;
    final rawAnchorY =
        drawPosition.dy - parent.sliceHeight * squash * scale / 2;
    final anchorY = pixelSnap ? rawAnchorY.roundToDouble() : rawAnchorY;
    final depthSpan = depthHigh - depthLow;
    final rollTransform = _rollTransform(
      roll: roll,
      rollPivot: rollPivot,
      pivotX: drawPosition.dx,
      pivotY: drawPosition.dy,
      stack: parent,
      pitch: pitch,
      spacing: spacing,
      scale: scale,
    );
    final total = pieces.length;
    for (var i = 0; i < total; i++) {
      _emitGroupPiece(
        pieces[i],
        pixelSnap: pixelSnap,
        anchorX: anchorX,
        anchorY: anchorY,
        ca: ca,
        sa: sa,
        squash: squash,
        scale: scale,
        spacing: spacing,
        depth:
            fixedDepth ? depthLow : depthLow + depthSpan * ((i + 0.5) / total),
        color: color,
        shift: shift,
        ink: ink,
        roll: rollTransform,
      );
    }
  }

  void _emitGroupPiece(
    _GroupPiece piece, {
    required bool pixelSnap,
    required double anchorX,
    required double anchorY,
    required double ca,
    required double sa,
    required double squash,
    required double scale,
    required double spacing,
    required double depth,
    required Color color,
    required double shift,
    required bool ink,
    required _Roll? roll,
  }) {
    _slicePlane(piece.z + piece.partScale * 0.5, piece.slice);
    final stack = piece.stack;
    final bounds = stack.sliceBoundsFor(piece.slice, frame: piece.frame);
    if (bounds == null) return;
    final source =
        atlas.sliceRect(stack, slice: piece.slice, frame: piece.frame);
    final halfWidth = stack.sliceWidth / 2;
    final halfHeight = stack.sliceHeight / 2;
    final u0 = bounds.left - halfWidth;
    final u1 = bounds.right - halfWidth;
    final v0 = bounds.top - halfHeight;
    final v1 = bounds.bottom - halfHeight;

    final atlasWidth = atlas.width.toDouble();
    final atlasHeight = atlas.height.toDouble();
    final su0 = (source.left + bounds.left) / atlasWidth;
    final sv0 = (source.top + bounds.top) / atlasHeight;
    final su1 = (source.left + bounds.right) / atlasWidth;
    final sv1 = (source.top + bounds.bottom) / atlasHeight;

    // Child slices share the parent's art grid. Their UV transform also
    // includes the child's local rotation and scale.
    if (pixelArt != GpuPixelArt.off &&
        pixelSnap &&
        scale > 0 &&
        piece.partScale > 0) {
      final cp = math.cos(piece.partYaw), sp = math.sin(piece.partYaw);
      final cc = ca * cp - sa * sp, ss = sa * cp + ca * sp;
      final partScale = piece.partScale;
      final totalScale = scale * partScale;
      _grid = _PixelGrid(
        anchorX,
        anchorY,
        scale * pixelArt.cellFactor,
        cc / (totalScale * atlasWidth),
        -ss / (totalScale * atlasHeight),
        ss / (totalScale * squash * atlasWidth),
        cc / (totalScale * squash * atlasHeight),
        su0,
        sv0,
        su1,
        sv1,
      );
      final padU = (cc.abs() + ss.abs() / squash) / partScale;
      final padV = (ss.abs() + cc.abs() / squash) / partScale;
      final lift = piece.z * spacing;
      void push(double u, double v) {
        _pushGroupVertex(
          piece,
          u: u,
          v: v,
          su: (source.left + u + halfWidth + 0.001) / atlasWidth,
          sv: (source.top + v + halfHeight + 0.001) / atlasHeight,
          anchorX: anchorX,
          anchorY: anchorY,
          ca: ca,
          sa: sa,
          squash: squash,
          scale: scale,
          lift: lift,
          depth: depth,
          color: color,
          visibility: piece.visibility,
          shift: shift,
          cosPart: cp,
          sinPart: sp,
          roll: roll,
        );
      }

      final l = u0 - padU, r = u1 + padU;
      final t = v0 - padV, b = v1 + padV;
      _reserveQuad();
      push(l, t);
      push(r, t);
      push(r, b);
      if (!_instanced) {
        push(l, t);
        push(r, b);
      }
      push(l, b);
      _grid = null;
      if (ink) {
        _inkQuadCount++;
      } else {
        _sliceCount++;
      }
      return;
    }

    // A band thinner than one art pixel (a shallow pitch, or a slice whose
    // opaque box is a few pixels tall) can fall between pixel centres and
    // leave a gap to its neighbours; grow it about its centre like
    // [_emitSlices] does, in parent art pixels (a child's slice is scaled).
    final partScale = piece.partScale;
    final minBand = spacing < 1 ? 1.0 : spacing.ceilToDouble();
    // A shallow pitch draws the whole slice height, like [_emitSlices] does:
    // the same band for every piece, on the art-row grid.
    final shallow = squash < _shallowSquash;
    var vy0 = shallow ? -halfHeight : v0;
    var vy1 = shallow ? halfHeight : v1;
    final svTop = shallow ? source.top / atlasHeight : sv0;
    final svBottom =
        shallow ? (source.top + stack.sliceHeight) / atlasHeight : sv1;
    final bandArt = (vy1 - vy0) * squash * partScale;
    if (bandArt < minBand) {
      final grow = (minBand / partScale - (vy1 - vy0)) / (2 * squash);
      vy0 -= grow;
      vy1 += grow;
    }

    final lift = piece.z * spacing - (shallow ? 0.5 : 0.0);
    final cosPart = math.cos(piece.partYaw);
    final sinPart = math.sin(piece.partYaw);
    final visibility = piece.visibility;
    _reserveQuad();
    void push(double u, double v, double su, double sv) {
      _pushGroupVertex(
        piece,
        u: u,
        v: v,
        su: su,
        sv: sv,
        anchorX: anchorX,
        anchorY: anchorY,
        ca: ca,
        sa: sa,
        squash: squash,
        scale: scale,
        lift: lift,
        depth: depth,
        color: color,
        visibility: visibility,
        shift: shift,
        cosPart: cosPart,
        sinPart: sinPart,
        roll: roll,
      );
    }

    // Two triangles: TL, TR, BR and TL, BR, BL. The outline's four shifted
    // copies are the pass's four draws, so a slice is one quad here.
    push(u0, vy0, su0, svTop);
    push(u1, vy0, su1, svTop);
    push(u1, vy1, su1, svBottom);
    if (!_instanced) {
      push(u0, vy0, su0, svTop);
      push(u1, vy1, su1, svBottom);
    }
    push(u0, vy1, su0, svBottom);
    if (ink) {
      _inkQuadCount++;
    } else {
      _sliceCount++;
    }
  }

  /// Writes one vertex of a group piece: a child's slice is scaled and turned
  /// by its own `yaw` around its offset in the parent's ground plane, then the
  /// parent's `yaw`, squash and lift place it — the forward mapping of the
  /// core's `_rasterCompositeSlice`.
  void _pushGroupVertex(
    _GroupPiece piece, {
    required double u,
    required double v,
    required double su,
    required double sv,
    required double anchorX,
    required double anchorY,
    required double ca,
    required double sa,
    required double squash,
    required double scale,
    required double lift,
    required double depth,
    required Color color,
    required double visibility,
    required double shift,
    required double cosPart,
    required double sinPart,
    required _Roll? roll,
  }) {
    final partScale = piece.partScale;
    final lx = piece.offset.dx + (u * cosPart - v * sinPart) * partScale;
    final ly = piece.offset.dy + (u * sinPart + v * cosPart) * partScale;
    final x = anchorX + (lx * ca - ly * sa) * scale;
    final y = anchorY + ((lx * sa + ly * ca) * squash - lift) * scale;
    _writeVertex(x, y, su, sv, depth, color, visibility, roll, shift);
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
    required double shift,
    required bool fixedDepth,
    required bool ink,
    StackMotion? motion,
    double time = 0,
    SliceCut? cut,
    double roll = 0,
    double rollPivot = 0,
  }) {
    final start = _length;
    final projection = _sceneDepth;
    final key = _history == null
        ? null
        : (
            projection == null
                ? null
                : (
                    projection.planeKey,
                    _baseZ,
                    _zScale,
                    _inverseNear,
                    _inverseFar,
                    _depthBias
                  ),
            stack,
            position,
            yaw,
            pitch,
            scale,
            spacing,
            frame,
            sliceStep,
            pixelSnap,
            anchor,
            color,
            depthLow,
            depthHigh,
            shift,
            fixedDepth,
            ink,
            motion,
            motion == null ? 0.0 : time,
            cut,
            roll,
            rollPivot,
            _cutout
          );
    if (key != null && _reuse(key, ink: ink)) return;
    // The core's software rasteriser samples a slice with
    // `1 / max(squash, 0.1)`; matching that floor is what keeps a very
    // shallow pitch (squash 0.08) compressing the art the same way in both
    // renderers.
    final squash = math.max(SpriteStack.squashFor(pitch), 0.1);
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
    // A shallow pitch is drawn on the art-row grid the way the CPU rasteriser
    // is: the band is the whole slice height and every slice gets the same
    // one, so each one keeps its row instead of the opaque box's own (varying)
    // height deciding which rows survive. That is the difference between the
    // clean front view the CPU shows at pitch 0 and the "you can see the
    // slices" stripe pattern the GPU used to draw there.
    final shallow = squash < _shallowSquash;
    final atlasWidth = atlas.width.toDouble();
    final atlasHeight = atlas.height.toDouble();
    final depthSpan = depthHigh - depthLow;
    final rollTransform = _rollTransform(
      roll: roll,
      rollPivot: rollPivot,
      pivotX: drawPosition.dx,
      pivotY: drawPosition.dy,
      stack: stack,
      pitch: pitch,
      spacing: spacing,
      scale: scale,
    );

    for (var z = 0; z < sliceCount; z++) {
      if (step > 1 && z % step != 0 && z != sliceCount - 1) continue;
      final visibility = cut?.visibilityAt(z) ?? 1.0;
      if (visibility <= 0) continue;
      // The outline ring is computed from whole slices: a slice dissolved by
      // the cut's dither has no ring of its own to ink.
      if (ink && visibility < 1) continue;
      _slicePlane(z + 0.5, z);
      final bounds = stack.sliceBoundsFor(z, frame: frameIndex);
      if (bounds == null) continue;
      final source = atlas.sliceRect(stack, slice: z, frame: frameIndex);

      final u0 = bounds.left - halfWidth;
      final u1 = bounds.right - halfWidth;
      final v0 = bounds.top - halfHeight;
      final v1 = bounds.bottom - halfHeight;

      // Rasterise at the same integer art coordinates as the core, then
      // enlarge each art pixel by [scale]. Merely using a nearest texture
      // sampler leaves the projected slice edges continuous at zoom.
      if (pixelArt != GpuPixelArt.off && pixelSnap && scale > 0) {
        final lift = (z * spacing).roundToDouble();
        final depth = fixedDepth
            ? depthLow
            : depthLow + depthSpan * ((z + 0.5) / sliceCount);
        final motionOffset = motion?.offsetAt(z, sliceCount, time);
        final slide = motionOffset == null
            ? Offset.zero
            : Offset(motionOffset.dx.roundToDouble() * scale,
                motionOffset.dy.roundToDouble() * scale);
        // Enlarge the projected quad enough to cover the snapped sample.
        // The fragment shader rejects samples outside this slice's UV box.
        // Snapping can move the sample by at most one cell along either
        // screen axis. Leave a small guard for the atlas texel bias.
        final pad =
            ink && _tightEffects && pixelArt == GpuPixelArt.soft ? 0.51 : 1.0;
        final padU = (ca.abs() + sa.abs() / squash) * pad;
        final padV = (sa.abs() + ca.abs() / squash) * pad;
        final aw = atlas.width.toDouble(), ah = atlas.height.toDouble();
        if (_history != null && rollTransform == null) {
          // The vertex shader selects one local corner, then applies the
          // projected axes. Keep UV endpoints precomputed for nearest sampling.
          _reserveQuad();
          final at = _length;
          final data = _vertices;
          final l = u0 - padU, r = u1 + padU;
          final t = v0 - padV, b = v1 + padV;
          data[at] = l;
          data[at + 1] = t;
          data[at + 2] = r;
          data[at + 3] = b;
          data[at + 4] = (source.left + l + halfWidth + 0.001) / aw;
          data[at + 5] = (source.top + t + halfHeight + 0.001) / ah;
          data[at + 6] = (source.left + r + halfWidth + 0.001) / aw;
          data[at + 7] = (source.top + b + halfHeight + 0.001) / ah;
          data[at + 8] = ca * scale;
          data[at + 9] = -sa * scale;
          data[at + 10] = sa * squash * scale;
          data[at + 11] = ca * squash * scale;
          data[at + 12] = anchorX + slide.dx;
          data[at + 13] = anchorY + slide.dy - lift * scale;
          data[at + 24] = color.r;
          data[at + 25] = color.g;
          data[at + 26] = color.b;
          data[at + 27] = color.a * visibility;
          data[at + 28] = depth;
          data[at + 29] = _cutout;
          data[at + 30] = shift;
          data[at + 32] = ca / (scale * aw);
          data[at + 33] = -sa / (scale * ah);
          data[at + 34] = sa / (scale * squash * aw);
          data[at + 35] = ca / (scale * squash * ah);
          data[at + 36] = (source.left + bounds.left) / aw;
          data[at + 37] = (source.top + bounds.top) / ah;
          data[at + 38] = (source.left + bounds.right) / aw;
          data[at + 39] = (source.top + bounds.bottom) / ah;
          data[at + 40] = anchorX;
          data[at + 41] = anchorY;
          data[at + 42] = scale * pixelArt.cellFactor;
          data[at + 43] = 1;
          _writePlane(data, at + 44);
          _length += _stride;
          if (ink) {
            _inkQuadCount++;
          } else {
            _sliceCount++;
          }
          continue;
        }
        _grid = _PixelGrid(
          anchorX,
          anchorY,
          scale * pixelArt.cellFactor,
          ca / (scale * aw),
          -sa / (scale * ah),
          sa / (scale * squash * aw),
          ca / (scale * squash * ah),
          (source.left + bounds.left) / aw,
          (source.top + bounds.top) / ah,
          (source.left + bounds.right) / aw,
          (source.top + bounds.bottom) / ah,
        );
        void push(double u, double v) {
          final su = (source.left + u + halfWidth + 0.001) / aw;
          final sv = (source.top + v + halfHeight + 0.001) / ah;
          _push(u, v, su, sv, anchorX, anchorY, ca, sa, squash, scale, lift,
              depth, color, slide, visibility, rollTransform, shift);
        }

        final l = u0 - padU, r = u1 + padU;
        final t = v0 - padV, b = v1 + padV;
        _reserveQuad();
        push(l, t);
        push(r, t);
        push(r, b);
        if (!_instanced) {
          push(l, t);
          push(r, b);
        }
        push(l, b);
        _grid = null;
        if (ink) {
          _inkQuadCount++;
        } else {
          _sliceCount++;
        }
        continue;
      }

      // Half a row down when shallow: the CPU samples a pixel row at its index,
      // the GPU at its centre (index + 0.5), and at a shallow pitch that half a
      // row is `0.5 / squash` source rows — enough to land a slice on its very
      // edge instead of the row the CPU picks.
      final lift = (z * spacing).roundToDouble() - (shallow ? 0.5 : 0.0);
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
      // A shallow pitch skips the opaque box: its band is the full slice
      // height — the same band for every slice, sampled with the CPU's slope
      // (see [shallow]).
      var vy0 = shallow ? -halfHeight : v0;
      var vy1 = shallow ? halfHeight : v1;
      final svTop = shallow ? source.top / atlasHeight : sv0;
      final svBottom = shallow ? (source.top + height) / atlasHeight : sv1;
      final bandArt = (vy1 - vy0) * squash;
      if (bandArt < minBand) {
        final grow = (minBand - bandArt) / (2 * squash);
        vy0 -= grow;
        vy1 += grow;
      }

      // `StackMotion` slides the whole cross-section: the CPU rasteriser
      // rounds the per-slice offset to whole art pixels before drawing it, so
      // round first and scale the whole pixels afterwards.
      final motionOffset = motion?.offsetAt(z, sliceCount, time);
      final slide = motionOffset == null
          ? Offset.zero
          : Offset(
              motionOffset.dx.roundToDouble() * scale,
              motionOffset.dy.roundToDouble() * scale,
            );

      _reserveQuad();

      // Two triangles: TL, TR, BR and TL, BR, BL. The outline's four shifted
      // copies are the pass's four draws (direction uniform × the `shift`
      // attribute), so a slice is one quad here — the motion slide, which is
      // geometry, stays on the position.
      _push(u0, vy0, su0, svTop, anchorX, anchorY, ca, sa, squash, scale, lift,
          depth, color, slide, visibility, rollTransform, shift);
      _push(u1, vy0, su1, svTop, anchorX, anchorY, ca, sa, squash, scale, lift,
          depth, color, slide, visibility, rollTransform, shift);
      _push(u1, vy1, su1, svBottom, anchorX, anchorY, ca, sa, squash, scale,
          lift, depth, color, slide, visibility, rollTransform, shift);
      if (!_instanced) {
        _push(u0, vy0, su0, svTop, anchorX, anchorY, ca, sa, squash, scale,
            lift, depth, color, slide, visibility, rollTransform, shift);
        _push(u1, vy1, su1, svBottom, anchorX, anchorY, ca, sa, squash, scale,
            lift, depth, color, slide, visibility, rollTransform, shift);
      }
      _push(u0, vy1, su0, svBottom, anchorX, anchorY, ca, sa, squash, scale,
          lift, depth, color, slide, visibility, rollTransform, shift);
      if (ink) {
        _inkQuadCount++;
      } else {
        _sliceCount++;
      }
    }
    _remember(key, start);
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
    Offset slide,
    double visibility,
    _Roll? roll,
    double shift,
  ) {
    final x = anchorX + (u * ca - v * sa) * scale + slide.dx;
    final y = anchorY + ((u * sa + v * ca) * squash - lift) * scale + slide.dy;
    _writeVertex(x, y, su, sv, depth, color, visibility, roll, shift);
  }

  /// Appends one vertex at screen position ([x], [y]) — the `roll` transform
  /// included — with its atlas coordinate, depth, tint and visibility.
  void _writeVertex(
    double x,
    double y,
    double su,
    double sv,
    double depth,
    Color color,
    double visibility,
    _Roll? roll,
    double shift,
  ) {
    final at = _length;
    final artX = x, artY = y;
    if (roll != null) {
      final dx = x - roll.pivotX;
      final dy = y - roll.pivotY;
      x = roll.pivotX + dx * roll.cos - dy * roll.sin;
      y = roll.pivotY + dx * roll.sin + dy * roll.cos;
    }
    if (_instanced) {
      // Preserve each projected corner exactly (including roll and UV bias).
      // TL/TR/BR/BL use four vec4s, then two vec4s for pre-roll positions.
      final pos = at + _corner * 4;
      _vertices[pos] = x;
      _vertices[pos + 1] = y;
      _vertices[pos + 2] = su;
      _vertices[pos + 3] = sv;
      final art = at + 16 + _corner * 2;
      _vertices[art] = artX;
      _vertices[art + 1] = artY;
      if (++_corner < 4) return;
      _corner = 0;
      _vertices[at + 24] = color.r;
      _vertices[at + 25] = color.g;
      _vertices[at + 26] = color.b;
      _vertices[at + 27] = color.a * visibility;
      _vertices[at + 28] = depth;
      _vertices[at + 29] = _cutout;
      _vertices[at + 30] = shift;
      final grid = _grid;
      for (var i = 0; i < 11; i++) {
        _vertices[at + 32 + i] = grid == null ? 0 : grid.values[i];
      }
      _vertices[at + 43] = 0;
      _writePlane(_vertices, at + 44);
      _length += sliceInstanceFloats;
      return;
    }
    _vertices[at + _kColorOffset] = color.r;
    _vertices[at + _kColorOffset + 1] = color.g;
    _vertices[at + _kColorOffset + 2] = color.b;
    // A cut slice carries its visibility in the tint's alpha: the body shader
    // dissolves it on a 4x4 Bayer matrix instead of fading it.
    _vertices[at + _kColorOffset + 3] = color.a * visibility;
    _vertices[at + _kPositionOffset] = x;
    _vertices[at + _kPositionOffset + 1] = y;
    _vertices[at + _kUvOffset] = su;
    _vertices[at + _kUvOffset + 1] = sv;
    _vertices[at + _kDepthOffset] = depth;
    _vertices[at + _kCutOffset] = _cutout;
    _vertices[at + _kShiftOffset] = shift;
    _length = at + _stride;
    _vertices[at + 11] = _grid == null ? 0 : artX;
    final grid = _grid;
    for (var i = 12; i < 24; i++) {
      _vertices[at + i] = grid == null ? 0 : grid.values[i - 12];
    }
    if (grid != null) _vertices[at + 23] = artY;
    _writePlane(_vertices, at + 24);
  }

  /// The screen-space tilt of `roll` about the pivot `rollPivot` of the way up
  /// the body, or `null` when there is none: a 2D effect like the pitch squash,
  /// so the slices, the ink and the shadow all turn together.
  static _Roll? _rollTransform({
    required double roll,
    required double rollPivot,
    required double pivotX,
    required double pivotY,
    required SpriteStack stack,
    required double pitch,
    required double spacing,
    required double scale,
  }) {
    if (roll == 0) return null;
    return _Roll(
      math.cos(roll),
      math.sin(roll),
      pivotX,
      pivotY -
          stack.heightFor(pitch: pitch, spacing: spacing) * scale * rollPivot,
    );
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

/// Rotation of the finished sprite about a screen-space pivot (`roll`).
class _Roll {
  const _Roll(this.cos, this.sin, this.pivotX, this.pivotY);

  final double cos;
  final double sin;
  final double pivotX;
  final double pivotY;
}

/// One slice of a [SpriteStackGroup] as the quad builder sees it: which stack,
/// which slice, where its ground slice centre sits in the parent's art space
/// and how high it is in the shared z order.
class _GroupPiece {
  const _GroupPiece({
    required this.stack,
    required this.slice,
    required this.frame,
    required this.offset,
    required this.partYaw,
    required this.partScale,
    required this.z,
    required this.order,
    required this.visibility,
    required this.inkAllowed,
  });

  /// The stack this slice belongs to: the parent or a child's stack.
  final SpriteStack stack;

  /// Slice index inside [stack].
  final int slice;

  /// Frame of [stack] (already clamped).
  final int frame;

  /// Ground slice centre in the parent's art pixels, from the parent's ground
  /// slice centre — a child's `offset` (or its socket's), the parent's
  /// `StackMotion` offset for a parent slice.
  final Offset offset;

  /// Local rotation of a child, added to the parent's yaw; `0` for the parent.
  final double partYaw;

  /// Scale relative to the parent's `scale`; `1` for the parent.
  final double partScale;

  /// Height in the shared z order: the slice index for the parent,
  /// `elevation + slice * scale` for a child.
  final double z;

  /// Insertion order, the tiebreak for equal heights.
  final int order;

  /// `SliceCut` visibility of a parent slice, `1` for a child.
  final double visibility;

  /// Whether the ink pass inks this slice (`visibility == 1`: a partially
  /// dissolved slice has no ring of its own).
  final bool inkAllowed;
}

// Per-slice affine UV derivatives, bounds and the screen-space art grid.
// Packed as three vec4 attributes after the original vertex fields.
class _PixelGrid {
  _PixelGrid(double x, double y, double scale, double duDx, double dvDx,
      double duDy, double dvDy, double u0, double v0, double u1, double v1)
      : values = [duDx, dvDx, duDy, dvDy, u0, v0, u1, v1, x, y, scale, 0];
  final List<double> values;
}

/// Layout of the 12 vec4s in instance.vert. Entry 43 selects local projection.
const int sliceInstanceFloats = 48;

/// Renderer-only factory. The exported constructor always emits six vertices.
SliceQuadBatch instanceBatch(SpriteStackAtlas atlas, GpuPixelArt mode,
        {bool retain = false, bool tightEffects = false}) =>
    SliceQuadBatch._packed(
        atlas, mode, sliceInstanceFloats, retain, tightEffects);

/// Conservative screen bounds for batching disjoint stencil silhouettes.
/// Read the actual packed corners so roll, motion, groups and ink shifts are
/// covered. Expanded streams keep the per-object fallback.
Rect? instanceBounds(SliceQuadBatch batch, int start) {
  if (!batch._instanced) return null;
  // History uses float offsets. Only cache an exact single range, never
  // a prefix of a group or a span containing later draws.
  final offset = start * sliceInstanceFloats;
  final range = batch._history?.current[offset];
  final exact = range != null && range.end == batch._length;
  if (exact && range.bounds != null) return range.bounds;
  final data = batch._vertices;
  var left = double.infinity, top = double.infinity;
  var right = double.negativeInfinity, bottom = double.negativeInfinity;
  var shift = 0.0;
  for (var i = offset; i < batch._length; i += sliceInstanceFloats) {
    shift = math.max(shift, data[i + 30].abs());
    if (data[i + 43] > 0.5) {
      // Same local rectangle and two screen axes as instance.vert.
      final x0 = data[i], y0 = data[i + 1], x1 = data[i + 2], y1 = data[i + 3];
      final a = data[i + 8],
          b = data[i + 9],
          c = data[i + 10],
          d = data[i + 11];
      final x = data[i + 12], y = data[i + 13];
      left = math.min(
          left, x + math.min(a * x0, a * x1) + math.min(b * y0, b * y1));
      right = math.max(
          right, x + math.max(a * x0, a * x1) + math.max(b * y0, b * y1));
      top = math.min(
          top, y + math.min(c * x0, c * x1) + math.min(d * y0, d * y1));
      bottom = math.max(
          bottom, y + math.max(c * x0, c * x1) + math.max(d * y0, d * y1));
    } else {
      for (var j = i; j < i + 16; j += 4) {
        left = math.min(left, data[j]);
        right = math.max(right, data[j]);
        top = math.min(top, data[j + 1]);
        bottom = math.max(bottom, data[j + 1]);
      }
    }
  }
  // Leave one pixel of slack for float32 projection and rasterization.
  final rect = Rect.fromLTRB(left, top, right, bottom).inflate(shift + 1);
  if (!rect.isFinite) return null;
  if (exact) range.bounds = rect;
  return rect;
}

int streamRevision(SliceQuadBatch batch) => batch._revision;

/// Byte ranges needed to bring a same-sized copy of this batch up to date.
/// Only an exact range hit keeps its original write revision. The ordered
/// history therefore identifies clean spans even for an older buffer slot.
/// Gaps (e.g. groups) are always rewritten. Null requests a full upload.
List<({int start, int end})>? streamPatches(
    SliceQuadBatch batch, int revision) {
  final history = batch._history;
  if (history == null || revision < 0 || revision > batch._revision) {
    return null;
  }
  final patches = <({int start, int end})>[];
  var cursor = 0, changed = 0;
  // Large streams justify more calls. Allow one range per 2 KiB of
  // geometry, with a hard ceiling even for very large crowds.
  final limit = (batch._length ~/ 512).clamp(32, 128);
  bool append(int end) {
    if (end == cursor) return true;
    changed += end - cursor;
    if (changed * 2 >= batch._length || patches.length >= limit) return false;
    patches.add((start: cursor * 4, end: end * 4));
    return true;
  }

  for (final start in history.current.keys) {
    final range = history.current[start]!;
    if (range.writtenAt > revision) continue;
    if (!append(start)) return null;
    cursor = range.end;
  }
  return append(batch._length) ? patches : null;
}

typedef _Plane = ({double x, double y, double constant});
typedef _PlaneEntry = ({
  double worldZ,
  double factor,
  double far,
  double bias,
  _Plane plane,
});

class _Range {
  _Range(this.key, this.end, this.writtenAt);
  final int writtenAt;
  final Record key;
  final int end;
  Rect? bounds;
}

class _History {
  Map<int, _Range> previous = {};
  Map<int, _Range> current = {};

  void advance() {
    final spare = previous..clear();
    previous = current;
    current = spare;
  }
}
