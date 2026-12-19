import 'dart:typed_data';
import 'dart:ui';

/// Floats per vertex of the solid (untextured) vertex stream:
///
/// ```
/// r, g, b, a   vertex colour, straight alpha
/// x, y    screen position in pixels, origin top-left
/// depth   0..1, larger paints in front
/// ```
///
/// The order matches the `in` declarations of `shaders/solid.vert`; the
/// colour comes first so the `vec4` sits at offset 0 and the stream is the
/// same 28 bytes whether the shader layout packs attributes sequentially or
/// aligns them.
///
/// The fragment shader passes the colour through, so a vertex stream of these
/// carries flat-coloured geometry such as the sky gradient and the ground
/// cells.
const int kSolidVertexFloats = 7;

/// Vertices emitted per quad: two triangles, no index buffer.
const int kSolidVerticesPerQuad = 6;

/// Builds the vertex stream for flat-coloured geometry (the backdrop: sky and
/// ground).
///
/// The sibling of `SliceQuadBatch`: that one samples the atlas, this one only
/// interpolates a colour per vertex, which is all the sky gradient and the
/// ground cells need. Both are plain float buffers uploaded and drawn by the
/// renderer, and both are unit tested headless.
///
/// ```dart
/// final batch = SolidQuadBatch()
///   ..addRect(const Rect.fromLTWH(0, 0, 200, 100), const Color(0xFF22384F),
///       depth: 0);
/// ```
class SolidQuadBatch {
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
  /// [kSolidVertexFloats] floats each. A view, not a copy.
  Float32List get vertices => Float32List.sublistView(_vertices, 0, _length);

  /// Forgets everything written so far, keeping the backing buffer.
  void clear() {
    _length = 0;
    _vertexCount = 0;
  }

  /// Adds one triangle with a single [color] at [depth].
  void addTriangle(Offset a, Offset b, Offset c, Color color,
      {double depth = 0}) {
    _ensure(_length + 3 * kSolidVertexFloats);
    _push(a, color, depth);
    _push(b, color, depth);
    _push(c, color, depth);
  }

  /// Adds the quad `a`–`b`–`c`–`d` (in ring order) in one [color] at [depth].
  void addQuad(
    Offset a,
    Offset b,
    Offset c,
    Offset d,
    Color color, {
    double depth = 0,
  }) {
    _ensure(_length + kSolidVerticesPerQuad * kSolidVertexFloats);
    _push(a, color, depth);
    _push(b, color, depth);
    _push(c, color, depth);
    _push(a, color, depth);
    _push(c, color, depth);
    _push(d, color, depth);
  }

  /// Adds an axis-aligned rectangle in one [color] at [depth].
  void addRect(Rect rect, Color color, {double depth = 0}) {
    addQuad(
      rect.topLeft,
      rect.topRight,
      rect.bottomRight,
      rect.bottomLeft,
      color,
      depth: depth,
    );
  }

  /// Adds a vertical gradient from [topColor] to [bottomColor] between [top]
  /// and [bottom] screen y, covering [left]..[right].
  ///
  /// The colours are interpolated across the tri's vertices, so the result is
  /// the same linear ramp `Gradient.linear(Offset(0, top), Offset(0, bottom),
  /// [topColor, bottomColor])` paints on a `Canvas`.
  void addVerticalGradient({
    required double left,
    required double right,
    required double top,
    required double bottom,
    required Color topColor,
    required Color bottomColor,
    double depth = 0,
  }) {
    _ensure(_length + kSolidVerticesPerQuad * kSolidVertexFloats);
    final tl = Offset(left, top);
    final tr = Offset(right, top);
    final br = Offset(right, bottom);
    final bl = Offset(left, bottom);
    _push(tl, topColor, depth);
    _push(tr, topColor, depth);
    _push(br, bottomColor, depth);
    _push(tl, topColor, depth);
    _push(br, bottomColor, depth);
    _push(bl, bottomColor, depth);
  }

  /// Adds a convex polygon as a triangle fan in one [color] at [depth].
  void addPolygon(List<Offset> points, Color color, {double depth = 0}) {
    if (points.length < 3) return;
    _ensure(_length + (points.length - 2) * 3 * kSolidVertexFloats);
    final first = points[0];
    for (var i = 1; i < points.length - 1; i++) {
      _push(first, color, depth);
      _push(points[i], color, depth);
      _push(points[i + 1], color, depth);
    }
  }

  void _push(Offset point, Color color, double depth) {
    final at = _length;
    _vertices[at] = color.r;
    _vertices[at + 1] = color.g;
    _vertices[at + 2] = color.b;
    _vertices[at + 3] = color.a;
    _vertices[at + 4] = point.dx;
    _vertices[at + 5] = point.dy;
    _vertices[at + 6] = depth;
    _length = at + kSolidVertexFloats;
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
