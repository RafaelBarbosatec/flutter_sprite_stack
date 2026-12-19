import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_test/flutter_test.dart';

/// Baked turntable vs live GPU quads, measured on the three costs a game
/// actually pays:
///
///  * **bake** — one-off work at load (`warmUp`), and the textures it keeps;
///  * **record** — Dart-side work per frame while recording the frame, which
///    is what the game owns and what grows with the slice count;
///  * **raster** — record *and* rasterise at [kRasterSize]. CI has no GPU, so
///    this is Skia's CPU rasteriser: it shows the direction (how much draw
///    work each path hands the rasteriser), not device frame time.
///
/// ```bash
/// PERF=1 flutter test test/quad_vs_turntable_test.dart
/// ```
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final enabled = Platform.environment['PERF'] == '1';

  test(
    'compares the baked turntable with the GPU quad path',
    () async {
      final chassis = await _load(
        'awesome/sprite_stack_race/sprites/car/f1_chassis.png',
        15,
      );
      final wheelLeft = await _load(
        'awesome/sprite_stack_race/sprites/car/f1_wheel_left.png',
        12,
      );
      final wheelRight = await _load(
        'awesome/sprite_stack_race/sprites/car/f1_wheel_right.png',
        12,
      );
      final tree = await _load('example/sprites/tree/slices.png', 43);

      // CarSpec.f1 in the race demo: scale 0.8, wheels at +-12 / 18.5 art px.
      const carScale = 0.8;
      const carPosition = ui.Offset(100, 120);
      const treeScale = 2.0;

      SpriteStackGroup buildCar() => SpriteStackGroup(
            chassis,
            sockets: const {
              'wheelFL': SpriteStackSocket(offset: ui.Offset(-12, 18.5)),
              'wheelFR': SpriteStackSocket(offset: ui.Offset(12, 18.5)),
            },
            children: [
              SpriteStackChild(
                name: 'wheelFL',
                stack: wheelLeft,
                socket: 'wheelFL',
              ),
              SpriteStackChild(
                name: 'wheelFR',
                stack: wheelRight,
                socket: 'wheelFR',
              ),
            ],
          );

      // ------------------------------------------------------------------
      // Load: bake every pose a turntable needs, and count what it keeps.
      // ------------------------------------------------------------------
      Future<_Bake<SpriteStackGroupImageTurntable>> bakeGroup(
        int buckets,
      ) async {
        final turntable = SpriteStackGroupImageTurntable(
          buildCar(),
          scale: carScale,
          buckets: buckets,
        );
        final watch = Stopwatch()..start();
        await turntable.warmUp();
        watch.stop();
        var images = 0;
        var bytes = 0;
        for (var b = 0; b < turntable.buckets; b++) {
          for (var s = 0; s < turntable.steerBuckets; s++) {
            final steer = -1.0 + 2.0 * s / (turntable.steerBuckets - 1);
            final image = turntable.imageFor(b * turntable.yawStep, steer);
            if (image == null) continue;
            images++;
            bytes += image.width * image.height * 4;
          }
        }
        return _Bake(watch.elapsedMilliseconds, images, bytes, turntable);
      }

      Future<_Bake<SpriteStackImageTurntable>> bakeStack(
        SpriteStack stack,
        int buckets,
        double scale,
      ) async {
        final turntable = SpriteStackImageTurntable(
          stack,
          scale: scale,
          buckets: buckets,
        );
        final watch = Stopwatch()..start();
        await turntable.warmUp();
        watch.stop();
        var images = 0;
        var bytes = 0;
        for (var b = 0; b < buckets; b++) {
          final image = turntable.frameFor(b * turntable.yawStep)?.image;
          if (image == null) continue;
          images++;
          bytes += image.width * image.height * 4;
        }
        return _Bake(watch.elapsedMilliseconds, images, bytes, turntable);
      }

      final playerBake = await bakeGroup(90); // the player car in the demo
      final botBake = await bakeGroup(24); // a bot car in the demo
      final treeBake = await bakeStack(tree, 8, treeScale);

      _reportBake('player_car_90x5_steer', playerBake);
      _reportBake('bot_car_24x5_steer', botBake);
      _reportBake('tree_8_yaw', treeBake);

      // ------------------------------------------------------------------
      // Frame: record and raster, same pose every frame for both paths.
      // ------------------------------------------------------------------
      void steerCar(SpriteStackGroup group, double steer) {
        for (final child in group.children) {
          child.yaw = steer;
        }
      }

      final quadsGroup = buildCar();

      void playerTurntableFrame(ui.Canvas canvas, int i) {
        playerBake.turntable.draw(
          canvas,
          carPosition,
          i * 0.05,
          math.sin(i * 0.11) * 0.6,
        );
      }

      void playerQuadsFrame(ui.Canvas canvas, int i) {
        final steer = math.sin(i * 0.11) * 0.6;
        steerCar(quadsGroup, steer);
        quadsGroup.renderQuads(
          canvas,
          position: carPosition,
          yaw: i * 0.05,
          scale: carScale,
        );
      }

      void playerQuadsSteppedFrame(ui.Canvas canvas, int i) {
        final steer = math.sin(i * 0.11) * 0.6;
        steerCar(quadsGroup, steer);
        quadsGroup.renderQuads(
          canvas,
          position: carPosition,
          yaw: i * 0.05,
          scale: carScale,
          stepped: true,
        );
      }

      void playerSoftwareFrame(ui.Canvas canvas, int i) {
        final steer = math.sin(i * 0.11) * 0.6;
        steerCar(quadsGroup, steer);
        quadsGroup.render(
          canvas,
          position: carPosition,
          yaw: i * 0.05,
          scale: carScale,
        );
      }

      void botTurntableFrame(ui.Canvas canvas, int i) {
        botBake.turntable.draw(
          canvas,
          carPosition,
          i * 0.05,
          math.sin(i * 0.11) * 0.6,
        );
      }

      void botQuadsFrame(ui.Canvas canvas, int i) {
        final steer = math.sin(i * 0.11) * 0.6;
        steerCar(quadsGroup, steer);
        quadsGroup.renderQuads(
          canvas,
          position: carPosition,
          yaw: i * 0.05,
          scale: carScale,
        );
      }

      final treeTurntable = treeBake.turntable;

      void treeTurntableFrame(ui.Canvas canvas, int i) {
        treeTurntable.draw(canvas, carPosition, i * 0.05);
      }

      void treeQuadsFrame(ui.Canvas canvas, int i) {
        tree.renderQuads(
          canvas,
          position: carPosition,
          yaw: i * 0.05,
          scale: treeScale,
        );
      }

      // First call ever on the quad path builds the cached shader and the
      // vertex buffers; report it instead of hiding it in the warm-up.
      final coldGroup = buildCar();
      steerCar(coldGroup, 0);
      final coldRecorder = ui.PictureRecorder();
      final coldCanvas = ui.Canvas(coldRecorder);
      final coldWatch = Stopwatch()..start();
      coldGroup.renderQuads(
        coldCanvas,
        position: carPosition,
        yaw: 0,
        scale: carScale,
      );
      coldWatch.stop();
      coldRecorder.endRecording().dispose();
      // ignore: avoid_print
      print(
        'PERF quad_first_call_car_group: '
        '${(coldWatch.elapsedMicroseconds / 1000).toStringAsFixed(2)} ms',
      );

      // susuki-style: one low-res picture (one pixel = one art pixel) for the
      // whole frame, one toImageSync, one blit — instead of one offscreen per
      // prop. Three cars in a 160x120 art tile, blitted to 200x200.
      void threeCarsSingleTile(ui.Canvas canvas, int i) {
        final recorder = ui.PictureRecorder();
        final tile = ui.Canvas(recorder);
        for (var k = 0; k < 3; k++) {
          steerCar(quadsGroup, math.sin(i * 0.11) * 0.6);
          quadsGroup.renderQuads(
            tile,
            position: ui.Offset(30.0 + k * 50, 100),
            yaw: i * 0.05 + k,
            scale: 1,
          );
        }
        final picture = recorder.endRecording();
        final image = picture.toImageSync(160, 120);
        picture.dispose();
        canvas.drawImageRect(
          image,
          const ui.Rect.fromLTWH(0, 0, 160, 120),
          const ui.Rect.fromLTWH(0, 0, 200, 200),
          ui.Paint()
            ..filterQuality = ui.FilterQuality.none
            ..isAntiAlias = false,
        );
        image.dispose();
      }

      // Warm up the JIT.
      _record(playerTurntableFrame, frames: 10);
      _record(playerSoftwareFrame, frames: 10);
      _record(playerQuadsFrame, frames: 10);
      _record(playerQuadsSteppedFrame, frames: 10);
      _record(threeCarsSingleTile, frames: 10);
      _record(botTurntableFrame, frames: 10);
      _record(botQuadsFrame, frames: 10);
      _record(treeTurntableFrame, frames: 10);
      _record(treeQuadsFrame, frames: 10);

      final playerTurntable = <_Stats>[];
      final playerSoftware = <_Stats>[];
      final playerQuads = <_Stats>[];
      final playerQuadsStepped = <_Stats>[];
      final threeCarsTile = <_Stats>[];
      final botTurntable = <_Stats>[];
      final botQuads = <_Stats>[];
      final treeTurntableStats = <_Stats>[];
      final treeQuadsStats = <_Stats>[];
      final playerTurntableRaster = <_Stats>[];
      final playerQuadsRaster = <_Stats>[];
      final playerQuadsSteppedRaster = <_Stats>[];
      final threeCarsTileRaster = <_Stats>[];
      final rasterBaseline = <_Stats>[];

      for (var round = 0; round < 3; round++) {
        playerTurntable.add(_record(playerTurntableFrame, frames: 80));
        playerSoftware.add(_record(playerSoftwareFrame, frames: 80));
        playerQuads.add(_record(playerQuadsFrame, frames: 80));
        playerQuadsStepped.add(
          _record(playerQuadsSteppedFrame, frames: 80),
        );
        threeCarsTile.add(_record(threeCarsSingleTile, frames: 80));
        botTurntable.add(_record(botTurntableFrame, frames: 80));
        botQuads.add(_record(botQuadsFrame, frames: 80));
        treeTurntableStats.add(_record(treeTurntableFrame, frames: 80));
        treeQuadsStats.add(_record(treeQuadsFrame, frames: 80));
      }

      _report('record_player_car_turntable', playerTurntable);
      _report('record_player_car_software', playerSoftware);
      _report('record_player_car_quads', playerQuads);
      _report('record_player_car_quads_stepped', playerQuadsStepped);
      _report('record_three_cars_single_tile', threeCarsTile);
      _report('record_bot_car_turntable', botTurntable);
      _report('record_bot_car_quads', botQuads);
      _report('record_tree_turntable', treeTurntableStats);
      _report('record_tree_quads', treeQuadsStats);

      // Software raster proxy: one car on a 200x200 frame, background-only
      // baseline subtracted so the number is the prop's draw work.
      for (var round = 0; round < 2; round++) {
        rasterBaseline.add(
          await _raster((canvas, i) {}, frames: 12),
        );
        playerTurntableRaster.add(
          await _raster(playerTurntableFrame, frames: 12),
        );
        playerQuadsRaster.add(
          await _raster(playerQuadsFrame, frames: 12),
        );
        playerQuadsSteppedRaster.add(
          await _raster(playerQuadsSteppedFrame, frames: 12),
        );
        threeCarsTileRaster.add(
          await _raster(threeCarsSingleTile, frames: 12),
        );
      }
      final base = _best(rasterBaseline);
      _reportRaster('raster_cpu_baseline_200x200', rasterBaseline);
      _reportRaster(
        'raster_cpu_player_car_turntable',
        playerTurntableRaster,
        subtract: base,
      );
      _reportRaster(
        'raster_cpu_player_car_quads',
        playerQuadsRaster,
        subtract: base,
      );
      _reportRaster(
        'raster_cpu_player_car_quads_stepped',
        playerQuadsSteppedRaster,
        subtract: base,
      );
      _reportRaster(
        'raster_cpu_three_cars_single_tile',
        threeCarsTileRaster,
        subtract: base,
      );

      expect(playerBake.images, greaterThan(0));
      expect(
        playerQuads.first.medianMs,
        greaterThan(playerTurntable.first.medianMs),
        reason: 'the quad path records more per frame than one drawImageRect',
      );

      for (final bake in [playerBake, botBake]) {
        bake.turntable.dispose();
      }
      treeBake.turntable.dispose();
    },
    skip: !enabled,
  );
}

