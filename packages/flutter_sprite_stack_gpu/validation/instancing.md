# Compact slice instancing — 2026-12-30

The owner validated the preceding Scene Core migration on a physical
Android device. The measurements here cover Linux and Chrome only.
The study used 3617ff4 with opt-in instancing. Instancing is now enabled by default.

## What changed

- Both paths reuse viewport and shift data, share frame-local uniform views
  across passes, and allocate new staging blocks to fit the first payload.
  The four-slot upload ring and render-target lifetime rules stay in place.
- The experimental path writes one record directly to reusable typed storage.
  Slot 0 holds one 48-byte immutable quad per renderer. Slot 1 advances per
  instance. The same layout covers bodies, four outline draws over one stream,
  and footprint shadows. Ground, backdrop and solid particles are unchanged.
- Each 176-byte record contains four projected XY/UV pairs, four pre-roll
  XY positions, tint, depth/cut/shift, UV gradients, bounds and the art grid.
  Keeping the four original corners avoids deriving positions at reduced
  precision in the shader. This saves 400 of 576 bytes per quad (69.44%).
  CPU scene projection and draw counts are unchanged.

## Checks

The geometry tests reconstruct the six original vertices for each packed
record across all three pixel modes, LOD, roll, motion, cutout, partially
visible slices, groups, outlines and footprints. The smoke app checks
colors, transparency, depth, resizing and an eight-frame moving fixture
with a single body, outline and shadow. That fixture cycles all four upload
slots twice and checks 608 bytes per instanced frame versus 1808 expanded.
Both paths passed on Linux Impeller, Chrome WebGL2 on Radeon and SwiftShader.

## Reproduction

From the GPU example, run the commands below for instancing alone.
Repeat with `--dart-define=SPRITE_STACK_INSTANCING=false` for expanded geometry. For pixel checks use `-t lib/web_renderer_smoke.dart` in place of
the bench define. For Chrome, serve the release build on localhost, verify
the WebGL2 renderer and collect the console log.

```sh
flutter run -d linux --profile --enable-flutter-gpu --dart-define=RUN_GPU_BENCH=true --dart-define=SPRITE_STACK_PERSISTENT=false --dart-define=SPRITE_STACK_TIGHT_EFFECTS=false
flutter build web --release --no-web-resources-cdn --dart-define=RUN_GPU_BENCH=true --dart-define=SPRITE_STACK_PERSISTENT=false --dart-define=SPRITE_STACK_TIGHT_EFFECTS=false
python3 -m http.server 8000 --bind 127.0.0.1 -d build/web
```

## Stress measurements

Same test machine and presets as the [migration baseline](scene-core.md).
Both variants include the shared uniform changes. Each backend runs in
expanded / instanced / instanced / expanded / expanded / instanced order.
Each launch measures 120 synchronous renderScene calls after 10 warm-ups
per preset at 256×256, soft pixels, outlines, shadows, LOD and culling on.
The table reports medians of three run percentiles, in milliseconds.
Upload counts are dynamic bytes written to staging buffers per frame.
They exclude alignment padding, textures, static data and driver copies.
These measurements do not include Flutter composition or isolate GPU time.
See [the raw measurements](instancing-stress.csv).

| Backend | Props | Drawn | Expanded p50/p95/p99 | Instanced p50/p95/p99 | Expanded B | Instanced B |
|---|---:|---:|---:|---:|---:|---:|
| linux | 250 | 250 | 4.09/4.83/5.44 | 2.83/3.33/3.53 | 3035612 | 930812 |
| linux | 500 | 458 | 7.53/8.78/9.13 | 5.29/5.83/6.33 | 5578076 | 1707676 |
| linux | 1000 | 719 | 11.35/12.34/12.82 | 8.61/9.40/9.94 | 8636060 | 2642060 |
| linux | 2000 | 917 | 14.44/16.47/18.86 | 11.12/12.14/12.52 | 10741916 | 3285516 |
| linux | 5000 | 954 | 16.14/18.62/21.83 | 12.62/13.58/13.99 | 11100764 | 3395164 |
| web | 250 | 250 | 6.10/7.20/7.70 | 4.80/5.80/6.80 | 3035612 | 930812 |
| web | 500 | 458 | 10.40/12.00/14.00 | 7.80/8.50/8.90 | 5578076 | 1707676 |
| web | 1000 | 719 | 15.20/20.40/22.80 | 12.30/14.60/18.30 | 8636060 | 2642060 |
| web | 2000 | 917 | 18.20/20.00/21.30 | 15.70/21.30/26.00 | 10741916 | 3285516 |
| web | 5000 | 954 | 21.20/22.60/23.00 | 17.50/18.50/18.90 | 11100764 | 3395164 |

## Interpretation

All runs agreed on drawn, culled, slice and outline counts. For 5000 props
(954 drawn, 9479 body slices) the median p50 decreased 21.8% on Linux
and 17.5% on Web. On Web at 2000 props the median p95 rose from 20.0
to 21.3 ms and p99 rose from 21.3 to 26.0 ms. At 5000 props both Web
paths exceeded 16.67 ms at p50 even before composition.

The default desktop Chrome launch did not report the benchmark before
timeout. All six completed Web measurements used Chrome on X11 with
ANGLE Radeon OpenGL 4.6, WebGL2, and background throttling disabled.
The first expanded run at 5000 props had p99 of 1248.5 ms. The other two
were 22.9 and 23.0 ms. The outlier is retained in the CSV. Its cause is
unknown. Three runs on one machine cannot establish mobile behavior.

The owner later confirmed the combined path on Android. Further device
checks should cover resume, repeated disposal, long runs and memory use.
The build flag enables the compact stream and instanced draw together.
The comparison does not isolate the effect of uniform reuse.
