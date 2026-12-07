import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset;

/// A 2D projective transform, stored as a 3×3 matrix.
///
/// This is the piece that makes a *single* quad enough for a textured ground.
/// A plane under a pinhole camera does not project affinely — the far side is
/// compressed and the near side stretched. A homography describes the whole
/// mapping in one matrix, so the GPU can divide by depth per pixel instead of
/// interpolating linearly between vertices (which is what makes a stretched
/// texture swim).
///
/// Points are homogeneous: `(x, y)` maps to `(X/W, Y/W)` where
///
/// ```text
/// X = m00·x + m01·y + m02
/// Y = m10·x + m11·y + m12
/// W = m20·x + m21·y + m22
/// ```
///
/// [toMatrix4] converts it to the column-major 4×4 layout `ui.ImageShader`
/// expects, with the perspective terms in `W`.
class SpriteStackHomography {
  const SpriteStackHomography(
    this.m00,
    this.m01,
    this.m02,
    this.m10,
    this.m11,
    this.m12,
    this.m20,
    this.m21,
    this.m22,
  );

  final double m00;
  final double m01;
  final double m02;
  final double m10;
  final double m11;
  final double m12;
  final double m20;
  final double m21;
  final double m22;

  /// Maps `(x, y)` through the transform.
  ///
  /// Infinite when `W` is zero, which for a ground projection means "on the
  /// horizon" — the point has no screen position.
  Offset apply(double x, double y) {
    final w = m20 * x + m21 * y + m22;
    if (w == 0) return const Offset(double.infinity, double.infinity);
    final inverse = 1 / w;
    return Offset(
      (m00 * x + m01 * y + m02) * inverse,
      (m10 * x + m11 * y + m12) * inverse,
    );
  }

  /// The inverse transform, or `null` when the matrix is singular.
  SpriteStackHomography? inverse() {
    final a = m00, b = m01, c = m02;
    final d = m10, e = m11, f = m12;
    final g = m20, h = m21, i = m22;

    final determinant =
        a * (e * i - f * h) - b * (d * i - f * g) + c * (d * h - e * g);
    if (determinant.abs() < 1e-12) return null;
    final s = 1 / determinant;

    return SpriteStackHomography(
      (e * i - f * h) * s,
      (c * h - b * i) * s,
      (b * f - c * e) * s,
      (f * g - d * i) * s,
      (a * i - c * g) * s,
      (c * d - a * f) * s,
      (d * h - e * g) * s,
      (b * g - a * h) * s,
      (a * e - b * d) * s,
    );
  }

  /// The composition `this ∘ other`: applies [other] first, then this.
  SpriteStackHomography multiplied(SpriteStackHomography other) {
    return SpriteStackHomography(
      m00 * other.m00 + m01 * other.m10 + m02 * other.m20,
      m00 * other.m01 + m01 * other.m11 + m02 * other.m21,
      m00 * other.m02 + m01 * other.m12 + m02 * other.m22,
      m10 * other.m00 + m11 * other.m10 + m12 * other.m20,
      m10 * other.m01 + m11 * other.m11 + m12 * other.m21,
      m10 * other.m02 + m11 * other.m12 + m12 * other.m22,
      m20 * other.m00 + m21 * other.m10 + m22 * other.m20,
      m20 * other.m01 + m21 * other.m11 + m22 * other.m21,
      m20 * other.m02 + m21 * other.m12 + m22 * other.m22,
    );
  }

  /// Column-major 4×4 storage for `ui.ImageShader`.
  ///
  /// The shader expects a transform from the local canvas space into the
  /// image's pixel space, and it divides by `w` per pixel — that division is
  /// precisely what makes this perspective-correct.
  ///
  /// The result is **normalised to a largest term of 1**. A homography is only
  /// defined up to scale, and the terms of a screen → texel map are tiny
  /// (`1e-6`-ish) because they divide by a large depth constant. The shader
  /// inverts this matrix in 32-bit floats, and at that scale the determinant
  /// disappears into cancellation — the shader then has no usable matrix and
  /// paints nothing. Scaling keeps the mapping identical (one scalar factor
  /// cancels in `X/W`) and puts the inverse back in range.
  Float64List toMatrix4() {
    final largest = <double>[
      m00, m01, m02, //
      m10, m11, m12, //
      m20, m21, m22, //
    ].map((value) => value.abs()).reduce(math.max);
    final scale = largest > 1e-12 ? 1 / largest : 1.0;
    return Float64List.fromList(<double>[
      m00 * scale, m10 * scale, 0, m20 * scale, //
      m01 * scale, m11 * scale, 0, m21 * scale, //
      0, 0, 1, 0, //
      m02 * scale, m12 * scale, 0, m22 * scale, //
    ]);
  }

  @override
  String toString() => 'SpriteStackHomography([$m00, $m01, $m02] '
      '[$m10, $m11, $m12] [$m20, $m21, $m22])';
}