const ui.Size kRasterSize = ui.Size(200, 200);

class _Bake<T> {
  _Bake(this.ms, this.images, this.bytes, this.turntable);

  final int ms;
  final int images;
  final int bytes;
  final T turntable;

  String get megabytes => (bytes / (1024 * 1024)).toStringAsFixed(1);
}

class _Stats {
  _Stats(this.medianMs, this.p90Ms, this.frames);

  final double medianMs;
  final double p90Ms;
  final int frames;
}

_Stats _record(void Function(ui.Canvas canvas, int i) draw,
    {required int frames}) {
  final samples = <double>[];
  for (var i = 0; i < frames; i++) {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    final watch = Stopwatch()..start();
    draw(canvas, i);
    watch.stop();
    recorder.endRecording().dispose();
    samples.add(watch.elapsedMicroseconds / 1000);
  }
  return _stats(samples);
}

Future<_Stats> _raster(
  void Function(ui.Canvas canvas, int i) draw, {
  required int frames,
}) async {
  final samples = <double>[];
  for (var i = 0; i < frames; i++) {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawRect(
      ui.Offset.zero & kRasterSize,
      ui.Paint()..color = const ui.Color(0xFF16232F),
    );
    final watch = Stopwatch()..start();
    draw(canvas, i);
    final picture = recorder.endRecording();
    final image = await picture.toImage(
      kRasterSize.width.toInt(),
      kRasterSize.height.toInt(),
    );
    watch.stop();
    image.dispose();
    picture.dispose();
    samples.add(watch.elapsedMicroseconds / 1000);
  }
  return _stats(samples);
}

