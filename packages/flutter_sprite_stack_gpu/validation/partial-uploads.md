# Partial GPU buffer uploads

Sparse writes are experimental. They require instancing, persistent
geometry and `--dart-define=SPRITE_STACK_PARTIAL=true`. Body, outline and shadow streams are tracked separately. Camera
projection, draw order, stencil masks and the shader layout are unchanged.

## What can be reused

The first submission uses staging. Repeated or sparsely changing streams
can then move to resident buffers. Every retained range records the stream
revision at its last write. A range stays clean only while its inputs,
position in the stream and length match. The renderer skips clean spans,
coalesces adjacent writes and uploads the remaining intervals with their
actual byte offsets. Groups without retained ranges are rewritten.

Each stream holds up to three resident copies on demand. An unchanged copy
can be read concurrently. A command completion callback releases the read
reservation. Only an idle copy can be patched, using its own revision to
include changes made while it was busy. If all copies are busy, the renderer
uses staging. The extra copies trade memory for fewer uploads.

Changing batch identity or stream length, rewriting at least half the
records, or exceeding the range budget causes a full upload. The budget is
one interval per 2 KiB of geometry, clamped to 32–128 intervals per stream.
Reordering, culling and LOD changes may invalidate other objects' offsets.
Moving the camera still invalidates projected geometry.

## Measurements

Linux profile, AMD Radeon Graphics, Impeller, 256 × 256, 1,000 props,
719 drawn. A fixed camera looks at the Stress grid. The props closest to
the grid center rotate by 0.025 radians per frame. Each case uses 10 warmup
frames and 120 measured frames. An 8 ms delay outside the timed call lets
the event loop deliver GPU completion callbacks. Timings cover synchronous
`renderScene`, including back-pressure. Upload bytes count geometry and
uniform payload submitted by the renderer, excluding padding and textures.

Each cell shows the median of three runs per build, before → after.
The baseline uses 96a1f22 with the benchmark added. See the
[per-run results](partial-uploads.csv).

| Rotating props | Median bytes/frame | Median ms | p95 ms |
| ---: | ---: | ---: | ---: |
| 1 | 2,881,820 → 7,580 | 9.900 → 9.318 | 11.133 → 10.572 |
| 10 | 2,881,820 → 42,332 | 9.954 → 9.591 | 11.153 → 10.662 |
| 100 | 2,881,820 → 410,588 | 10.709 → 10.418 | 11.924 → 12.013 |
| 1,000 | 2,862,044 → 2,862,044 | 16.063 → 16.162 | 20.458 → 20.626 |

The largest reduction was in upload bytes. Frame-time improvements were
smaller, and p95 was slightly higher at 100 and 1,000 rotating props.

Run from the example directory. For the experimental variant, append
`--dart-define=SPRITE_STACK_PARTIAL=true`.

```sh
flutter run -d linux --profile --enable-impeller --enable-flutter-gpu \
  --dart-define=RUN_GPU_BENCH=true --dart-define=BENCH_PARTIAL=true
```
