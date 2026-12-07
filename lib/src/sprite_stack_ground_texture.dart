import 'dart:typed_data';
import 'dart:ui' as ui;

/// A raster image sampled **once per ground cell**, producing a mosaic floor.
///
/// Projected ground cells are filled with a flat colour: the rasteriser
/// interpolates a quad affinely, so a texture stretched over one cell would
/// swim with the perspective. Sampling the image at the cell centre sidesteps
/// that entirely — each cell is still a single colour, so it is exact by
/// construction and costs one lookup per visible cell, no shader and no
/// subdivision.
///
/// The result is deliberately blocky: at [tileSize] 100 with `cellSize` 20 you
/// get five texture pixels across each tile, which reads as pixel art in the
/// same language as the sprite stacks. For smooth, perspective-correct texture,
/// see the roadmap entry on a textured ground pass.
///
/// ```dart
/// final texture = await SpriteStackGroundTexture.decode(
///   asphaltImage,
///   tileSize: 200, // one image tile covers 200 x 200 world units
/// );
///
/// SpriteStackGround(
///   extent: 2400,
///   cellSize: 20,
///   texture: texture,
///   fill: const Color(0xFF1B1F26), // shows through transparent texels
/// )
/// ```
class SpriteStackGroundTexture {
  /// Builds a texture from raw straight-alpha RGBA bytes.
  ///
  /// [rgba] holds `width * height * 4` bytes, row-major, starting at the
  /// top-left pixel. Use [decode] to build one from a [ui.Image].
  SpriteStackGroundTexture({
    required this.width,
    required this.height,
    required Uint8List rgba,
    this.tileSize = 100,
    this.offset = ui.Offset.zero,
    this.repeat = true,
  })  : assert(width > 0, 'width must be greater than 0'),
        assert(height > 0, 'height must be greater than 0'),
        assert(
          rgba.length >= width * height * 4,
          'rgba needs width * height * 4 bytes',
        ),
        _rgba = rgba;

  /// Reads [image] into a texture.
  ///
  /// The pixels are copied once, at load time, so painting stays synchronous.
  /// Straight alpha is requested when the engine supports it, so partially
  /// transparent texels keep their colour.
  static Future<SpriteStackGroundTexture> decode(
    ui.Image image, {
    double tileSize = 100,
    ui.Offset offset = ui.Offset.zero,
    bool repeat = true,
  }) async {
    ByteData? data;
    try {
      data = await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
    } on Object {
      data = null;
    }
    data ??= await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (data == null) {
      throw StateError('Could not read the pixels of the ground texture');
    }
    return SpriteStackGroundTexture(
      width: image.width,
      height: image.height,
      rgba: data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      tileSize: tileSize,
      offset: offset,
      repeat: repeat,
    );
  }

  /// Texture width in pixels.
  final int width;

  /// Texture height in pixels.
  final int height;

  /// Size of one tile in world units: the image covers a [tileSize] square and
  /// then repeats (or stops, when [repeat] is `false`).
  final double tileSize;

  /// World position of the tile's top-left corner.
  ///
  /// `+x` in the world maps to the image's columns and `+y` to its rows.
  final ui.Offset offset;

  /// Whether the image tiles past its edges. When `false`, [colorAt] returns
  /// `null` outside the image, so the floor's own colour shows there.
  final bool repeat;

  final Uint8List _rgba;

  /// Colour of the texel under the world position ([x], [y]), or `null` when
  /// the texel is fully transparent or outside a non-repeating texture.
  ///
  /// A `null` lets the caller fall through to the checker or the base fill,
  /// which makes it possible to punch holes in a texture.
  ui.Color? colorAt(double x, double y) {
    if (tileSize <= 0) return null;
    var px = ((x - offset.dx) / tileSize * width).floor();
    var py = ((y - offset.dy) / tileSize * height).floor();
    if (repeat) {
      px %= width;
      if (px < 0) px += width;
      py %= height;
      if (py < 0) py += height;
    } else if (px < 0 || py < 0 || px >= width || py >= height) {
      return null;
    }
    final index = (py * width + px) * 4;
    final alpha = _rgba[index + 3];
    if (alpha == 0) return null;
    return ui.Color.fromARGB(
      alpha,
      _rgba[index],
      _rgba[index + 1],
      _rgba[index + 2],
    );
  }

  @override
  String toString() => 'SpriteStackGroundTexture(${width}x$height, '
      'tileSize: $tileSize, repeat: $repeat)';
}