_Stats _stats(List<double> samples) {
  final sorted = List<double>.of(samples)..sort();
  final median = sorted[sorted.length ~/ 2];
  final p90 = sorted[(sorted.length * 0.9).floor().clamp(0, sorted.length - 1)];
  return _Stats(median, p90, sorted.length);
}

double _best(List<_Stats> rounds) {
  var best = double.infinity;
  for (final round in rounds) {
    if (round.medianMs < best) best = round.medianMs;
  }
  return best;
}

void _reportBake(String label, _Bake bake) {
  // ignore: avoid_print
  print(
    'PERF bake_$label: ${bake.ms} ms · ${bake.images} poses · '
    '${bake.megabytes} MB',
  );
}

void _report(String label, List<_Stats> rounds) {
  final medians = rounds.map((r) => r.medianMs).toList()..sort();
  // ignore: avoid_print
  print(
    'PERF $label: best ${medians.first.toStringAsFixed(3)} ms · '
    'median ${medians[medians.length ~/ 2].toStringAsFixed(3)} ms · '
    'worst ${medians.last.toStringAsFixed(3)} ms · '
    '${rounds.first.frames} frames x ${rounds.length} rounds',
  );
}

void _reportRaster(
  String label,
  List<_Stats> rounds, {
  double subtract = 0,
}) {
  final medians = rounds.map((r) => r.medianMs - subtract).toList()..sort();
  final net = subtract == 0 ? '' : ' (net of baseline)';
  // ignore: avoid_print
  print(
    'PERF $label$net: best '
    '${medians.first.toStringAsFixed(3)} ms · '
    'median ${medians[medians.length ~/ 2].toStringAsFixed(3)} ms · '
    'worst ${medians.last.toStringAsFixed(3)} ms',
  );
}

Future<SpriteStack> _load(String path, int sliceCount) async {
  final bytes = await File(path).readAsBytes();
  return SpriteStack.decode(bytes, sliceCount: sliceCount);
}
