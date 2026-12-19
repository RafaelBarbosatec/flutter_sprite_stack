# flutter_sprite_stack_gpu

A [Flutter GPU](https://github.com/flutter/flutter/blob/main/docs/engine/impeller/Flutter-GPU.md) (`flutter_gpu`)
renderer for [`flutter_sprite_stack`](https://github.com/RafaelBarbosatec/flutter_sprite_stack).
It lives in the `packages/` folder of the core repository and depends on the
core through a path dependency.

The core package rasterises every slice on the CPU, pixel by pixel — perfect for a
handful of props and for the web, but O(props × pixels × slices) in Dart per
frame. This package is the other half of the split described in
[the strategy doc](../../docs/strategy/core-and-gpu.md): the 3D scene and the
many-props path.

> **Status: 0.1 — first light.** `flutter_gpu` is an early preview (Impeller
> only, no web, unstable API), so this package is 0.x too. The CPU geometry half
> is unit tested headless; the GPU half compiles and follows the Flutter 3.41
> `flutter_gpu` API but has **not been measured on a device in CI** — run it on
> a device and tell us what the frame time looks like.

## What it does

- **One atlas texture** for the whole set (`SpriteStackAtlas.pack` from the core).
- **One vertex buffer, one draw call** per frame: every drawn cross-section of
  every stack becomes a screen-space quad (`x, y, u, v, depth`).
- **Depth instead of sorting**: each slice's depth comes from its lift, and
  each stack gets a depth band from the painter order, so a chassis and its
  steering wheels or two neighbouring props occlude each other at slice
  granularity — no per-pixel loop in Dart.
- **Nearest sampling**: the fragment shader discards transparent texels, the
  sampler uses nearest filtering, so slices stay crisp.

## Usage

```dart
import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_sprite_stack_gpu/flutter_sprite_stack_gpu.dart';

final atlas = await SpriteStackAtlas.pack([car, tree, house]);
final renderer = SpriteStackGpuRenderer(atlas: atlas);

final image = renderer.render(
  width: 800,
  height: 600,
  clearColor: const ui.Color(0xFF101820),
  draws: [
    GpuSpriteStackDraw(stack: house, position: const ui.Offset(300, 380)),
    GpuSpriteStackDraw(
      stack: car,
      position: const ui.Offset(420, 420),
      yaw: 0.6,
      depth: 1,
    ),
  ],
);

canvas.drawImage(image, ui.Offset.zero, ui.Paint());
```

The geometry half can be reused without the GPU:

```dart
final batch = SliceQuadBatch(atlas)
  ..addStack(car, position: const ui.Offset(120, 200), yaw: 0.4);
// batch.vertices: vertexCount * 5 floats (x, y, u, v, depth)
```

## Requirements

- Flutter **3.41+** (stable ships `flutter_gpu` as an SDK package) with Impeller
  enabled — Android, iOS, macOS, Windows or Linux; **not web**.
- Shaders are compiled by a native-assets build hook
  (`hook/build.dart` + `flutter_gpu_shaders`), producing
  `build/shaderbundles/sprite_stack.shaderbundle`, listed under `flutter.assets`.

## Not in 0.1 yet

Outline, ground shadow, `SliceCut`, `StackMotion`, `SpriteStackGroup` parts and
multi-frame animation are not drawn yet; the slice LOD (`sliceStep`) is.
Those passes and a device benchmark are the next milestones.
