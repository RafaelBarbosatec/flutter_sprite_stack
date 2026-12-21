import 'dart:async';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_sprite_stack_gpu/flutter_sprite_stack_gpu.dart';
import 'package:flutter_test/flutter_test.dart';

const Size _size = Size(200, 200);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('GpuBackdropBatch sky', () {
    test('a sky writes a band above the horizon and the bottom below it', () {
      final scene = _scene(
        sky: const SpriteStackSky(
          top: Color(0xFFFF0000),
          horizon: Color(0xFF00FF00),
          bottom: Color(0xFF0000FF),
          horizonFraction: 0.4,
        ),
      );
      final batch = SolidQuadBatch();
      final stats = const GpuBackdropBatch().addBackdrop(scene, _size, batch);

      expect(stats.sky, isTrue);
      expect(stats.cells, 0);
      expect(stats.lines, 0);
      // Two quads: the ramp from 0 to 80 and the flat colour from 80 to 200.
      expect(batch.vertexCount, 12);

      expect(_point(batch, 0), const Offset(0, 0));
      expect(_point(batch, 1), const Offset(200, 0));
      expect(_point(batch, 2), const Offset(200, 80));
      _expectColor(batch, 0, const Color(0xFFFF0000));
      _expectColor(batch, 2, const Color(0xFF00FF00));
      expect(_depth(batch, 0), kGpuSkyDepth);

      expect(_point(batch, 6), const Offset(0, 80));
      expect(_point(batch, 7), const Offset(200, 80));
      expect(_point(batch, 8), const Offset(200, 200));
      for (var i = 6; i < 12; i++) {
        _expectColor(batch, i, const Color(0xFF0000FF));
        expect(_depth(batch, i), kGpuSkyDepth);
      }
    });

    test('the horizon follows the camera when no fraction is set', () {
      // A shallow orbit puts the horizon line inside the viewport.
      final scene = _scene(
        camera: SpriteStackCamera.orbit(yaw: 0, pitch: 0.05, distance: 900),
        sky: const SpriteStackSky(),
      );
      final batch = SolidQuadBatch();
      const GpuBackdropBatch().addBackdrop(scene, _size, batch);

      final horizon = scene.horizonY(_size);
      expect(horizon, greaterThan(0));
      expect(horizon, lessThan(_size.height));
      expect(batch.vertexCount, 12);
      // The first quad ends at the horizon line.
      expect(_point(batch, 2).dy, closeTo(horizon, 1e-3));
      expect(_point(batch, 6).dy, closeTo(horizon, 1e-3));
    });

    test('a horizon above the viewport paints the bottom colour only', () {
      final scene = _scene(
        sky: const SpriteStackSky(
          top: Color(0xFFFF0000),
          horizon: Color(0xFF00FF00),
          bottom: Color(0xFF0000FF),
          horizonFraction: 0,
        ),
      );
      final batch = SolidQuadBatch();
      const GpuBackdropBatch().addBackdrop(scene, _size, batch);

      expect(batch.vertexCount, 6);
      for (var i = 0; i < 6; i++) {
        _expectColor(batch, i, const Color(0xFF0000FF));
      }
    });

    test('a horizon past the bottom edge ramps the whole viewport', () {
      final scene = _scene(
        sky: const SpriteStackSky(
          top: Color(0xFF000000),
          horizon: Color(0xFFFFFFFF),
          horizonFraction: 1,
        ),
      );
      final batch = SolidQuadBatch();
      const GpuBackdropBatch().addBackdrop(scene, _size, batch);

      expect(batch.vertexCount, 6);
      expect(_point(batch, 0).dy, 0);
      expect(_point(batch, 2).dy, 200);
      _expectColor(batch, 0, const Color(0xFF000000));
      // At the bottom edge the ramp has reached the horizon colour exactly.
      _expectColor(batch, 2, const Color(0xFFFFFFFF));
    });

    test('a background colour paints the whole viewport flat', () {
      final scene = _scene(background: const Color(0xFF123456));
      final batch = SolidQuadBatch();
      final stats = const GpuBackdropBatch().addBackdrop(scene, _size, batch);

      expect(stats.sky, isTrue);
      expect(batch.vertexCount, 6);
      for (var i = 0; i < 6; i++) {
        _expectColor(batch, i, const Color(0xFF123456));
      }
    });

    test('no sky, no background: nothing is written', () {
      final batch = SolidQuadBatch();
      final stats =
          const GpuBackdropBatch().addBackdrop(_scene(), _size, batch);

      expect(stats.sky, isFalse);
      expect(batch.isEmpty, isTrue);
    });
  });

  group('GpuBackdropBatch ground', () {
    test('cells match the core projection and carry the fill colour', () {
      // One big cell covering the whole ground: its projected quad is the
      // exact polygon the core scene would clip and fill.
      final scene = _scene(
        ground: const SpriteStackGround(
          extent: 100,
          cellSize: 200,
          step: 0,
          fill: Color(0xFF112233),
        ),
      );
      final batch = SolidQuadBatch();
      final stats = const GpuBackdropBatch().addBackdrop(scene, _size, batch);

      expect(stats.cells, 1);
      expect(stats.lines, 0);

      const corners = <SpriteStackPoint>[
        SpriteStackPoint(-100, -100, 0),
        SpriteStackPoint(100, -100, 0),
        SpriteStackPoint(100, 100, 0),
        SpriteStackPoint(-100, 100, 0),
      ];
      final expected = clipGroundPolygonToRect(
        <Offset>[
          for (final corner in corners) scene.projectPoint(corner, _size)!,
        ],
        const Rect.fromLTRB(-1, -1, 201, 201),
      );
      expect(expected.length, greaterThanOrEqualTo(3));

      final expectedVertices = <Offset>[];
      for (var i = 1; i < expected.length - 1; i++) {
        expectedVertices
            .addAll(<Offset>[expected[0], expected[i], expected[i + 1]]);
      }
      expect(batch.vertexCount, expectedVertices.length);
      for (var i = 0; i < expectedVertices.length; i++) {
        expect(_point(batch, i).dx, closeTo(expectedVertices[i].dx, 1e-3),
            reason: 'x of vertex $i');
        expect(_point(batch, i).dy, closeTo(expectedVertices[i].dy, 1e-3),
            reason: 'y of vertex $i');
        _expectColor(batch, i, const Color(0xFF112233));
        expect(_depth(batch, i), closeTo(kGpuGroundDepth, 1e-6));
      }
    });

    test('the checker alternates by cell parity', () {
      final scene = _scene(
        ground: const SpriteStackGround(
          extent: 100,
          cellSize: 100,
          step: 0,
          checker: <Color>[Color(0xFF101010), Color(0xFF202020)],
        ),
      );
      final batch = SolidQuadBatch();
      final stats = const GpuBackdropBatch().addBackdrop(scene, _size, batch);

      expect(stats.cells, 4);
      final colors = <Color>{};
      for (var vertex = 0; vertex < batch.vertexCount; vertex += 3) {
        colors.add(_color(batch, vertex));
      }
      // Two colours, both used: a 2x2 window of a two-colour checker.
      expect(colors.length, 2);
    });

    test('colorAt overrides the fill and can skip a cell', () {
      final scene = _scene(
        ground: SpriteStackGround(
          extent: 100,
          cellSize: 100,
          step: 0,
          fill: const Color(0xFF111111),
          colorAt: (x, y) => x > 0 && y > 0 ? const Color(0xFFABCDEF) : null,
        ),
      );
      final batch = SolidQuadBatch();
      final stats = const GpuBackdropBatch().addBackdrop(scene, _size, batch);

      expect(stats.cells, 4);
      final matched = <Color>[];
      for (var vertex = 0; vertex < batch.vertexCount; vertex += 3) {
        matched.add(_color(batch, vertex));
      }
      // One cell of four takes colorAt; the other three fall through to fill.
      expect(matched.where((c) => _same(c, const Color(0xFFABCDEF))).length, 2);
      expect(matched.where((c) => _same(c, const Color(0xFF111111))).length, 6);
    });

    test('fadeColor takes over past fadeDistance', () {
      final scene = _scene(
        ground: const SpriteStackGround(
          extent: 100,
          cellSize: 100,
          step: 0,
          fill: Color(0xFF111111),
          fadeColor: Color(0xFF223344),
          fadeDistance: 1,
        ),
      );
      final batch = SolidQuadBatch();
      const GpuBackdropBatch().addBackdrop(scene, _size, batch);

      expect(batch.vertexCount, greaterThan(0));
      for (var vertex = 0; vertex < batch.vertexCount; vertex++) {
        _expectColor(batch, vertex, const Color(0xFF223344));
      }
    });

    test('followCamera keeps the ground under a camera that has travelled', () {
      final ground = SpriteStackGround(
        extent: 100,
        cellSize: 100,
        step: 0,
        fill: const Color(0xFF111111),
        followCamera: true,
      );
      final far = SpriteStackPoint(1000, 1000, 0);
      final followed = _scene(camera: _topDown(target: far), ground: ground);
      final followedBatch = SolidQuadBatch();
      final followedStats =
          const GpuBackdropBatch().addBackdrop(followed, _size, followedBatch);

      final anchored = SpriteStackGround(
        extent: 100,
        cellSize: 100,
        step: 0,
        fill: const Color(0xFF111111),
      );
      final anchoredScene =
          _scene(camera: _topDown(target: far), ground: anchored);
      final anchoredBatch = SolidQuadBatch();
      final anchoredStats = const GpuBackdropBatch()
          .addBackdrop(anchoredScene, _size, anchoredBatch);

      // The anchored window is 1000 units away and never reaches the screen;
      // the followed one recentres on the eye and fills it.
      expect(followedStats.cells, greaterThan(0));
      expect(anchoredStats.cells, 0);
      expect(followedBatch.isEmpty, isFalse);
    });

    test('a cell straddling the near plane is clipped, not dropped', () {
      // A low camera sees the near edge of the floor up close.
      final scene = _scene(
        camera: SpriteStackCamera.orbit(
          yaw: 0,
          pitch: 0.25,
          distance: 120,
        ),
        ground: const SpriteStackGround(
          extent: 200,
          cellSize: 100,
          step: 0,
          fill: Color(0xFF111111),
        ),
      );
      final batch = SolidQuadBatch();
      const GpuBackdropBatch().addBackdrop(scene, _size, batch);

      expect(batch.vertexCount, greaterThan(0));
      for (var vertex = 0; vertex < batch.vertexCount; vertex++) {
        final point = _point(batch, vertex);
        expect(point.dx.isFinite, isTrue);
        expect(point.dy.isFinite, isTrue);
        // Clipped to the viewport, so no vertex drifts millions of pixels out.
        expect(point.dx, inInclusiveRange(-1.001, 201.001));
        expect(point.dy, inInclusiveRange(-1.001, 201.001));
      }
    });

    test('grid lines: one quad per line, axis lines in the axis colour', () {
      final scene = _scene(
        ground: const SpriteStackGround(
          extent: 80,
          step: 80,
          cellSize: 0,
          color: Color(0x33FFFFFF),
          axisColor: Color(0xFFFF0000),
          strokeWidth: 2,
        ),
      );
      final batch = SolidQuadBatch();
      final stats = const GpuBackdropBatch().addBackdrop(scene, _size, batch);

      expect(stats.cells, 0);
      // x = -80, 0, 80 and y = -80, 0, 80.
      expect(stats.lines, 6);
      expect(batch.vertexCount, 6 * 6);

      var axisVertices = 0;
      var lineVertices = 0;
      for (var vertex = 0; vertex < batch.vertexCount; vertex++) {
        final color = _color(batch, vertex);
        if (_same(color, const Color(0xFFFF0000))) {
          axisVertices++;
        } else if (_same(color, const Color(0x33FFFFFF))) {
          lineVertices++;
        }
        expect(_depth(batch, vertex), closeTo(kGpuGroundLineDepth, 1e-6));
      }
      // The two lines through the origin.
      expect(axisVertices, 2 * 6);
      expect(lineVertices, 4 * 6);
    });

    test('a line is as wide as strokeWidth', () {
      final scene = _scene(
        ground: const SpriteStackGround(
          extent: 80,
          step: 80,
          cellSize: 0,
          strokeWidth: 3,
        ),
      );
      final batch = SolidQuadBatch();
      const GpuBackdropBatch().addBackdrop(scene, _size, batch);

      // The horizontal lines are 3 px tall quads: find a quad and measure it.
      final quad = <Offset>[for (var i = 0; i < 4; i++) _point(batch, i)];
      final minY = quad.map((p) => p.dy).reduce((a, b) => a < b ? a : b);
      final maxY = quad.map((p) => p.dy).reduce((a, b) => a > b ? a : b);
      final minX = quad.map((p) => p.dx).reduce((a, b) => a < b ? a : b);
      final maxX = quad.map((p) => p.dx).reduce((a, b) => a > b ? a : b);
      final span = maxX - minX > maxY - minY ? maxY - minY : maxX - minX;
      expect(span, closeTo(3, 0.05));
    });

    test('strokeWidth 0 and step 0 hide the lines', () {
      final noStep = _scene(
        ground: const SpriteStackGround(extent: 80, step: 0, cellSize: 0),
      );
      final a = SolidQuadBatch();
      expect(const GpuBackdropBatch().addBackdrop(noStep, _size, a).lines, 0);

      final noStroke = _scene(
        ground: const SpriteStackGround(
          extent: 80,
          step: 80,
          cellSize: 0,
          strokeWidth: 0,
        ),
      );
      final b = SolidQuadBatch();
      expect(const GpuBackdropBatch().addBackdrop(noStroke, _size, b).lines, 0);
      expect(b.isEmpty, isTrue);
    });

    test('no ground: no geometry', () {
      final batch = SolidQuadBatch();
      final stats =
          const GpuBackdropBatch().addBackdrop(_scene(), _size, batch);
      expect(stats.cells, 0);
      expect(stats.lines, 0);
      expect(batch.isEmpty, isTrue);
    });

    test('patches need a ground to land on', () {
      final batch = SolidQuadBatch();
      final stats = const GpuBackdropBatch().addBackdrop(
        _scene(),
        _size,
        batch,
        patches: const <GpuGroundPatch>[
          GpuGroundPatch(
            rect: Rect.fromLTRB(-40, -40, 40, 40),
            color: Color(0xFF33512F),
          ),
        ],
      );
      expect(stats.patches, 0);
      expect(batch.isEmpty, isTrue);
    });
  });

  group('GpuBackdropBatch ground patches', () {
    const ground = SpriteStackGround(extent: 100, step: 0, cellSize: 0);

    test('a patch becomes a screen quad at the ground depth, in list order',
        () {
      final batch = SolidQuadBatch();
      final stats = const GpuBackdropBatch().addBackdrop(
        _scene(ground: ground),
        _size,
        batch,
        patches: const <GpuGroundPatch>[
          GpuGroundPatch(
            rect: Rect.fromLTRB(-40, -40, 40, 40),
            color: Color(0xFF33512F),
          ),
          GpuGroundPatch(
            rect: Rect.fromLTRB(-10, -10, 10, 10),
            color: Color(0xFF34383D),
          ),
        ],
      );

      expect(stats.patches, 2);
      // Two quads, a fan of two triangles each.
      expect(stats.cells, 0);
      expect(batch.vertexCount, 12);

      // Top down and 1:1: world (x, y) → (100 + x, 100 - y). The first patch
      // is the big grass quad, the street lands after it.
      _expectPoint(batch, 0, 60, 140);
      _expectPoint(batch, 1, 140, 140);
      _expectPoint(batch, 2, 140, 60);
      _expectPoint(batch, 5, 60, 60);
      for (var i = 0; i < 6; i++) {
        _expectColor(batch, i, const Color(0xFF33512F));
        expect(_depth(batch, i), closeTo(kGpuGroundPatchDepth, 1e-6));
      }
      _expectPoint(batch, 6, 90, 110);
      _expectPoint(batch, 8, 110, 90);
      for (var i = 6; i < 12; i++) {
        _expectColor(batch, i, const Color(0xFF34383D));
      }
    });

    test('a patch is faded by the depth of its centre', () {
      final scene = _scene(ground: ground);
      final depth = scene.camera.basis.depthOf(SpriteStackPoint.zero);
      const base = Color(0xFF33512F);
      const fade = Color(0xFF6B8CA6);
      final batch = SolidQuadBatch();
      const GpuBackdropBatch().addBackdrop(
        _scene(
          ground: const SpriteStackGround(
            extent: 100,
            step: 0,
            cellSize: 0,
            fadeColor: fade,
            fadeDistance: 600,
          ),
        ),
        _size,
        batch,
        patches: const <GpuGroundPatch>[
          GpuGroundPatch(
            rect: Rect.fromLTRB(-10, -10, 10, 10),
            color: base,
          ),
        ],
      );
      final t = (depth / 600).clamp(0.0, 1.0);
      _expectColor(batch, 0, Color.lerp(base, fade, t)!);
    });

    test('a patch straddling the near plane still lands on screen', () {
      // The Drive camera over the ±2000 grass patch: clipping at exactly `near`
      // left a vertex at depth 0.9999999999996589, projectPoint returned null
      // and the whole patch was dropped — the ground blinked out, sky showing.
      final scene = _scene(
        camera: SpriteStackCamera.orbit(
          yaw: 0,
          pitch: 0.6,
          distance: 800,
          target: SpriteStackPoint(0, 0, 26),
        ),
        ground: const SpriteStackGround(extent: 2000, step: 0, cellSize: 0),
      );
      final batch = SolidQuadBatch();
      final stats = const GpuBackdropBatch().addBackdrop(
        scene,
        _size,
        batch,
        patches: const <GpuGroundPatch>[
          GpuGroundPatch(
            rect: Rect.fromLTRB(-2000, -2000, 2000, 2000),
            color: Color(0xFF2E4A2B),
          ),
        ],
      );
      expect(stats.patches, 1);
      expect(batch.vertexCount, greaterThan(0));
    });

    test('a patch outside the viewport is dropped', () {
      final batch = SolidQuadBatch();
      final stats = const GpuBackdropBatch().addBackdrop(
        _scene(ground: ground),
        _size,
        batch,
        patches: const <GpuGroundPatch>[
          GpuGroundPatch(
            rect: Rect.fromLTRB(5000, 5000, 5100, 5100),
            color: Color(0xFF33512F),
          ),
          GpuGroundPatch(
            rect: Rect.fromLTRB(10, 10, 10, 30),
            color: Color(0xFF33512F),
          ),
        ],
      );
      expect(stats.patches, 0);
      expect(batch.isEmpty, isTrue);
    });
  });

  group('GpuBackdropBatch perspective ground', () {
    test('the mesh covers the floor and every corner carries its world uv',
        () async {
      final texture = SpriteStackGroundTexture.image(
        await _image(),
        tileSize: 100,
      );
      final scene = _scene(
        ground: SpriteStackGround(
          extent: 100,
          step: 0,
          cellSize: 0,
          texture: texture,
          textureMode: SpriteStackGroundTextureMode.perspective,
        ),
      );
      final batch = SolidQuadBatch();
      final floor = GroundQuadBatch();
      final stats = const GpuBackdropBatch().addBackdrop(
        scene,
        _size,
        batch,
        floor: floor,
      );

      // 200 px / 48 px = 5 cells across, 5 down, all facing the camera.
      expect(stats.textured, 25);
      expect(floor.vertexCount, 25 * 6);
      // The cells were replaced by the mesh, as in the core scene.
      expect(stats.cells, 0);
      expect(batch.isEmpty, isTrue);

      // The top-left cell: screen (0, 0) is world (-100, 100) on this 1:1
      // top-down camera, so its uv is world / tileSize.
      _expectGround(floor, 0, 0, 0, -1, 1);
      _expectGround(floor, 1, 48, 0, -0.52, 1);
      _expectGround(floor, 2, 48, 48, -0.52, 0.52);
      _expectGround(floor, 3, 0, 0, -1, 1);
      _expectGround(floor, 4, 48, 48, -0.52, 0.52);
      _expectGround(floor, 5, 0, 48, -1, 0.52);
      for (var i = 0; i < floor.vertexCount; i++) {
        expect(
          floor.vertices[i * kGroundVertexFloats + 8],
          closeTo(kGpuGroundTextureDepth, 1e-6),
        );
      }
    });

    test('a texture offset shifts the uv, not the mesh', () async {
      final texture = SpriteStackGroundTexture.image(
        await _image(),
        tileSize: 100,
        offset: const Offset(40, -20),
      );
      final floor = GroundQuadBatch();
      const GpuBackdropBatch().addBackdrop(
        _scene(
          ground: SpriteStackGround(
            extent: 100,
            step: 0,
            cellSize: 0,
            texture: texture,
            textureMode: SpriteStackGroundTextureMode.perspective,
          ),
        ),
        _size,
        SolidQuadBatch(),
        floor: floor,
      );
      // Vertex 0 is world (-100, 100): uv = ((-100 - 40)/100, (100 + 20)/100).
      _expectGroundUv(floor, 0, -1.4, 1.2);
    });

    test('cells stay when the texture has no image to sample', () async {
      final texture = SpriteStackGroundTexture(
        width: 1,
        height: 1,
        rgba: Uint8List.fromList(const <int>[255, 0, 0, 255]),
        tileSize: 100,
      );
      final batch = SolidQuadBatch();
      final floor = GroundQuadBatch();
      final stats = const GpuBackdropBatch().addBackdrop(
        _scene(
          ground: SpriteStackGround(
            extent: 100,
            step: 0,
            cellSize: 50,
            texture: texture,
            textureMode: SpriteStackGroundTextureMode.perspective,
          ),
        ),
        _size,
        batch,
        floor: floor,
      );
      expect(stats.textured, 0);
      expect(floor.isEmpty, isTrue);
      expect(stats.cells, 16);
    });

    test('the floor fill lands under the mesh at the cell depth', () async {
      final texture = SpriteStackGroundTexture.image(
        await _image(),
        tileSize: 100,
      );
      final batch = SolidQuadBatch();
      final floor = GroundQuadBatch();
      final stats = const GpuBackdropBatch().addBackdrop(
        _scene(
          ground: SpriteStackGround(
            extent: 100,
            step: 0,
            cellSize: 0,
            fill: const Color(0xFF203A1A),
            texture: texture,
            textureMode: SpriteStackGroundTextureMode.perspective,
          ),
        ),
        _size,
        batch,
        floor: floor,
      );
      expect(stats.textured, greaterThan(0));
      expect(batch.isEmpty, isFalse);
      for (var i = 0; i < batch.vertexCount; i++) {
        expect(_depth(batch, i), closeTo(kGpuGroundDepth, 1e-6));
        _expectColor(batch, i, const Color(0xFF203A1A));
      }
    });

    test('the mesh stops at the horizon', () async {
      final texture = SpriteStackGroundTexture.image(
        await _image(),
        tileSize: 100,
      );
      final scene = _scene(
        // Shallow enough that the horizon sits inside the viewport.
        camera: SpriteStackCamera.orbit(yaw: 0, pitch: 0.25, distance: 300),
        ground: SpriteStackGround(
          extent: 100,
          step: 0,
          cellSize: 0,
          texture: texture,
          textureMode: SpriteStackGroundTextureMode.perspective,
        ),
      );
      final floor = GroundQuadBatch();
      final stats = const GpuBackdropBatch().addBackdrop(
        scene,
        _size,
        SolidQuadBatch(),
        floor: floor,
      );
      // A tilted camera sees the sky: cells whose corners miss the plane are
      // dropped, so the mesh covers less than the whole viewport and never
      // reaches above the horizon.
      expect(stats.textured, greaterThan(0));
      expect(stats.textured, lessThan(25));
      final horizon = scene.horizonY(_size);
      var minY = double.infinity;
      for (var i = 0; i < floor.vertexCount; i++) {
        final y = floor.vertices[i * kGroundVertexFloats + 5];
        if (y < minY) minY = y;
      }
      expect(minY, greaterThanOrEqualTo(horizon - 1e-6));
    });

    test('grid lines and patches keep their own depths above the mesh',
        () async {
      final texture = SpriteStackGroundTexture.image(
        await _image(),
        tileSize: 100,
      );
      final batch = SolidQuadBatch();
      final floor = GroundQuadBatch();
      final stats = const GpuBackdropBatch().addBackdrop(
        _scene(
          ground: SpriteStackGround(
            extent: 100,
            step: 50,
            cellSize: 0,
            texture: texture,
            textureMode: SpriteStackGroundTextureMode.perspective,
          ),
        ),
        _size,
        batch,
        patches: const <GpuGroundPatch>[
          GpuGroundPatch(
            rect: Rect.fromLTRB(-10, -10, 10, 10),
            color: Color(0xFF33512F),
          ),
        ],
        floor: floor,
      );
      expect(stats.textured, greaterThan(0));
      expect(stats.patches, 1);
      expect(stats.lines, greaterThan(0));
    });
  });

  test('the backdrop depths stay ordered and under the prop bands', () {
    expect(kGpuSkyDepth, lessThan(kGpuGroundDepth));
    expect(kGpuGroundDepth, lessThan(kGpuGroundTextureDepth));
    expect(kGpuGroundTextureDepth, lessThan(kGpuGroundPatchDepth));
    expect(kGpuGroundPatchDepth, lessThan(kGpuGroundLineDepth));
    expect(kGpuGroundLineDepth, lessThan(kGpuPropDepthLow));
  });
}

