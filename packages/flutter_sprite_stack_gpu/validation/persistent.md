# Persistent geometry and effect bounds

Experimental paths based on 5ade1ad. The public batch layout, sprite
assets and scene model stay unchanged. Both features became defaults after the owner validated the combined Android build.

## Scope and lifetime

`SPRITE_STACK_PERSISTENT` remembers individual
stack and shadow ranges from the preceding submission. A hit requires
the same start offset and equal inputs, including projection, atlas frame,
slice step, depth band, motion time, roll, cut, color and shadow offset
as applicable. Replacing a batch for a different pixel mode resets its
history. Groups rebuild explicitly. The cache keeps two alternating maps
per batch, bounded by recent draw counts.

The following allocation policy describes the original benchmark. The
current renderer also supports [partial uploads](partial-uploads.md).

The first submission uses staging. The next equal stream is promoted
to an immutable device buffer. Further matches reuse that buffer. Reuse
requires the same batch identity, write revision and byte length. Each
body, outline and shadow stream owns at most one such allocation. A changed
stream returns to staging and releases the previous allocation. Unused
passes may retain their last buffer until reuse or renderer disposal.
This trades additional resident memory for fewer repeated uploads. A
single changed range still causes the entire affected stream to upload.

For snapped single stacks without roll, the vertex shader expands local
bounds with two projected axes and a translation. UV endpoints, gradients,
bounds and the grid remain explicit. CPU code still computes visibility,
ordering, depth, LOD and camera-dependent transforms. Moving the camera
therefore invalidates the projected records. This implementation does
not cache a world-space mesh independent of the camera.

`SPRITE_STACK_TIGHT_EFFECTS` reduces
the projected margin of single-stack soft-grid outlines from one cell of
the original art to 0.51 art pixels (half-pixel snap plus a guard). The
fragment shader keeps the original bounds test. Four ordered ink draws
preserve the overlap rules. A nonempty single-stack shadow uses the
nontransparent source rectangle computed once per stack and frame.
The same crop applies to UVs and local coordinates before rotation.
Empty masks retain their transparent quad. Group shadows already use a
cropped union mask. These changes reduce coverage where padding exists.
The benchmark does not measure fragment counts or GPU time.

## Measurements

Linux profile with Impeller and Chrome release with WebGL2 on the same
AMD Radeon machine as the [instancing study](instancing.md). Build the
example with `RUN_GPU_BENCH=true` and `BENCH_MATRIX=true` as Dart defines.
Compare three builds in forward and reverse order on each backend:

To reproduce the historical variants with current defaults:

- **Base** sets `SPRITE_STACK_PERSISTENT=false` and `SPRITE_STACK_TIGHT_EFFECTS=false`.
- **Cache** sets only `SPRITE_STACK_TIGHT_EFFECTS=false`.
- **Both** uses the defaults.

The reference is the instancing path in this checkout, including the
additional shader branch. Each preset runs 10 warm-up and 120 timed
render calls at 256×256 with soft pixel art, LOD and culling. Image handles
are released between presets. Fixed trials hold scene time and pose still.
The moving trial advances yaw by 0.005 radians per frame. The upload and
visibility counts refer to the final measured frame. Warm-up includes the
initial upload and promotion. These are synchronous renderer timings,
excluding composition. [Raw runs](persistent-stress.csv) include per-run
mean, percentiles and final-frame bytes. Summary cells give p50/p95 in
milliseconds averaged across two runs.

| Backend | Props | Scenario | Base | Cache | Both | Base bytes | Both bytes |
|---|---:|---|---:|---:|---:|---:|---:|
| linux | 250 | Still | 3.25/4.09 | 1.71/2.78 | 1.67/2.50 | 930812 | 4700 |
| linux | 500 | Still | 5.89/6.90 | 3.02/3.71 | 3.02/3.70 | 1707676 | 4700 |
| linux | 1000 | Still | 9.17/9.86 | 4.70/5.62 | 4.93/6.23 | 2642060 | 4700 |
| linux | 2000 | Still | 11.97/12.96 | 6.75/7.97 | 6.67/8.24 | 3285516 | 4700 |
| linux | 5000 | Still | 13.86/14.94 | 8.21/9.55 | 8.05/8.98 | 3395164 | 4700 |
| linux | 1000 | Orbit | 9.22/10.32 | 8.61/11.59 | 8.47/11.41 | 2656100 | 2656100 |
| linux | 1000 | Outline only | 8.82/9.78 | 4.45/5.44 | 4.40/5.11 | 2515516 | 4700 |
| linux | 1000 | Shadow only | 6.62/7.44 | 4.46/5.33 | 4.23/4.92 | 1386620 | 4668 |
| linux | 1000 | Neither | 6.46/7.33 | 4.10/5.03 | 4.00/4.78 | 1260076 | 4668 |
| web | 250 | Still | 5.55/7.10 | 2.85/4.15 | 2.95/4.70 | 930812 | 4700 |
| web | 500 | Still | 8.90/13.95 | 3.90/4.95 | 4.45/7.75 | 1707676 | 4700 |
| web | 1000 | Still | 12.80/15.65 | 5.80/8.50 | 5.70/9.95 | 2642060 | 4700 |
| web | 2000 | Still | 15.90/17.10 | 7.75/11.50 | 7.65/12.15 | 3285516 | 4700 |
| web | 5000 | Still | 17.85/19.05 | 9.20/13.25 | 9.75/15.70 | 3395164 | 4700 |
| web | 1000 | Orbit | 12.65/13.60 | 9.95/11.65 | 11.05/14.35 | 2656100 | 2656100 |
| web | 1000 | Outline only | 12.45/13.80 | 4.60/5.45 | 4.65/7.60 | 2515516 | 4700 |
| web | 1000 | Shadow only | 8.90/10.15 | 4.55/5.70 | 4.65/8.05 | 1386620 | 4668 |
| web | 1000 | Neither | 8.05/9.15 | 4.00/4.70 | 3.85/6.00 | 1260076 | 4668 |

## Interpretation

All 108 observations agreed on final-frame counts for each scenario.
With 5000 stationary objects, 954 were visible and 9479 body slices
were drawn. The remaining 4700 bytes after promotion are backdrop data
and uniforms. At 1000 objects with a moving camera the last-frame upload
was unchanged. Linux orbit p95 rose from 10.32 to 11.41 ms with both
options. Web orbit p95 rose from 13.60 to 14.35 ms.

Most of the gain came from persistence. Tighter effects did not consistently
improve renderer time. At 5000 stationary objects the Web p50 with cache
alone was 9.20 ms versus 9.75 ms with both. The Web p95 varied even in
the control without effects. Two runs do not establish a general fill-rate
gain. Prefer testing persistence alone first. Measure full frame timing,
memory pressure, moving-camera workloads and pixel parity on Android
when assessing device-specific regressions.

## Verification

124 package tests and 32 example tests passed. Static analysis was clean.
With both options enabled, Linux profile, Chrome release on Radeon and
SwiftShader passed the smoke app, including the transition from a moving
pose to a resident stream and back, and the transparent-column footprint
fixture. Chrome benchmarks used X11 and ANGLE OpenGL 4.6. The desktop
smoke probe reported ANGLE OpenGL ES 3.2. An Android profile APK was
built with both options. No Android device was attached for these checks.
