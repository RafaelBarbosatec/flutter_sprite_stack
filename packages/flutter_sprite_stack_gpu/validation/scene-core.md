# Scene Core hardware validation — 2026-12-30

This report records the pre-optimization baseline. The owner subsequently confirmed physical Android validation and authorized the [instancing experiment](instancing.md).

## Setup

- Linux x64, Zorin OS 18.1, kernel 7.0.0-44, AMD Radeon Graphics
  (Renoir, radeonsi, Mesa 25.2.8). Flutter 3.50.3 stable, Dart 3.14.3.
- Native profile, Impeller OpenGLESSDF. The original renderer came from
  an isolated archive of 2955193. The migrated renderer came from 71e8093
  on feat/scene-core-web-backend (scene_core 0.25.0, flutter_scene 0.25.1).
  Both used flutter_sprite_stack 0.22.0, the same local Linux runner and
  identical instrumented example code. The runner is generated locally.
- Web release, Chrome 155.0.8059.84, ANGLE (AMD Radeon Graphics, OpenGL ES
  3.2). The WebGL2 renderer probe ran in the same profile before Flutter.
  No original Web backend exists for comparison.

## Reproduction

Run from the GPU example with a Linux runner generated. On this SDK both
native builds failed to initialize ShaderLibrary with Impeller alone.
The following launches the profile binary with Flutter GPU enabled:

```sh
flutter build linux --profile --dart-define=RUN_GPU_BENCH=true
FLUTTER_ENGINE_SWITCHES=1 FLUTTER_ENGINE_SWITCH_1=enable-flutter-gpu \
  build/linux/x64/profile/bundle/flutter_sprite_stack_gpu_example
flutter build web --release --no-web-resources-cdn --dart-define=RUN_GPU_BENCH=true -o build/web_metrics
python3 -m http.server 8000 --bind 127.0.0.1 -d build/web_metrics
```

Open the local server in desktop Chrome and collect the console output.
For pixel checks use the [smoke commands](../README.md#troubleshooting)
above the troubleshooting table. For native checks build Linux with
`-t lib/web_renderer_smoke.dart` instead of the bench define and launch
with the same engine flag.

## Stress

Three process starts per backend, native order A/B/B/A/A/B followed by
Chrome. A is the base and B is Scene Core. Target 256×256, yaw 0.6, pitch
0.62, zoom 1, soft pixels, outline/shadows/slice LOD/culling on.
10 warm-ups and 120 timed calls per preset. Values are medians of the
three per-run p50/p95/p99 values in ms. See [raw runs](migration-stress.csv).
These are wall times around synchronous renderScene including back-pressure,
excluding Flutter composition. They cannot establish GPU time or live FPS.

| Props | Drawn | Slices drawn | Base Linux | Scene Linux | Scene Web |
|---:|---:|---:|---:|---:|---:|
| 250 | 250 | 2589 | 4.63/5.42/6.04 | 4.18/4.86/5.02 | 6.70/11.00/12.30 |
| 500 | 458 | 4762 | 7.88/10.15/11.60 | 7.48/8.13/8.37 | 10.80/11.90/13.80 |
| 1000 | 719 | 7375 | 11.95/13.46/14.28 | 11.29/11.99/13.16 | 15.20/24.40/26.80 |
| 2000 | 917 | 9172 | 15.10/16.58/18.72 | 14.47/16.34/20.70 | 18.70/20.50/24.00 |
| 5000 | 954 | 9479 | 17.22/22.19/23.21 | 16.49/19.61/22.59 | 20.90/22.50/24.30 |

All visible counts matched. The migrated native p50 was lower in these
runs, but the ranges overlap and p99 increased at 2000 props. Builds were
still finishing during the first native pair. Treat these as exploratory
measurements. Repeat on an idle machine before attributing gains to Scene.
At 5000 props even the renderer alone exceeded 16.67 ms at p95.

## Validation evidence

- 118 package tests and 32 example tests passed. Both analyzers passed.
- Chrome release passed exact pixel checks on Radeon and on SwiftShader
  (off, soft, grid, transparency, depth, resize, old snapshot and scene).
- A separate Linux consumer with path dependency built in profile. Direct
  readback before presentation returned transparent pixels in both versions.
  Waiting for two Flutter frames was also unreliable. The native smoke
  therefore draws the texture into a Flutter picture before reading pixels.
  Both native builds passed four consecutive runs each with this method,
  including all three pixel modes, the empty clear after resize and the
  retained image. This does not establish safe immediate texture readback.
- Linux window captures show the three sprites, outlines and shadows in
  both builds. The animation angles differ. These are downscaled visual
  references, unsuitable for pixel-by-pixel comparison.

| [Base](sprites-base.png) | [Scene Core](sprites-scene.png) |
|---|---|
| ![Original Sprites view](sprites-base.png) | ![Migrated Sprites view](sprites-scene.png) |

## Remaining work

- Validate Android on a physical device (none available) and check the
  minimum SDK separately. Exercise the interactive modes, picking, camera
  controls, background/resume, context loss and repeated disposal. Obtain
  owner review of matching fixed-camera captures before accepting visuals.
- Measure live frame percentiles, upload volume, allocations, memory and
  actual GPU timing where available. Separate shadow, outline and LOD costs.
- After acceptance, compare buffer reuse (lower allocation cost, more
  lifetime management) with instancing (potentially fewer uploaded bytes,
  extra shader and WebGL2 compatibility work). No choice is justified yet.
