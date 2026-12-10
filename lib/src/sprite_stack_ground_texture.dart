import 'dart:typed_data';
import 'dart:ui' as ui;

/// A texture for a painted ground plane, in one of two flavours.
///
/// The same object feeds both modes of `SpriteStackGround.textureMode`:
///
/// * **Mosaic** ([ui.Image] not required) — the colour is sampled once per
///   ground cell from [colorAt]. Exact by construction, blocky by design, and
///   it costs one lookup per visible cell.
/// * **Perspective** (needs [image]) — the whole plane is drawn as one
///   subdivided mesh, and every vertex carries the texel under its world
///   position, so the floor is perspective-correct without a cell grid. Detail
///   is limited by the image, not by `cellSize`, and it is one draw call instead
///   of thousands.
///
/// Build it from a decoded image with [SpriteStackGroundTexture.decode], which
/// keeps the [image] *and* copies the pixels once so both modes work. The raw
/// constructor takes straight-alpha RGBA and serves the mosaic only.
///
/// ```dart
/// final asphalt = await SpriteStackGroundTexture.decode(
///   asphaltImage,
///   tileSize: 384, // one tile covers 384 x 384 world units
/// );
/// ```
class SpriteStackGroundTexture {
  /// Builds a texture from raw straight-alpha RGBA bytes.
  ///
  /// [rgba] holds `width * height * 4` bytes, row-major, starting at the
  /// top-left pixel. Pass an empty buffer when you only need [image]: [colorAt]
  /// then returns `null`, so the mosaic mode cannot use it.
  SpriteStackGroundTexture({
    required this.width,
    required this.height,
    required Uint8List rgba,
    this.image,
    this.tileSize = 100,
    this.offset = ui.Offset.zero,
    this.repeat = true,
    this.filterQuality = ui.FilterQuality.low,
  })  : assert(width > 0, 'width must be greater than 0'),
        assert(height > 0, 'height must be greater than 0'),
        assert(
          rgba.isEmpty || rgba.length >= width * height * 4,
          'rgba needs width * height * 4 bytes',
        ),
        _rgba = rgba;

  /// Builds a texture from a decoded [ui.Image], for the perspective mode.
  ///
  /// For both modes at once, prefer [decode]: it also copies the pixels.
  SpriteStackGroundTexture.image(
    ui.Image image, {
    double tileSize = 100,
    ui.Offset offset = ui.Offset.zero,
    bool repeat = true,
    ui.FilterQuality filterQuality = ui.FilterQuality.low,
  }) : this(
          width: image.width,
          height: image.height,
          rgba: Uint8List(0),
          image: image,
          tileSize: tileSize,
          offset: offset,
          repeat: repeat,
          filterQuality: filterQuality,
        );

  /// Reads [image] into a texture, for both modes.
  ///
  /// The pixels are copied once, at load time, so mosaic painting stays
  /// synchronous; [image] is kept for the perspective mode. Straight alpha is
  /// requested when the engine supports it, so partially transparent texels
  /// keep their colour.
  static Future<SpriteStackGroundTexture> decode(
    ui.Image image, {
    double tileSize = 100,
    ui.Offset offset = ui.Offset.zero,
    bool repeat = true,
    ui.FilterQuality filterQuality = ui.FilterQuality.low,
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
      image: image,
      tileSize: tileSize,
      offset: offset,
      repeat: repeat,
      filterQuality: filterQuality,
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

  /// Whether the image tiles past its edges.
  ///
  /// In the mosaic mode, `false` makes [colorAt] return `null` outside the
  /// image; in the perspective mode it switches the shader to `decal`, so the
  /// floor's own colour shows through.
  final bool repeat;

  /// Sampling used by the perspective mode.
  ///
  /// [ui.FilterQuality.none] keeps hard pixel edges (the pixel-art look);
  /// [ui.FilterQuality.low] smooths bilinearly but has no mipmaps, so a floor
  /// seen at a grazing angle shimmers in the distance;
  /// [ui.FilterQuality.medium] adds mipmaps and is the safer choice for a large
  /// map.
  final ui.FilterQuality filterQuality;

  /// The decoded image, when this texture can drive the perspective mode.
  final ui.Image? image;

  final Uint8List _rgba;

  /// Colour of the texel under the world position ([x], [y]), or `null` when
  /// the texel is fully transparent, outside a non-repeating texture, or when
  /// this texture has no pixel buffer (built from an image only).
  ///
  /// A `null` lets the caller fall through to the checker or the base fill,
  /// which makes it possible to punch holes in a texture.
  ui.Color? colorAt(double x, double y) {
    if (tileSize <= 0 || _rgba.isEmpty) return null;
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
      'tileSize: $tileSize, repeat: $repeat, '
      '${image == null ? 'mosaic only' : 'mosaic + perspective'})';
}
