import 'dart:collection';
import 'dart:math' as math;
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
///
/// Pass `groups:` to also pack a **union mask** for a [SpriteStackGroup]: the
/// parent's and every visible child's footprint placed at the child's offset,
/// `yaw` and `scale`, rasterised on the parent's art-pixel grid. A group then
/// draws its shadow as one quad ([SliceQuadBatch.addGroupFootprint]) — the same
/// union the CPU composite rasterises, with no darker overlap between casters.
class SpriteStackFootprintAtlas {
  SpriteStackFootprintAtlas._({
    required this.width,
    required this.height,
    required this.padding,
    required Uint8List pixels,
    required Map<SpriteStack, List<Rect>> rects,
    required Map<SpriteStackGroup, List<Rect>> groupRects,
    required Map<SpriteStackGroup, Rect> groupBounds,
  })  : _pixels = pixels,
        _rects = rects,
        _groupRects = groupRects,
        _groupBounds = groupBounds;

  /// Width of the packed mask texture, in pixels.
  final int width;

  /// Height of the packed mask texture, in pixels.
  final int height;

  /// Transparent gap kept between blocks and around the border.
  final int padding;

  final Uint8List _pixels;
  final Map<SpriteStack, List<Rect>> _rects;
  final Map<SpriteStackGroup, List<Rect>> _groupRects;
  final Map<SpriteStackGroup, Rect> _groupBounds;

  /// The packed masks as RGBA bytes (`width * height * 4`): the mask in the
  /// alpha channel, `255` in the colour channels.
  Uint8List get rgbaPixels => _pixels;

  /// Whether [stack] has a mask in this atlas.
  bool contains(SpriteStack stack) => _rects.containsKey(stack);

  /// Whether [group] has a union mask in this atlas (`pack(groups: [...])`).
  bool containsGroup(SpriteStackGroup group) => _groupRects.containsKey(group);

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

  /// The art-space rectangle of [group]'s union mask, in the parent's ground
  /// plane relative to its ground slice centre: `left`/`top` on the parent's
  /// art-pixel grid (negative is left of / above the centre), `width` and
  /// `height` in art pixels. The shadow quad covers exactly this rectangle.
  ///
  /// Throws [ArgumentError] when the group was not packed in this atlas.
  Rect groupBoundsFor(SpriteStackGroup group) {
    final bounds = _groupBounds[group];
    if (bounds == null) {
      throw ArgumentError.value(
        group,
        'group',
        'is not packed in this atlas (pass it to pack(groups: [...]))',
      );
    }
    return bounds;
  }

  /// Pixel rectangle of [group]'s union mask for the parent's [frame]
  /// (clamped). The children's masks are taken at frame 0.
  ///
  /// Throws [ArgumentError] when the group was not packed in this atlas.
  Rect groupRectFor(SpriteStackGroup group, {int frame = 0}) {
    final rects = _groupRects[group];
    if (rects == null) {
      throw ArgumentError.value(
        group,
        'group',
        'is not packed in this atlas (pass it to pack(groups: [...]))',
      );
    }
    final frameIndex = rects.length == 1 ? 0 : frame.clamp(0, rects.length - 1);
    return rects[frameIndex];
  }

  /// [groupRectFor] normalised to `0..1`, ready for a shader's `u, v`.
  Rect groupUvRectFor(SpriteStackGroup group, {int frame = 0}) {
    final rect = groupRectFor(group, frame: frame);
    return Rect.fromLTRB(
      rect.left / width,
      rect.top / height,
      rect.right / width,
      rect.bottom / height,
    );
  }