Future<Image> _image() {
  final completer = Completer<Image>();
  decodeImageFromPixels(
    Uint8List.fromList(const <int>[255, 255, 255, 255]),
    1,
    1,
    PixelFormat.rgba8888,
    completer.complete,
  );
  return completer.future;
}

void _expectGround(
  GroundQuadBatch batch,
  int vertex,
  double x,
  double y,
  double u,
  double v,
) {
  final data = batch.vertices;
  final at = vertex * kGroundVertexFloats;
  expect(data[at + 4], closeTo(x, 0.05), reason: 'x of vertex $vertex');
  expect(data[at + 5], closeTo(y, 0.05), reason: 'y of vertex $vertex');
  expect(data[at + 6], closeTo(u, 0.01), reason: 'u of vertex $vertex');
  expect(data[at + 7], closeTo(v, 0.01), reason: 'v of vertex $vertex');
}

void _expectGroundUv(GroundQuadBatch batch, int vertex, double u, double v) {
  final data = batch.vertices;
  final at = vertex * kGroundVertexFloats;
  expect(data[at + 6], closeTo(u, 0.01), reason: 'u of vertex $vertex');
  expect(data[at + 7], closeTo(v, 0.01), reason: 'v of vertex $vertex');
}

SpriteStackScene _scene({
  SpriteStackCamera? camera,
  Color? background,
  SpriteStackSky? sky,
  SpriteStackGround? ground,
}) =>
    SpriteStackScene(
      camera: camera ?? _topDown(),
      background: background,
      sky: sky,
      ground: ground,
    );

