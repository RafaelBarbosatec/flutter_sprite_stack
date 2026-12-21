import 'dart:typed_data';
import 'dart:ui';

/// Floats per vertex of the textured-ground vertex stream:
///
/// ```
/// r, g, b, a   tint, straight alpha
/// x, y    screen position in pixels, origin top-left
/// u, v    texture coordinates in tile units (1 = one [tileSize])
/// depth   0..1, larger paints in front
/// ```
///
/// The order matches the `in` declarations of `shaders/ground.vert`; the
/// colour comes first so the `vec4` sits at offset 0 and the rest packs with no
/// alignment hole (16 + 8 + 8 + 4 = 36 bytes, the same whether the attributes
/// are laid out sequentially or aligned).
const int kGroundVertexFloats = 9;

/// Vertices emitted per quad: two triangles, no index buffer.
const int kGroundVerticesPerQuad = 6;

/// Builds the vertex stream for the perspective ground texture: screen-space
/// quads that sample one texture, with the texture coordinates of each corner
/// already projected onto the ground plane.
///
/// The sibling of `SolidQuadBatch` (flat colour) and `SliceQuadBatch` (atlas
/// slices). Like them it is a plain float buffer uploaded and drawn by the
/// renderer, and it is unit tested headless — no GPU needed to check that the
/// floor lands on the right texels.
///
/// ```dart
/// final batch = GroundQuadBatch()
///   ..addQuad(
///     const Offset(0, 100), const Offset(200, 100),
///     const Offset(200, 200), const Offset(0, 200),
///     const Offset(0, 0), const Offset(1, 0),
///     const Offset(1, 1), const Offset(0, 1),
///   );
/// ```
class GroundQuadBatch {
  Float32List _vertices = Float32List(0);
  int _length = 0;
  int _vertexCount = 0;

  /// Number of vertices written so far.
  int get vertexCount => _vertexCount;

  /// Number of triangles written so far.
  int get triangleCount => _vertexCount ~/ 3;

  /// Whether nothing has been written yet.
  bool get isEmpty => _vertexCount == 0;

  /// The vertex stream written so far: [vertexCount] vertices of
  /// [kGroundVertexFloats] floats each. A view, not a copy.
  Float32List get vertices => Float32List.sublistView(_vertices, 0, _length);

  /// Forgets everything written so far, keeping the backing buffer.
  void clear() {
    _length = 0;
    _vertexCount = 0;
  }

  /// Adds the quad `a`–`b`–`c`–`d` (in ring order) with the texture coordinates
  /// [uvA], [uvB], [uvC], [uvD] — in tile units — tinted by [color] at [depth].
  ///
  /// The tint multiplies the sampled texel; the default white leaves the
  /// texture untouched.
  void addQuad(
    Offset a,
    Offset b,
    Offset c,
    Offset d,
    Offset uvA,
    Offset uvB,
    Offset uvC,
    Offset uvD, {
    Color color = const Color(0xFFFFFFFF),
    double depth = 0,
  }) {
    _ensure(_length + kGroundVerticesPerQuad * kGroundVertexFloats);
    _push(a, uvA, color, depth);
    _push(b, uvB, color, depth);
    _push(c, uvC, color, depth);
    _push(a, uvA, color, depth);
    _push(c, uvC, color, depth);
    _push(d, uvD, color, depth);
  }

  void _push(Offset point, Offset uv, Color color, double depth) {
    final at = _length;
    _vertices[at] = color.r;
    _vertices[at + 1] = color.g;
    _vertices[at + 2] = color.b;
    _vertices[at + 3] = color.a;
    _vertices[at + 4] = point.dx;
    _vertices[at + 5] = point.dy;
    _vertices[at + 6] = uv.dx;
    _vertices[at + 7] = uv.dy;
    _vertices[at + 8] = depth;
    _length = at + kGroundVertexFloats;
    _vertexCount++;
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
