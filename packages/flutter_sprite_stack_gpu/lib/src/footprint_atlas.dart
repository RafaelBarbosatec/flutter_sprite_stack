import 'dart:collection';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';

/// Packs the ground footprint mask of every stack in one texture.
///
/// The CPU scene draws a prop's ground shadow from
/// [SpriteStack.footprintMaskFor] — the union of every cross-section's alpha,
/// one byte per art pixel — which the software rasteriser reads directly. A
/// GPU renderer cannot read that back out of a texture it did not build, so
/// this atlas keeps the masks in one RGBA buffer with the coverage in the
/// **alpha** channel (the input the ink shader already reads as coverage) and
/// hands out one rectangle per `(stack, frame)`.
///
/// Like [SpriteStackAtlas] it packs one block per stack per frame, shelf-packed
/// tallest first, with [padding] transparent pixels between blocks and around
/// the border. Only offsets, sizes and the pixel buffer: there is no `ui.Image`
/// and nothing to dispose — [SpriteStackGpuRenderer] uploads [rgbaPixels]
/// straight into a texture.
class SpriteStackFootprintAtlas {
  SpriteStackFootprintAtlas._({
    required this.width,
    required this.height,
    required this.padding,
    required Uint8List pixels,
    required Map<SpriteStack, List<Rect>> rects,
  })  : _pixels = pixels,
        _rects = rects;

  /// Width of the packed mask texture, in pixels.
  final int width;

  /// Height of the packed mask texture, in pixels.
  final int height;

  /// Transparent gap kept between blocks and around the border.
  final int padding;

  final Uint8List _pixels;
  final Map<SpriteStack, List<Rect>> _rects;

  /// The packed masks as RGBA bytes (`width * height * 4`): the mask in the
  /// alpha channel, `255` in the colour channels.
  Uint8List get rgbaPixels => _pixels;

  /// Whether [stack] has a mask in this atlas.
  bool contains(SpriteStack stack) => _rects.containsKey(stack);

  /// Pixel rectangle of [stack]'s mask for [frame] (clamped like `render`).
  ///
  /// Throws [ArgumentError] when the stack was not packed in this atlas.
  Rect rectFor(SpriteStack stack, {int frame = 0}) {
    final rects = _rects[stack];
    if (rects == null) {
      throw ArgumentError.value(
        stack,
        'stack',
        'is not packed in this atlas',
      );
    }
    final frameIndex = rects.length == 1 ? 0 : frame.clamp(0, rects.length - 1);
    return rects[frameIndex];
  }

  /// [rectFor] normalised to `0..1`, ready for a shader's `u, v`.
  Rect uvRectFor(SpriteStack stack, {int frame = 0}) {
    final rect = rectFor(stack, frame: frame);
    return Rect.fromLTRB(
      rect.left / width,
      rect.top / height,
      rect.right / width,
      rect.bottom / height,
    );
  }

  /// Packs the footprint mask of every frame of every stack in [stacks].
  ///
  /// [maxWidth] and [maxHeight] bound the texture; the packed size is the
  /// tight one (`usedWidth + padding` by `usedHeight + padding`), not rounded
  /// up to a power of two. Throws [ArgumentError] for an empty list,
  /// non-positive limits or a negative [padding], and [StateError] when a stack
  /// has no readable pixels (a `fromImage` stack) or when the masks do not fit.
  static SpriteStackFootprintAtlas pack(
    List<SpriteStack> stacks, {
    int maxWidth = 4096,
    int maxHeight = 4096,
    int padding = 1,
  }) {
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
    final items = <_MaskItem>[];
    for (final stack in stacks) {
      if (!unique.add(stack)) continue;
      if (stack.footprintMaskFor() == null) {
        throw StateError(
          'SpriteStackFootprintAtlas.pack() needs raw pixels; build the stack '
          'with SpriteStack.load() or SpriteStack.decode() instead of '
          'SpriteStack.fromImage().',
        );
      }
      if (stack.sliceWidth + padding * 2 > maxWidth) {
        throw ArgumentError.value(
          stack.sliceWidth,
          'maxWidth',
          'is smaller than one mask of a packed stack '
              '(${stack.sliceWidth} px + $padding px padding on each side)',
        );
      }
      for (var frame = 0; frame < stack.frameCount; frame++) {
        items.add(
          _MaskItem(
            stack: stack,
            frame: frame,
            width: stack.sliceWidth,
            height: stack.sliceHeight,
          ),
        );
      }
    }
    items.sort((a, b) {
      final byHeight = b.height.compareTo(a.height);
      if (byHeight != 0) return byHeight;
      return b.width.compareTo(a.width);
    });

    // Shelf packing, same rule as [SpriteStackAtlas]: fill a row left to
    // right, then start a new row below the tallest block of the previous one.
    var x = padding;
    var y = padding;
    var rowHeight = 0;
    var usedWidth = 0;
    for (final item in items) {
      final widthWithGap = item.width + padding;
      if (x > padding && x + widthWithGap > maxWidth) {
        y += rowHeight + padding;
        x = padding;
        rowHeight = 0;
      }
      item.rect = Rect.fromLTWH(
        x.toDouble(),
        y.toDouble(),
        item.width.toDouble(),
        item.height.toDouble(),
      );
      x += widthWithGap;
      if (item.height > rowHeight) rowHeight = item.height;
      if (x - padding > usedWidth) usedWidth = x - padding;
    }
    final atlasWidth = usedWidth + padding;
    final atlasHeight = y + rowHeight + padding;
    if (atlasWidth > maxWidth) {
      throw StateError(
        'SpriteStackFootprintAtlas.pack(): packed width $atlasWidth exceeds '
        'maxWidth $maxWidth.',
      );
    }
    if (atlasHeight > maxHeight) {
      throw StateError(
        'SpriteStackFootprintAtlas.pack(): packed height $atlasHeight exceeds '
        'maxHeight $maxHeight; raise maxHeight or split the set across atlases.',
      );
    }

    final pixels = Uint8List(atlasWidth * atlasHeight * 4);
    final rects = <SpriteStack, List<Rect>>{};
    for (final item in items) {
      final mask = item.stack.footprintMaskFor(frame: item.frame)!;
      final left = item.rect.left.toInt();
      final top = item.rect.top.toInt();
      for (var row = 0; row < item.height; row++) {
        for (var col = 0; col < item.width; col++) {
          final coverage = mask[row * item.width + col];
          if (coverage == 0) continue;
          final at = ((top + row) * atlasWidth + left + col) * 4;
          // Colour channels stay white so the mask also works as a plain
          // alpha texture; the ink shader only reads `.a`.
          pixels[at] = 0xFF;
          pixels[at + 1] = 0xFF;
          pixels[at + 2] = 0xFF;
          pixels[at + 3] = coverage;
        }
      }
      (rects[item.stack] ??= <Rect>[]).add(item.rect);
    }

    return SpriteStackFootprintAtlas._(
      width: atlasWidth,
      height: atlasHeight,
      padding: padding,
      pixels: pixels,
      rects: rects,
    );
  }

  @override
  String toString() => 'SpriteStackFootprintAtlas($width x $height, '
      '${_rects.length} stacks, padding $padding)';
}

class _MaskItem {
  _MaskItem({
    required this.stack,
    required this.frame,
    required this.width,
    required this.height,
  });

  final SpriteStack stack;
  final int frame;
  final int width;
  final int height;
  Rect rect = Rect.zero;
}
