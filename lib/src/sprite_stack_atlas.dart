import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'sprite_stack.dart';

/// Packs several [SpriteStack] strips into one texture.
///
/// A stack is a wide strip (`sliceCount * sliceWidth` pixels), and a scene with
/// a few dozen props ends up with a few dozen textures — one upload, one
/// sampler bind and one draw call each. This class lays every cross-section of
/// every stack out in a single atlas, so a renderer can draw the whole set in
/// one batched call (one quad per slice, each with its own source rectangle).
///
/// Slices are packed **individually**, not strip by strip, so a strip wider
/// than [maxWidth] still fits: the 70-slice grandstand (8400 px of strip) is 70
/// rectangles like any other.
///
/// It is data only: no engine, no shader, no platform channel. The result is a
/// [ui.Image] that can be drawn with `Canvas.drawImageRect` / `drawAtlas`, and
/// the RGBA buffer a GPU renderer uploads as a texture. Only stacks built with
/// [SpriteStack.load] or [SpriteStack.decode] can be packed — the pixels of a
/// `fromImage` stack can only be read asynchronously.
///
/// ```dart
/// final atlas = await SpriteStackAtlas.pack(stacks, maxWidth: 4096);
/// final rect = atlas.sliceRect(car, slice: 7, frame: 0);
/// canvas.drawImageRect(
///   atlas.image,
///   rect,
///   destination,
///   Paint()
///     ..filterQuality = FilterQuality.none
///     ..isAntiAlias = false,
/// );
/// ```
class SpriteStackAtlas {
  SpriteStackAtlas._({
    required this.width,
    required this.height,
    required this.padding,
    required ui.Image image,
    required Uint8List pixels,
    required Map<SpriteStack, List<ui.Rect>> rects,
  })  : _image = image,
        _pixels = pixels,
        _rects = rects;

  /// Width of the atlas image, in pixels.
  final int width;

  /// Height of the atlas image, in pixels.
  final int height;

  /// Transparent gap kept between packed slices and around the border.
  final int padding;

  ui.Image _image;
  final Uint8List _pixels;
  final Map<SpriteStack, List<ui.Rect>> _rects;

  /// The packed texture.
  ui.Image get image => _image;

  /// The atlas RGBA buffer (`width * height * 4` bytes), row-major, the same
  /// bytes [image] was decoded from. Treat it as read-only.
  Uint8List get rgbaPixels => _pixels;

  /// Whether [stack] was packed into this atlas.
  bool contains(SpriteStack stack) => _rects.containsKey(stack);

  /// Where the cross-section [slice] of [frame] of [stack] lives in the atlas,
  /// in atlas pixels (origin top-left, source-image coordinates).
  ///
  /// [frame] is clamped like [SpriteStack.render]; [slice] out of range throws
  /// a [RangeError]. Throws an [ArgumentError] when [stack] was not packed.
  ui.Rect sliceRect(SpriteStack stack, {required int slice, int frame = 0}) {
    final rects = _rects[stack];
    if (rects == null) {
      throw ArgumentError.value(
        stack,
        'stack',
        'is not packed in this atlas',
      );
    }
    if (slice < 0 || slice >= stack.sliceCount) {
      throw RangeError.range(slice, 0, stack.sliceCount - 1, 'slice');
    }
    final frameIndex =
        stack.frameCount == 1 ? 0 : frame.clamp(0, stack.frameCount - 1);
    return rects[frameIndex * stack.sliceCount + slice];
  }

  /// Releases the atlas texture. The rects and pixel buffer stay readable.
  void dispose() {
    _image.dispose();
  }

  @override
  String toString() => 'SpriteStackAtlas(${width}x$height, '
      '${_rects.length} stacks, padding $padding)';

