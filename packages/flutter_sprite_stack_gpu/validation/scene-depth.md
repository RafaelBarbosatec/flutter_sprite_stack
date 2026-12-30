# Scene depth and outline batching

Linux profile, Impeller OpenGL ES, AMD Radeon Graphics (Renoir). The example's
Stress benchmark measures synchronous `renderScene` time on the UI thread,
including submission and any GPU back-pressure. These are not GPU timings
or end-to-end frame rates. Each cell is the mean of 120 frames after 10 warmup
frames, one run per revision. The target is 256 × 256 with LOD, culling,
outlines and shadows enabled unless noted. Counts are scene objects before
culling.

| Objects | Camera / effects | 8d88986, painter bands | 3a249db, depth planes | Depth planes + batching |
| ---: | --- | ---: | ---: | ---: |
| 250 | Still | 1.84 ms | 7.33 ms | 2.83 ms |
| 500 | Still | 3.15 ms | 13.29 ms | 4.58 ms |
| 1,000 | Still | 4.88 ms | 22.63 ms | 6.90 ms |
| 2,000 | Still | 6.98 ms | 30.55 ms | 9.37 ms |
| 5,000 | Still | 8.55 ms | 34.40 ms | 10.60 ms |
| 1,000 | Moving | 9.43 ms | 24.34 ms | 12.91 ms |
| 1,000 | Still, shadows off | 4.62 ms | 22.46 ms | 6.71 ms |
| 1,000 | Still, outlines off | 4.25 ms | 5.74 ms | 4.77 ms |
| 1,000 | Still, both off | 3.94 ms | 5.68 ms | 4.23 ms |

At 1,000 objects with the camera still, all three builds drew 719 props
and 7,375 slices. The p95 fell from 29.27 ms on 3a249db to 8.87 ms.
The last frame's upload fell from 2,766,748 to 4,700 bytes. With a moving
camera, geometry must be updated and the upload stayed near 2.9 MB.

Changing the camera, depth normalization, object elevation, slice height
or ink bias invalidates retained depth planes. Ground shadows carry a plane
too: the z = 0 plane when the shadow is anchored to the ground, the prop's
height when the shadow travels with it. The renderer can share a
stencil mask only across consecutive disjoint instance ranges. Overlapping
props still require separate masks. A dense stack of overlapping props
therefore benefits less than this grid. The earlier painter bands do not
resolve intersections like the depth planes do.

To reproduce from the GPU package's example directory, run the same command
on each revision and capture the lines through `bench complete`.

```sh
flutter run -d linux --profile --enable-flutter-gpu \
  --dart-define=RUN_GPU_BENCH=true --dart-define=BENCH_MATRIX=true
```
