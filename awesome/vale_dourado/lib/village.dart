import 'dart:convert';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_sprite_stack_gpu/flutter_sprite_stack_gpu.dart';

import 'orbit.dart';
import 'walk.dart';

class Village {
  final scene = SpriteStackScene(
    camera: SpriteStackCamera.orbit(distance: 300000),
    shadowOffset: const Offset(-4, 3),
  );
  late final Walk walk;
  late final SpriteStackSceneObject nina;
  late final SpriteStackSceneCutout window;
  final models = <String, SpriteStack>{};
  SpriteStackAtlas? atlas;
  SpriteStackGpuRenderer? renderer;
  ui.Image? valley, sky;

  Future<ui.Image> texture(String file) async {
    final bytes = await rootBundle.load('assets/$file.png');
    final codec = await ui.instantiateImageCodec(
      bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
    );
    try {
      return (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  }

  Future<void> load() async {
    final data = jsonDecode(await rootBundle.loadString('assets/village.json'));
    valley = await texture('valley');
    sky = await texture('sunset');
    for (final String id in data['stacks'].keys) {
      models[id] = await SpriteStack.load(
        'assets/$id.png',
        sliceCount: data['stacks'][id]['slices'],
      );
    }
    walk = Walk(Paths(data['objects']));
    final traveler = await SpriteStack.load(
      'assets/nina.png',
      sliceCount: 36,
      frameCount: 9,
    );
    models['nina'] = traveler;
    nina = SpriteStackSceneObject(
      stack: traveler,
      scale: .68,
      outline: false,
      pixelSnap: false,
      shadowAnchor: SpriteStackShadowAnchor.ground,
      shadowColor: const Color(0x80321d32),
    );
    window = SpriteStackSceneCutout(
      subject: nina,
      subjectHeight: 12,
      style: SpriteStackCutoutStyle.pixel,
      feather: .38,
    );
    final stacks = models.values.toList();
    final packed = await SpriteStackAtlas.pack(stacks, maxWidth: 4096);
    atlas = packed;
    renderer = SpriteStackGpuRenderer(
      pixelArt: GpuPixelArt.soft,
      atlas: packed,
      footprints: SpriteStackFootprintAtlas.pack(stacks),
    );
    await renderer!.initialize();
    for (final p in data['objects']) {
      final pos = (p['position'] as List).cast<num>();
      scene.objects.add(
        SpriteStackSceneObject(
          stack: models[p['stack']]!,
          position: SpriteStackPoint(
            pos[0].toDouble(),
            pos[1].toDouble(),
            pos[2].toDouble(),
          ),
          scale: (p['scale'] as num).toDouble(),
          yaw: (p['yaw'] as num).toDouble(),
          pixelSnap: false,
          outline: p['outline'],
          shadow: p['shadow']
              ? SpriteStackShadowMode.cast
              : SpriteStackShadowMode.none,
          shadowColor: const Color(0x63362135),
        ),
      );
    }
  }

  ui.Image render(Orbit orbit, Size size) {
    if (walk.active) {
      if (scene.cutout == null) {
        scene.objects.add(nina);
        scene.cutout = window;
      }
      final focus = walk.target(size);
      scene.camera
        ..yaw = walk.yaw
        ..pitch = walk.pitch
        ..target = SpriteStackPoint(focus.dx, focus.dy, 0);
      scene.zoom = walk.scale(size);
      window
        ..radius = 22 * scene.zoom
        ..pixelSize = max(2.0, (nina.scale * scene.zoom).roundToDouble());
      nina
        ..position = SpriteStackPoint(
          walk.position.dx,
          walk.position.dy,
          walk.height,
        )
        ..frame = walk.frame
        ..yaw = pi + walk.heading;
    } else {
      if (scene.cutout != null) {
        scene.cutout = null;
        scene.objects.remove(nina);
      }
      scene.camera
        ..yaw = orbit.yaw
        ..pitch = orbit.pitch
        ..target = SpriteStackPoint(orbit.target.dx, orbit.target.dy, 0);
      scene.zoom = orbit.scale(size);
    }
    return renderer!.renderScene(
      scene: scene,
      width: size.width.toInt(),
      height: size.height.toInt(),
    );
  }

  void dispose() {
    renderer?.dispose();
    atlas?.dispose();
    for (final s in models.values) {
      s.dispose();
    }
    valley?.dispose();
    sky?.dispose();
  }
}

/// Match the near-parallel world projection. The lake and skyline stay distant.
class Terrain extends CustomPainter {
  Terrain(Village village)
    : sky = village.sky!,
      ground = village.valley!,
      yaw = village.scene.camera.yaw,
      pitch = village.scene.camera.pitch,
      target = village.scene.camera.target,
      zoom = village.scene.zoom;
  final double yaw, pitch, zoom;
  final SpriteStackPoint target;
  final ui.Image sky, ground;
  @override
  void paint(Canvas c, Size size) {
    final p = Paint()..filterQuality = FilterQuality.none;
    final horizon = (size.height * (.25 - (pitch - pi / 6) * .48)).clamp(
      -size.height,
      size.height,
    );
    final band = size.height * .25;
    final top = min(0.0, horizon - band);
    final height = max(size.height - top, 4 * (horizon - top));
    c.drawImageRect(
      sky,
      Rect.fromLTWH(0, 0, sky.width.toDouble(), sky.height.toDouble()),
      Rect.fromLTWH(0, top, size.width, height),
      p,
    );
    // The shoreline follows the same alpha mask as the map. Offset it in
    // screen space so that the rim remains below the grass at every yaw.
    void layer(double depth, Color? tint) {
      c.save();
      c.translate(size.width / 2, size.height / 2 + zoom * depth * cos(pitch));
      c.scale(zoom, zoom * sin(pitch));
      c.rotate(yaw);
      c.translate(-target.x, target.y);
      c.scale(.5);
      p.colorFilter = tint == null
          ? null
          : ColorFilter.mode(tint, BlendMode.srcIn);
      c.drawImage(ground, const Offset(-880, -760), p);
      c.restore();
    }

    layer(14, const Color(0xff47333c));
    layer(10, const Color(0xff925d4d));
    layer(5, const Color(0xff47522f));
    layer(0, null);
  }

  @override
  bool shouldRepaint(Terrain old) => true;
}
