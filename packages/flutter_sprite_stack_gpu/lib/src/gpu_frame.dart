import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

/// Paints the frames a `SpriteStackGpuRenderer` returns and owns their
/// lifetime.
///
/// Every `render` / `renderScene` call hands back a fresh `ui.Image` that only
/// that frame owns: the renderer does not keep it, and painting it after the
/// next frame replaced it — or freeing it before that frame has actually been
/// drawn — is a crash or a glitch. That dance is the same in every app, so it
/// lives here:
///
/// ```dart
/// SpriteStackGpuFrame(image: _frame, fit: BoxFit.contain),
/// ```
///
/// Hand it a frame each time one is rendered. It paints the image with
/// **nearest filtering and no anti-aliasing** — one target pixel is one art
/// pixel, and bilinear would smear the stepped silhouette into a blur — and
/// frees each image one frame after it stops being shown (after the frame that
/// still painted it has finished) and the last one when the widget is unmounted.
///
/// **Ownership**: the widget takes ownership of every image passed to it. Do
/// not dispose an image yourself after handing it over, and do not keep
/// painting it from another widget.
class SpriteStackGpuFrame extends StatefulWidget {
  const SpriteStackGpuFrame({
    super.key,
    required this.image,
    this.fit = BoxFit.fill,
    this.placeholder,
  });

  /// The frame to paint, or `null` for nothing yet (see [placeholder]).
  final ui.Image? image;

  /// How the frame fills the widget's box. [BoxFit.fill] stretches it, which
  /// is what a square render target in a square box wants anyway; with
  /// [BoxFit.contain] or [BoxFit.cover] the rest of the box stays transparent.
  final BoxFit fit;

  /// Shown instead of the (missing) frame.
  final Widget? placeholder;

  @override
  State<SpriteStackGpuFrame> createState() => _SpriteStackGpuFrameState();
}

class _SpriteStackGpuFrameState extends State<SpriteStackGpuFrame> {
  @override
  void didUpdateWidget(SpriteStackGpuFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget.image;
    if (old != null && old != widget.image) {
      // The old frame may still be in flight for one more paint; free it once
      // that frame is done, not before.
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
  }

  @override
  void dispose() {
    widget.image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = widget.image;
    if (image == null) {
      return widget.placeholder ?? const SizedBox.expand();
    }
    return CustomPaint(
      painter: _GpuFramePainter(image, widget.fit),
      size: Size.infinite,
    );
  }
}

class _GpuFramePainter extends CustomPainter {
  const _GpuFramePainter(this.image, this.fit);

  final ui.Image image;
  final BoxFit fit;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final sourceSize = Size(image.width.toDouble(), image.height.toDouble());
    final fitted = applyBoxFit(fit, sourceSize, size);
    final source = Alignment.center.inscribe(
      fitted.source,
      Offset.zero & sourceSize,
    );
    final destination = Alignment.center.inscribe(
      fitted.destination,
      Offset.zero & size,
    );
    canvas.drawImageRect(
      image,
      source,
      destination,
      Paint()
        ..filterQuality = FilterQuality.none
        ..isAntiAlias = false,
    );
  }

  @override
  bool shouldRepaint(_GpuFramePainter oldDelegate) =>
      oldDelegate.image != image || oldDelegate.fit != fit;
}