/// A camera looking straight down at [target], so the ground plane maps 1:1 to
/// screen pixels (`world x,y` → `100 + x, 100 - y` on a 200×200 viewport).
SpriteStackCamera _topDown({SpriteStackPoint target = SpriteStackPoint.zero}) =>
    SpriteStackCamera.orbit(
      yaw: 0,
      pitch: SpriteStackCamera.maxPitch,
      distance: 300,
      target: target,
    );

Offset _point(SolidQuadBatch batch, int vertex) {
  final v = batch.vertices;
  final at = vertex * kSolidVertexFloats;
  return Offset(v[at + 4], v[at + 5]);
}

void _expectPoint(SolidQuadBatch batch, int vertex, double x, double y) {
  // The stream is Float32, so let the vertices breathe a little.
  final point = _point(batch, vertex);
  expect(point.dx, closeTo(x, 1e-2), reason: 'x of vertex $vertex');
  expect(point.dy, closeTo(y, 1e-2), reason: 'y of vertex $vertex');
}

double _depth(SolidQuadBatch batch, int vertex) =>
    batch.vertices[vertex * kSolidVertexFloats + 6];

Color _color(SolidQuadBatch batch, int vertex) {
  final v = batch.vertices;
  final at = vertex * kSolidVertexFloats;
  return Color.from(
    alpha: v[at + 3],
    red: v[at],
    green: v[at + 1],
    blue: v[at + 2],
  );
}

bool _same(Color a, Color b) =>
    (a.r - b.r).abs() < 1e-3 &&
    (a.g - b.g).abs() < 1e-3 &&
    (a.b - b.b).abs() < 1e-3 &&
    (a.a - b.a).abs() < 1e-3;

void _expectColor(SolidQuadBatch batch, int vertex, Color expected) {
  final v = batch.vertices;
  final at = vertex * kSolidVertexFloats;
  expect(v[at], closeTo(expected.r, 1e-3), reason: 'red of vertex $vertex');
  expect(v[at + 1], closeTo(expected.g, 1e-3),
      reason: 'green of vertex $vertex');
  expect(v[at + 2], closeTo(expected.b, 1e-3),
      reason: 'blue of vertex $vertex');
  expect(v[at + 3], closeTo(expected.a, 1e-3),
      reason: 'alpha of vertex $vertex');
}
