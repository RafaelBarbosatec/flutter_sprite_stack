import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';

/// Floats in the `Cutout` uniform block: `center.xy`, `radius`, `inner`,
/// `fadeOpacity`, `mode`, `style`, `cell` — see `shaders/slice.frag`.
const int kCutoutUniformFloats = 8;

/// Packs the scene cutout into the `Cutout` uniform block of a pass.
///
/// `mode` is 0 for a hole and 1 for a fade; `style` is 0 for the soft gradient
/// and 1 for the pixel Bayer dither; `cell` is the dither cell side in target
/// pixels. With the dither on, the centre snaps to a cell exactly like the
/// core painter does, so both renderers expose the same cells.
///
/// Neutral when the pass has no cutout, although no vertex carries the flag
/// then anyway.
Float32List cutoutUniform({
  SpriteStackCutoutWindow? window,
  SpriteStackSceneCutout? cutout,
}) {
  final center = window?.center ?? ui.Offset.zero;
  final radius = window?.radius ?? 1.0;
  final inner = cutout == null ? 1.0 : 1.0 - cutout.feather;
  final fade = cutout?.fadeOpacity ?? 1.0;
  final fadeMode = cutout?.mode == SpriteStackCutoutMode.fade;
  final mode = fadeMode ? 1.0 : 0.0;
  final pixel = cutout != null &&
      !fadeMode &&
      cutout.style == SpriteStackCutoutStyle.pixel;
  final rawCell = cutout?.pixelSize ?? 1.0;
  final cell = rawCell < 1 ? 1.0 : rawCell.roundToDouble();

  var dx = center.dx;
  var dy = center.dy;
  if (pixel) {
    // Same snapping as the core painter: the grid is anchored to the screen,
    // and the window centre lands on a cell centre.
    dx = (dx / cell).roundToDouble() * cell;
    dy = (dy / cell).roundToDouble() * cell;
  }

  return Float32List.fromList(<double>[
    dx,
    dy,
    radius,
    inner,
    fade,
    mode,
    pixel ? 1.0 : 0.0,
    cell,
  ]);
}
