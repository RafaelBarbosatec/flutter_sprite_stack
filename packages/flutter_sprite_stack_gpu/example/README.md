# Flutter Sprite Stack GPU example

Run from this directory with Flutter 3.47.6 or newer. The example uses the
local renderer package. Instancing, partial uploads, persistent geometry and tighter effect
bounds are enabled by default.

```sh
flutter pub get
flutter run -d chrome
```

Use a WebGL2 browser. For Linux, run
`flutter run -d linux --profile --enable-impeller --enable-flutter-gpu`.
For Android, replace `linux` with the device ID from `flutter devices`.

Open Stress to compare scene sizes and toggle shadows, outlines, culling
and slice LOD. Run `flutter run -d chrome -t lib/web_renderer_smoke.dart`
to check pixel output. Look for `GPU_SMOKE_OK` in the console.

See the [package README](../README.md) for configuration and benchmarks.