  /// Packs [stacks] into one atlas.
  ///
  /// Every cross-section of every frame of every stack gets its own rectangle,
  /// separated by [padding] transparent pixels (which also keeps a bilinear
  /// sampler from bleeding one slice into the next). Stacks are packed tallest
  /// slices first; no rotation or trimming is applied, so a slice keeps its
  /// full `sliceWidth × sliceHeight` box.
  ///
  /// [maxWidth] is the widest atlas the target accepts (4096 is the usual
  /// mobile/web cap) and [maxHeight] the tallest; when the packed result does
  /// not fit, a [StateError] is thrown — raise a bound or split the set.
  ///
  /// A stack repeated in [stacks] is packed once. A stack with no readable
  /// pixels (built with [SpriteStack.fromImage]) violates the contract of this
  /// method and throws a [StateError].
  static Future<SpriteStackAtlas> pack(
    List<SpriteStack> stacks, {
    int maxWidth = 4096,
    int maxHeight = 4096,
    int padding = 1,
  }) async {
    if (maxWidth <= 0) {
      throw ArgumentError.value(maxWidth, 'maxWidth', 'must be greater than 0');
    }
    if (maxHeight <= 0) {
      throw ArgumentError.value(
        maxHeight,
        'maxHeight',
        'must be greater than 0',
      );
    }
    if (padding < 0) {
      throw ArgumentError.value(padding, 'padding', 'must not be negative');
    }
    if (stacks.isEmpty) {
      throw ArgumentError.value(stacks, 'stacks', 'must not be empty');
    }

    final unique = LinkedHashSet<SpriteStack>.identity();
    for (final stack in stacks) {
      if (stack.rgbaPixels == null) {
        throw StateError(
          'SpriteStackAtlas.pack() needs raw pixels; build the stack with '
          'SpriteStack.load() or SpriteStack.decode() instead of '
          'SpriteStack.fromImage().',
        );
      }
      unique.add(stack);
    }

    // One item per slice per frame. Sorting tallest first keeps a shelf packed
    // tight; width breaks ties so wide slices land together.
    final items = <_AtlasItem>[];
    for (final stack in unique) {
      if (stack.sliceWidth + padding * 2 > maxWidth) {
        throw ArgumentError.value(
          stack.sliceWidth,
          'maxWidth',
          'is smaller than one slice of a packed stack '
              '(${stack.sliceWidth} px + $padding px padding on each side)',
        );
      }
      for (var frame = 0; frame < stack.frameCount; frame++) {
        for (var slice = 0; slice < stack.sliceCount; slice++) {
          items.add(
            _AtlasItem(
              stack: stack,
              frame: frame,
              slice: slice,
              width: stack.sliceWidth,
              height: stack.sliceHeight,
            ),
          );
        }
      }
    }
    items.sort((a, b) {
      final byHeight = b.height.compareTo(a.height);
      if (byHeight != 0) return byHeight;
      return b.width.compareTo(a.width);
    });

    // Shelf packing: fill a row left to right, then start a new row below the
    // tallest slice of the previous one.
    var x = padding;
    var y = padding;
    var rowHeight = 0;
    var usedWidth = 0;
    final rects = <SpriteStack, List<ui.Rect>>{};
    for (final item in items) {
      final widthWithGap = item.width + padding;
      if (x > padding && x + widthWithGap > maxWidth) {
        y += rowHeight + padding;
        x = padding;
        rowHeight = 0;
      }
      final rect = ui.Rect.fromLTWH(
        x.toDouble(),
        y.toDouble(),
        item.width.toDouble(),
        item.height.toDouble(),
      );
      item.rect = rect;
      (rects[item.stack] ??= List<ui.Rect>.filled(
        item.stack.frameCount * item.stack.sliceCount,
        ui.Rect.zero,
      ))[item.frame * item.stack.sliceCount + item.slice] = rect;
      x += widthWithGap;
      if (item.height > rowHeight) rowHeight = item.height;
      if (x - padding > usedWidth) usedWidth = x - padding;
    }
    final atlasWidth = usedWidth + padding;
    final atlasHeight = y + rowHeight + padding;
    if (atlasWidth > maxWidth) {
      throw StateError(
        'SpriteStackAtlas.pack(): packed width $atlasWidth exceeds maxWidth '
        '$maxWidth.',
      );
    }
    if (atlasHeight > maxHeight) {
      throw StateError(
        'SpriteStackAtlas.pack(): packed height $atlasHeight exceeds maxHeight '
        '$maxHeight; raise maxHeight or split the set across atlases.',
      );
    }

    final pixels = Uint8List(atlasWidth * atlasHeight * 4);
    for (final item in items) {
      final source = item.stack.rgbaPixels!;
      final stripWidth = item.stack.sliceCount * item.stack.sliceWidth;
      final sliceHeight = item.stack.sliceHeight;
      final left = item.rect.left.toInt();
      final top = item.rect.top.toInt();
      final byteCount = item.width * 4;
      for (var row = 0; row < sliceHeight; row++) {
        final sourceOffset = ((item.frame * sliceHeight + row) * stripWidth +
                item.slice * item.width) *
            4;
        final targetOffset = ((top + row) * atlasWidth + left) * 4;
        pixels.setRange(
          targetOffset,
          targetOffset + byteCount,
          source,
          sourceOffset,
        );
      }
    }

    final image = await _decodeRgba(pixels, atlasWidth, atlasHeight);
    return SpriteStackAtlas._(
      width: atlasWidth,
      height: atlasHeight,
      padding: padding,
      image: image,
      pixels: pixels,
      rects: rects,
    );
  }
}

class _AtlasItem {
  _AtlasItem({
    required this.stack,
    required this.frame,
    required this.slice,
    required this.width,
    required this.height,
  });

  final SpriteStack stack;
  final int frame;
  final int slice;
  final int width;
  final int height;
  ui.Rect rect = ui.Rect.zero;
}

Future<ui.Image> _decodeRgba(Uint8List pixels, int width, int height) {
  final completer = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    pixels,
    width,
    height,
    ui.PixelFormat.rgba8888,
    completer.complete,
  );
  return completer.future;
}
