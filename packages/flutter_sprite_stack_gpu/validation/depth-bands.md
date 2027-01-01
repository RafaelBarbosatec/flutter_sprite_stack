# Screen bands for depth sorting

The core depth sorter serves Canvas, GPU and picking. It still uses projected
rectangles to find possible overlaps and world boxes to resolve them. Once
there are 1,024 entries (including separate ground shadows), it estimates a
band height of twice the mean projected height. With fewer than three bands
it keeps the original x sweep. The upper limit is 32 bands.

Each band receives the entries it intersects in the original left-edge
order. A pair is tested for world-space ordering in its first shared band.
The graph and cycle tie-breaker are global. A new partition is built for
each sort, so animation and camera movement require no invalidation. This
does not skip the initial projection of off-screen objects.

## Linux profile

Compared with `3c529f2` using the GPU example's stress matrix and a local core
override on AMD Radeon Renoir. Both builds used temporary stopwatch probes
around `sortSpriteStackDepth` in `GpuSceneBatch`. Run the example with
`RUN_GPU_BENCH=true` and `BENCH_MATRIX=true` as Dart defines, with Flutter GPU
enabled. The table shows medians of three runs per version, each with 10
warmup frames and 120 measured frames per case. Times are in milliseconds.
Total time measures synchronous `renderScene`, including probe overhead.
The depth p95 is the 114th of 120 sorted samples.

An initial 512-entry threshold gave mixed results at 1,000 objects. The
higher threshold keeps the single sweep for those cases without extra
shadow entries. A separate differential test compared 40 seeded scenes of
650 props with shadow entries against the original ordering. All 1,300
positions per scene matched.

| Objects and camera | Depth mean | Depth p95 | Total mean | Total p95 | Over 16.67 ms |
| --- | ---: | ---: | ---: | ---: | ---: |
| 1,000 still | 1.49 → 1.48 | 1.80 → 1.93 | 5.34 → 5.31 | 7.21 → 7.59 | 0 → 0 |
| 5,000 still | 2.01 → 2.05 | 2.36 → 2.44 | 7.91 → 7.95 | 9.57 → 9.64 | 0 → 0 |
| 1,000 rotate | 1.88 → 1.75 | 4.85 → 4.35 | 11.21 → 10.75 | 14.28 → 14.07 | 1 → 1 |
| 1,000 zoom | 1.23 → 1.26 | 2.24 → 2.06 | 9.16 → 9.15 | 15.48 → 15.71 | 3 → 2 |
| 5,000 zoom | 3.04 → 2.92 | 11.46 → 11.63 | 18.55 → 18.25 | 43.95 → 43.18 | 46 → 47 |

Pairs show baseline → partitioned build. The run order was partitioned,
baseline, baseline, partitioned, partitioned, baseline. Both builds used the
same instrumentation. The last column counts samples over budget out of 120.

The advantage was concentrated in wide views. Looking separately at the 46
samples per run with zoom at or below 1.0 in the 5,000-object case, mean
depth-sort time fell from 6.60 to 6.15 ms (median of the three means).
Across the complete zoom cycle the mean total improved by 0.30 ms, while
the depth p95 and number of samples over budget increased slightly.
Small differences in other cases may be run-to-run variation. These results
do not establish an Android speedup or a consistent improvement in frame pacing.