  /// Packs the footprint mask of every frame of every stack in [stacks].
  ///
  /// [groups] adds a union mask per [SpriteStackGroup], one block per parent
  /// frame (the children's masks at frame 0): the parent's footprint plus each
  /// visible child's, placed by the child's `offset` (or socket), `yaw` and
  /// `scale` on the parent's art-pixel grid. A group whose parent or child has
  /// no readable pixels is a [StateError], like a `fromImage` stack.
  ///
  /// [maxWidth] and [maxHeight] bound the texture; the packed size is the
  /// tight one (`usedWidth + padding` by `usedHeight + padding`), not rounded
  /// up to a power of two. Throws [ArgumentError] for an empty list,
  /// non-positive limits or a negative [padding], and [StateError] when a stack
  /// has no readable pixels (a `fromImage` stack) or when the masks do not fit.
  static SpriteStackFootprintAtlas pack(
    List<SpriteStack> stacks, {
    List<SpriteStackGroup> groups = const <SpriteStackGroup>[],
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
    if (stacks.isEmpty && groups.isEmpty) {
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

    final uniqueGroups = LinkedHashSet<SpriteStackGroup>.identity();
    for (final group in groups) {
      if (!uniqueGroups.add(group)) continue;
      final casters = <SpriteStack>[
        group.stack,
        for (final child in group.children)
          if (child.visible) child.stack,
      ];
      for (final stack in casters) {
        if (stack.footprintMaskFor() != null) continue;
        throw StateError(
          'SpriteStackFootprintAtlas.pack() needs raw pixels; build every '
          'stack of the group with SpriteStack.load() or SpriteStack.decode() '
          'instead of SpriteStack.fromImage().',
        );
      }
      // Rasterise the union on a conservative grid, then crop to the covered
      // pixels: a rotated or scaled child's mask does not end on a whole art
      // pixel and the quad should be the tight box the mask really occupies.
      final grid = _groupMaskBounds(group);
      final gridWidth = grid.width.toInt();
      final gridHeight = grid.height.toInt();
      final masks = <Uint8List>[];
      for (var frame = 0; frame < group.stack.frameCount; frame++) {
        final mask = Uint8List(gridWidth * gridHeight);
        for (var row = 0; row < gridHeight; row++) {
          for (var col = 0; col < gridWidth; col++) {
            if (_groupMaskCovers(group, grid, frame, col, row)) {
              mask[row * gridWidth + col] = 0xFF;
            }
          }
        }
        masks.add(mask);
      }
      var c0 = gridWidth;
      var c1 = -1;
      var r0 = gridHeight;
      var r1 = -1;
      for (final mask in masks) {
        for (var row = 0; row < gridHeight; row++) {
          for (var col = 0; col < gridWidth; col++) {
            if (mask[row * gridWidth + col] == 0) continue;
            if (col < c0) c0 = col;
            if (col > c1) c1 = col;
            if (row < r0) r0 = row;
            if (row > r1) r1 = row;
          }
        }
      }
      final Rect bounds;
      final List<Uint8List> cropped;
      if (c1 < c0 || r1 < r0) {
        // No footprint at all: a single transparent pixel keeps the block
        // non-empty without covering anything.
        bounds = Rect.fromLTWH(grid.left, grid.top, 1, 1);
        cropped = <Uint8List>[for (final _ in masks) Uint8List(1)];
      } else {
        final width = c1 - c0 + 1;
        final height = r1 - r0 + 1;
        bounds = Rect.fromLTWH(
          grid.left + c0,
          grid.top + r0,
          width.toDouble(),
          height.toDouble(),
        );
        cropped = <Uint8List>[];
        for (final mask in masks) {
          final out = Uint8List(width * height);
          for (var row = 0; row < height; row++) {
            for (var col = 0; col < width; col++) {
              out[row * width + col] = mask[(row + r0) * gridWidth + col + c0];
            }
          }
          cropped.add(out);
        }
      }
      final width = bounds.width.toInt();
      final height = bounds.height.toInt();
      if (width + padding * 2 > maxWidth) {
        throw ArgumentError.value(
          width,
          'maxWidth',
          'is smaller than one group mask '
              '($width px + $padding px padding on each side)',
        );
      }
      for (var frame = 0; frame < group.stack.frameCount; frame++) {
        items.add(
          _MaskItem(
            group: group,
            mask: cropped[frame],
            frame: frame,
            width: width,
            height: height,
            bounds: bounds,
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
    final groupRects = <SpriteStackGroup, List<Rect>>{};
    final groupBounds = <SpriteStackGroup, Rect>{};
    for (final item in items) {
      final left = item.rect.left.toInt();
      final top = item.rect.top.toInt();
      final stack = item.stack;
      if (stack != null) {
        final mask = stack.footprintMaskFor(frame: item.frame)!;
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
        (rects[stack] ??= <Rect>[]).add(item.rect);
        continue;
      }
      final group = item.group!;
      final bounds = item.bounds!;
      final mask = item.mask!;
      for (var row = 0; row < item.height; row++) {
        for (var col = 0; col < item.width; col++) {
          if (mask[row * item.width + col] == 0) continue;
          final at = ((top + row) * atlasWidth + left + col) * 4;
          pixels[at] = 0xFF;
          pixels[at + 1] = 0xFF;
          pixels[at + 2] = 0xFF;
          pixels[at + 3] = 0xFF;
        }
      }
      (groupRects[group] ??= <Rect>[]).add(item.rect);
      groupBounds[group] = bounds;
    }

    return SpriteStackFootprintAtlas._(
      width: atlasWidth,
      height: atlasHeight,
      padding: padding,
      pixels: pixels,
      rects: rects,
      groupRects: groupRects,
      groupBounds: groupBounds,
    );
  }

  /// A conservative ground-plane box that contains [group]'s union mask, in
  /// the parent's art pixels from the centre of its ground slice: the parent's
  /// own slice rectangle unioned with every visible child's slice rectangle
  /// placed by its offset, `yaw` and `scale`, rounded out to whole art pixels
  /// with one pixel of slack. The covered pixels are cropped to the tight box
  /// afterwards.
  static Rect _groupMaskBounds(SpriteStackGroup group) {
    final parent = group.stack;
    var minX = -parent.sliceWidth / 2;
    var maxX = parent.sliceWidth / 2;
    var minY = -parent.sliceHeight / 2;
    var maxY = parent.sliceHeight / 2;
    for (final child in group.children) {
      if (!child.visible) continue;
      final socket = child.socket == null ? null : group.sockets[child.socket!];
      final offset = socket?.offset ?? child.offset;
      final scale = child.scale;
      final halfWidth = child.stack.sliceWidth / 2 * scale;
      final halfHeight = child.stack.sliceHeight / 2 * scale;
      final c = math.cos(child.yaw);
      final s = math.sin(child.yaw);
      for (final corner in <Offset>[
        Offset(-halfWidth, -halfHeight),
        Offset(halfWidth, -halfHeight),
        Offset(halfWidth, halfHeight),
        Offset(-halfWidth, halfHeight),
      ]) {
        final x = offset.dx + corner.dx * c - corner.dy * s;
        final y = offset.dy + corner.dx * s + corner.dy * c;
        if (x < minX) minX = x;
        if (x > maxX) maxX = x;
        if (y < minY) minY = y;
        if (y > maxY) maxY = y;
      }
    }
    return Rect.fromLTRB(
      minX.floorToDouble() - 1,
      minY.floorToDouble() - 1,
      maxX.ceilToDouble() + 1,
      maxY.ceilToDouble() + 1,
    );
  }

  /// Whether the group mask's pixel ([col], [row]) is covered: the parent's
  /// mask (at [frame]) or any visible child's (at frame 0), sampled at the
  /// parent art coordinate the output pixel stands for — the same inverse
  /// mapping the core's `_rasterCompositeMask` runs per pixel.
  static bool _groupMaskCovers(
    SpriteStackGroup group,
    Rect bounds,
    int frame,
    int col,
    int row,
  ) {
    final x = bounds.left + col;
    final y = bounds.top + row;
    final parent = group.stack;
    final parentWidth = parent.sliceWidth;
    final parentHeight = parent.sliceHeight;
    final parentP = x + parentWidth / 2;
    final parentQ = y + parentHeight / 2;
    if (parentP >= 0 &&
        parentQ >= 0 &&
        parentP < parentWidth &&
        parentQ < parentHeight) {
      final mask = parent.footprintMaskFor(frame: frame)!;
      if (mask[parentQ.floor() * parentWidth + parentP.floor()] != 0) {
        return true;
      }
    }
    for (final child in group.children) {
      if (!child.visible) continue;
      final socket = child.socket == null ? null : group.sockets[child.socket!];
      final offset = socket?.offset ?? child.offset;
      final du = x - offset.dx;
      final dv = y - offset.dy;
      final c = math.cos(child.yaw);
      final s = math.sin(child.yaw);
      final u = (du * c + dv * s) / child.scale;
      final v = (-du * s + dv * c) / child.scale;
      final width = child.stack.sliceWidth;
      final height = child.stack.sliceHeight;
      final p = u + width / 2;
      final q = v + height / 2;
      if (p < 0 || q < 0 || p >= width || q >= height) continue;
      final mask = child.stack.footprintMaskFor()!;
      if (mask[q.floor() * width + p.floor()] != 0) return true;
    }
    return false;
  }

  @override
  String toString() => 'SpriteStackFootprintAtlas($width x $height, '
      '${_rects.length} stacks, ${_groupRects.length} groups, '
      'padding $padding)';
}

class _MaskItem {
  _MaskItem({
    this.stack,
    this.group,
    this.mask,
    required this.frame,
    required this.width,
    required this.height,
    this.bounds,
  });

  final SpriteStack? stack;
  final SpriteStackGroup? group;

  /// Coverage bytes (`0`/`0xFF`) of a group mask, one per art pixel of
  /// [bounds]; `null` for a stack mask, read straight from the stack.
  final Uint8List? mask;
  final int frame;
  final int width;
  final int height;

  /// Art-space box of a group mask, relative to the parent's ground slice
  /// centre; `null` for a stack mask (always slice-sized).
  final Rect? bounds;
  Rect rect = Rect.zero;
}
