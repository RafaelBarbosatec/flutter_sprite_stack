# Camera caching and depth-sort allocations

The GPU example uses a local override of the core package in both builds.
Compare revision `9d5ff73` with the same renderer and the optimized core.
Build the example on Linux with `flutter build linux --profile
--dart-define=RUN_GPU_BENCH=true --dart-define=BENCH_MATRIX=true` and launch
the bundle with `FLUTTER_ENGINE_SWITCHES=1` and
`FLUTTER_ENGINE_SWITCH_1=enable-flutter-gpu`.

The matrix times synchronous `renderScene` calls including submission, with
10 warmup frames and 120 measured frames per case. Times are in milliseconds.
These are CPU-side measurements on Linux (AMD Radeon Renoir), not displayed
frame rates or Android results. The selected cases use shadows and outlines.
Each pair shows baseline → optimized, using the median of three runs for
each statistic. Run order was baseline, optimized, optimized, baseline,
baseline, optimized.

| Objects and camera | Mean | p50 | p95 | p99 | Max | Frames over 16.67 ms |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 1,000 still | 7.16 → 5.12 | 6.76 → 4.60 | 9.10 → 7.30 | 9.56 → 7.90 | 9.77 → 7.92 | 0 → 0 |
| 5,000 still | 10.26 → 7.69 | 10.22 → 7.50 | 11.61 → 9.23 | 12.03 → 9.62 | 12.80 → 9.66 | 0 → 0 |
| 1,000 rotate | 12.98 → 10.83 | 13.14 → 11.07 | 16.56 → 14.61 | 18.13 → 15.84 | 18.51 → 16.45 | 6 → 0 |
| 1,000 zoom | 10.55 → 9.25 | 9.66 → 8.86 | 17.86 → 15.54 | 19.18 → 17.35 | 19.21 → 17.40 | 19 → 3 |
| 5,000 zoom | 21.50 → 18.33 | 13.40 → 11.43 | 52.00 → 45.38 | 54.56 → 50.29 | 56.55 → 50.40 | 52 → 46 |

Across the full 11-case matrix, median main-isolate GC events reported by
the Dart VM service fell from 617 to 491. Peak process RSS sampled every
100 ms was effectively flat (320,672 → 320,648 KiB). Fewer collections do
not imply a lower peak memory requirement.

The table uses a repeat after concurrent compilation ended. An earlier
series under variable system load showed a slower mean at 1,000 objects
during zoom (11.65 → 13.34 ms). Treat these as local measurements. The
5,000-object zoom case still exceeds 16.67 ms in many samples.

A separate differential check compared the two sorting implementations
on 200 seeded scenes with 60 props and their shadows. All 120 entries per
scene matched in order.
