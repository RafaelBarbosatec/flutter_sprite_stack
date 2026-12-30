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

## Continuous zoom and cache measurements

The same command now runs two zoom cases in the Stress matrix. Each case
warms up for 10 frames and measures 120. Zoom follows
`1.25 - 0.75 * cos(4π * frame / 120)`, two cycles from 0.5× to 2×.
The yaw is fixed. Each case reports the maximum frame duration, the number
of samples over 16.67 ms and the largest upload. Drawn, culled, slice counts
and the ordinary upload field describe the last frame.

The baseline uses 53ec5ad with the updated benchmark. The other build adds
both caches. Runs on Linux profile with AMD Radeon and Impeller used the
same 256 × 256 target, culling, LOD, outlines and shadows. Run order was
base, cached, cached, base, base, cached. Each entry below is the median
of three per-run statistics, shown as baseline → cached.

| Props | Camera | Mean (ms) | p95 (ms) | Max (ms) | Over 16.67 ms / 120 |
| ---: | --- | ---: | ---: | ---: | ---: |
| 1,000 | Still | 7.06 → 6.60 | 8.78 → 8.14 | 10.50 → 9.04 | 0 → 0 |
| 5,000 | Still | 10.77 → 10.26 | 12.00 → 11.71 | 12.82 → 12.34 | 0 → 0 |
| 1,000 | Rotation | 13.14 → 12.63 | 15.76 → 16.07 | 19.03 → 17.82 | 2 → 4 |
| 1,000 | Zoom | 10.43 → 10.02 | 15.86 → 17.21 | 18.78 → 18.00 | 3 → 8 |
| 5,000 | Zoom | 21.12 → 20.74 | 49.85 → 50.32 | 60.87 → 54.09 | 48 → 50 |

Mean times decreased in these trials. Zoom still exceeded the frame budget
frequently, and the zoom p95 rose at both densities. The peak uploads stayed
at 2,880,332 and 6,188,540 bytes respectively. The [raw samples by trial](zoom-stress.csv)
include p99 and the individual effect cases. These measurements cover
synchronous submission and back-pressure on one desktop, excluding UI
composition. The threshold counts describe measured calls, not dropped frames.

An exact retained body or ink range owns its screen bounds. Changing its
geometry invalidates the bounds with the range. Each slice batch also has
128 lazy slots for normalized depth planes within one camera projection.
A hit requires the same world height, normalization factor, inverse far
depth and bias. Collisions just replace the slot. Zoom changes projection
and still requires rebuilding projected geometry and uploading it.
