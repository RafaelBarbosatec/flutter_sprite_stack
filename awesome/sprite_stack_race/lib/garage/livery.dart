import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';

/// One paint job offered by the garage.
///
/// The art is recoloured by **hue window**, not by a hard-coded list of RGB
/// values: every pixel whose hue is within [window] of the car's livery hue is
/// rotated to [hue], keeping its own saturation and brightness. That is what
/// makes a single strip yield every shade of the bodywork (highlights, shadow,
/// panel lines) in the new colour, while white, black, glass and tyres stay
/// untouched.
///
/// A marker-based variant is just as valid: paint the swappable pixels in a
/// key colour and pass an exact map to [applyPalette]. The machinery is the
/// same — what changes is how a pixel is selected.
@immutable
class Livery {
  const Livery({
    required this.name,
    required this.hue,
    this.window = 34,
    this.minSaturation = 0.35,
  });

  /// Shown in the garage tooltip.
  final String name;

  /// Target hue, in degrees.
  final double hue;

  /// How far (degrees) from the source hue a pixel may be and still swap.
  final double window;

  /// Pixels below this saturation are greys and are left alone.
  final double minSaturation;

  @override
  bool operator ==(Object other) =>
      other is Livery &&
      other.name == name &&
      other.hue == hue &&
      other.window == window &&
      other.minSaturation == minSaturation;

  @override
  int get hashCode => Object.hash(name, hue, window, minSaturation);
}

/// The paints the garage offers. The original paint is `null` at the call
/// site; these are the swaps.
const List<Livery> liveryOptions = [
  Livery(name: 'Vermelho', hue: 0),
  Livery(name: 'Laranja', hue: 30),
  Livery(name: 'Verde', hue: 130),
  Livery(name: 'Azul', hue: 212),
  Livery(name: 'Roxo', hue: 280),
];

/// [liveryOptions] minus the paint the car already wears.
///
/// A chip that matches the car's own hue would swap the paint for itself — no
/// visible change. The garage leaves it out so no card shows the same colour
/// twice. Hues are compared on the circle, so a red car hides `Vermelho` even
/// when its art sits a few degrees either side of 0.
List<Livery> liveryOptionsFor(double baseHue, {double tolerance = 20}) {
  return [
    for (final livery in liveryOptions)
      if (_shortestHueDelta(livery.hue, baseHue).abs() > tolerance) livery,
  ];
}

/// Recolours every pixel inside the livery hue window.
///
/// [fromHue] is the hue the car's paint has in the source art; [toHue] is the
/// paint the player picked. Returns a **new** [SpriteStack]; the caller keeps
/// ownership of [source] and must dispose it if it is no longer used.
Future<SpriteStack> applyLivery(
  SpriteStack source, {
  required double fromHue,
  required double toHue,
  double window = 34,
  double minSaturation = 0.35,
}) async {
  final data = await source.image.toByteData(
    format: ui.ImageByteFormat.rawRgba,
  );
  if (data == null) return source;

  final pixels = data.buffer.asUint8List(
    data.offsetInBytes,
    data.lengthInBytes,
  );
  for (var i = 0; i < pixels.length; i += 4) {
    if (pixels[i + 3] == 0) continue;

    final r = pixels[i] / 255.0;
    final g = pixels[i + 1] / 255.0;
    final b = pixels[i + 2] / 255.0;
    final hsv = _rgbToHsv(r, g, b);

    if (hsv.saturation < minSaturation || hsv.value < 0.08) continue;
    final offset = _shortestHueDelta(hsv.hue, fromHue);
    if (offset.abs() > window) continue;

    final rgb = _hsvToRgb(
      (toHue + offset + 360) % 360,
      hsv.saturation,
      hsv.value,
    );
    pixels[i] = rgb.$1;
    pixels[i + 1] = rgb.$2;
    pixels[i + 2] = rgb.$3;
  }

  final image = await _imageFromPixels(
    pixels,
    source.image.width,
    source.image.height,
  );
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  if (png == null) return source;

  return SpriteStack.decode(
    png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
    sliceCount: source.sliceCount,
    frameCount: source.frameCount,
  );
}

/// Exact colour-key swap, for art authored with marker colours.
///
/// Keys and values are ARGB ints (`0xAARRGGBB`), the same encoding as
/// `Color.value`. Pixels whose colour is not in [colors] keep their bytes.
Future<SpriteStack> applyPalette(
  SpriteStack source,
  Map<int, int> colors,
) async {
  final data = await source.image.toByteData(
    format: ui.ImageByteFormat.rawRgba,
  );
  if (data == null) return source;

  final pixels = data.buffer.asUint8List(
    data.offsetInBytes,
    data.lengthInBytes,
  );
  for (var i = 0; i < pixels.length; i += 4) {
    final alpha = pixels[i + 3];
    if (alpha == 0) continue;

    final key = (alpha << 24) |
        (pixels[i] << 16) |
        (pixels[i + 1] << 8) |
        pixels[i + 2];
    final replacement = colors[key];
    if (replacement == null) continue;

    pixels[i] = (replacement >> 16) & 0xFF;
    pixels[i + 1] = (replacement >> 8) & 0xFF;
    pixels[i + 2] = replacement & 0xFF;
  }

  final image = await _imageFromPixels(
    pixels,
    source.image.width,
    source.image.height,
  );
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  if (png == null) return source;

  return SpriteStack.decode(
    png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
    sliceCount: source.sliceCount,
    frameCount: source.frameCount,
  );
}

Future<ui.Image> _imageFromPixels(Uint8List pixels, int width, int height) {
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

typedef _Hsv = ({double hue, double saturation, double value});

_Hsv _rgbToHsv(double r, double g, double b) {
  final maxC = math.max(r, math.max(g, b));
  final minC = math.min(r, math.min(g, b));
  final delta = maxC - minC;

  var hue = 0.0;
  if (delta != 0) {
    if (maxC == r) {
      hue = 60 * (((g - b) / delta) % 6);
    } else if (maxC == g) {
      hue = 60 * ((b - r) / delta + 2);
    } else {
      hue = 60 * ((r - g) / delta + 4);
    }
    if (hue < 0) hue += 360;
  }

  return (
    hue: hue,
    saturation: maxC == 0 ? 0.0 : delta / maxC,
    value: maxC,
  );
}

/// [h] in degrees.
(int, int, int) _hsvToRgb(double h, double s, double v) {
  final c = v * s;
  final x = c * (1 - ((h / 60) % 2 - 1).abs());
  final m = v - c;

  double r = 0;
  double g = 0;
  double b = 0;
  if (h < 60) {
    r = c;
    g = x;
  } else if (h < 120) {
    r = x;
    g = c;
  } else if (h < 180) {
    g = c;
    b = x;
  } else if (h < 240) {
    g = x;
    b = c;
  } else if (h < 300) {
    r = x;
    b = c;
  } else {
    r = c;
    b = x;
  }

  return (
    ((r + m) * 255).round().clamp(0, 255),
    ((g + m) * 255).round().clamp(0, 255),
    ((b + m) * 255).round().clamp(0, 255),
  );
}

/// Signed distance between two hues, in degrees, in `(-180, 180]`.
double _shortestHueDelta(double a, double b) {
  var delta = (a - b) % 360;
  if (delta > 180) delta -= 360;
  if (delta <= -180) delta += 360;
  return delta;
}
