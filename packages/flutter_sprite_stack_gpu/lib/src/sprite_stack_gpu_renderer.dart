import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:vector_math/vector_math.dart' as vm;

import 'cutout_uniform.dart';
import 'footprint_atlas.dart';
import 'frame_uploads.dart';
import 'gpu/gpu.dart' as gpu;
import 'gpu_backdrop_batch.dart';
import 'gpu_scene_batch.dart';
import 'ground_quad_batch.dart';
import 'slice_quad_builder.dart';
import 'solid_quad_batch.dart';

const String _kShaderBundleName = 'sprite_stack';
const String _kPackageName = 'flutter_sprite_stack_gpu';
// Both optimizations depend on the compact instance record. Disabling
// instancing alone must restore the expanded renderer.
const bool _instancing =
    bool.fromEnvironment('SPRITE_STACK_INSTANCING', defaultValue: true);
const bool _persistent = _instancing &&
    bool.fromEnvironment('SPRITE_STACK_PERSISTENT', defaultValue: true);
const bool _partial =
    _persistent && bool.fromEnvironment('SPRITE_STACK_PARTIAL');
const bool _tightEffects = _instancing &&
    bool.fromEnvironment('SPRITE_STACK_TIGHT_EFFECTS', defaultValue: true);
const String _kVertexShaderName =
    _instancing ? 'InstanceVertex' : 'SliceVertex';

const _instanceNames = [
  'topLeft',
  'topRight',
  'bottomRight',
  'bottomLeft',
  'artTop',
  'artBottom',
  'color',
  'layer',
  'uvGradient',
  'uvBounds',
  'artGrid',
  'depthPlane',
];

final _instanceLayout = gpu.VertexLayout(buffers: [
  const gpu.VertexBuffer(strideInBytes: 8, attributes: [
    gpu.VertexAttribute(name: 'corner', format: gpu.VertexFormat.float32x2),
  ]),
  gpu.VertexBuffer(
      strideInBytes: sliceInstanceFloats * 4,
      stepMode: gpu.VertexStepMode.instance,
      attributes: [
        for (var i = 0; i < _instanceNames.length; i++)
          gpu.VertexAttribute(
              name: _instanceNames[i],
              format: gpu.VertexFormat.float32x4,
              offsetInBytes: 16 * i),
      ]),
]);
const String _kFragmentShaderName = 'SliceFragment';
const String _kInkFragmentShaderName = 'InkFragment';
const String _kSolidVertexShaderName = 'SolidVertex';
const String _kSolidFragmentShaderName = 'SolidFragment';
const String _kGroundVertexShaderName = 'GroundVertex';
const String _kGroundFragmentShaderName = 'GroundFragment';
const String _kFrameInfoUniform = 'FrameInfo';
const String _kTextureUniform = 'tex';
const String _kCutoutUniform = 'Cutout';
const String _kGroundInfoUniform = 'GroundInfo';
const String _kInkShiftUniform = 'InkShift';

/// The four directions the outline pass shifts its copy of every slice: one
/// art pixel along +-x and +-y, the four-connected dilation of the silhouette.
/// The ink stream carries one quad per slice and the vertex shader applies the
/// direction (a uniform) times the vertex's `shift` attribute.
const List<ui.Offset> _kInkShiftDirections = <ui.Offset>[
  ui.Offset(1, 0),
  ui.Offset(-1, 0),
  ui.Offset(0, 1),
  ui.Offset(0, -1),
];

/// How many render targets the renderer cycles through (per viewport size).
///
/// On native, the image a frame hands out **wraps the target's texture** — it is
/// not a copy — so a target must not be drawn into while the framework may still
/// be reading it. That read happens on the raster thread, which can be more
/// than one frame behind the widget that called `render`/`renderScene`: a
/// ring of two was not enough on a phone. Dragging the Village overview (the
/// whole town turns between frames) showed every prop blinking and, on some
/// frames, torn colour across the screen, while the chase camera — whose
/// frames are nearly identical from one to the next — looked perfect: the
/// target was reused before the raster thread had finished with it and the
/// second render landed on top of the first.
///
/// Four gives the raster thread three frames of slack. Each slot costs one
/// colour texture (private) plus one transient depth texture, so the ring is
/// cheap at the art-sized targets this renderer is meant to draw (256-512 px):
/// four 512x256 targets are ~4 MB. Raise it if a slower device still tears.
const int _kTargetRing = 4;

/// One stack to draw in a [SpriteStackGpuRenderer.render] call.
///
/// The fields mirror the arguments of [SpriteStack.render]: the pose and
/// geometry, the outline and shadow flags, and the three per-prop effects —
/// [motion] (sway / lean), [cut] (a cutaway roof or a hidden base) and
/// [roll] / [rollPivot] (a screen-space tilt).
///
/// Pass [group] instead of [stack] to draw a [SpriteStackGroup] — a parent
/// stack with children that move on their own (a chassis with steering
/// wheels). [stack] is then the group's parent. The group's children are read
/// from the group when the frame is built; [motion], [cut], [sliceStep] and
/// [frame] apply to the parent stack only, like in `SpriteStackGroup.render`.
class GpuSpriteStackDraw {
  GpuSpriteStackDraw({
    SpriteStack? stack,
    this.group,
    required this.position,
    this.yaw = 0,
    this.pitch = SpriteStack.defaultPitch,
    this.scale = 1,
    this.spacing = 1,
    this.frame = 0,
    this.sliceStep = 1,
    this.depth = 0,
    this.outline = true,
    this.outlineColor = const ui.Color(0xFF181C24),
    this.shadow = SpriteStackShadowMode.cast,
    this.shadowColor = const ui.Color(0x55000000),
    this.shadowOffset = const ui.Offset(kGpuShadowOffsetX, kGpuShadowOffsetY),
    this.motion,
    this.time = 0,
    this.cut,
    this.roll = 0,
    this.rollPivot = 0,
  })  : assert(
          stack != null || group != null,
          'Give GpuSpriteStackDraw a stack or a group.',
        ),
        assert(
          group == null || stack == null || identical(stack, group.stack),
          'The stack of a group draw is the group\'s parent stack; pass the '
          'group alone or the same stack.',
        ),
        stack = stack ?? group!.stack;

  /// The stack to draw (the parent, for a group draw); it must be packed in
  /// the renderer's atlas.
  final SpriteStack stack;

  /// A group drawn as one strip: the parent [stack] plus its children.
  ///
  /// When set, the renderer draws the group with `SliceQuadBatch.addGroup`
  /// and its outline with `addGroupInk`; the shadow needs the group packed in
  /// the footprint atlas (`SpriteStackFootprintAtlas.pack([...], groups: [...])`).
  final SpriteStackGroup? group;

  /// Bottom-centre of the ground slice, in target pixels.
  final ui.Offset position;

  /// Rotation around the vertical axis, radians.
  final double yaw;

  /// Camera tilt, `0` (edge-on) to `pi / 2` (top-down).
  final double pitch;

  /// Uniform scale.
  final double scale;

  /// Lift between slices, art pixels.
  final double spacing;

  /// Row of the frame atlas (clamped).
  final int frame;

  /// Draws every `sliceStep`th cross-section, always keeping the top one.
  final int sliceStep;

  /// Painter depth: draws with a larger value paint in front. The list passed
  /// to [SpriteStackGpuRenderer.render] is sorted by this, and each draw gets
  /// a depth band in that order.
  final double depth;

  /// Whether to draw the outline ring (the core rasteriser's four-connected
  /// one-art-pixel ring, in [outlineColor]).
  final bool outline;

  /// Ink colour of the outline ring.
  final ui.Color outlineColor;

  /// What to draw of the prop and its ground shadow, the core's
  /// `SpriteStackShadowMode`: `cast` (the default) draws both, `none` draws the
  /// prop alone and `only` draws just the shadow (no slices, no outline).
  /// Needs the renderer to have a [SpriteStackGpuRenderer.footprints] atlas
  /// with [stack] in it; without one the shadow is skipped.
  final SpriteStackShadowMode shadow;

  /// Colour of the ground shadow; its alpha is the shadow's opacity.
  final ui.Color shadowColor;

  /// Where the light throws the ground shadow, in art pixels from the ground
  /// slice centre; the core's default is (+2, +3) ([kGpuShadowOffsetX],
  /// [kGpuShadowOffsetY]). It translates the footprint mask — it does not
  /// stretch it — so a few art pixels read as the direction of the light.
  final ui.Offset shadowOffset;

  /// Per-slice deformation (sway / lean), applied at [time] seconds.
  final StackMotion? motion;

  /// Time handed to [motion], in seconds.
  final double time;

  /// Which slices are visible: a cutaway roof or a hidden base.
  final SliceCut? cut;

  /// Screen-space tilt of the finished sprite, in radians.
  final double roll;

  /// Pivot of [roll], as a fraction of the body height above the ground point.
  final double rollPivot;
}

/// Draws sprite stacks with `flutter_gpu`.
///
/// The renderer owns the atlas texture and the pipeline; each [render] call
/// writes into a fresh render target (color + depth) and returns it as a
/// [ui.Image] that Flutter can paint like any other image. One vertex buffer
/// and one draw call carry every slice of every stack in the frame; occlusion
/// comes from the depth buffer (slice lift, then the draw order) instead of a
/// per-pixel loop in Dart.
///
/// The shader bundle is loaded from the asset the build hook produces
/// (a target-specific bundle under `flutter_scene_generated/`), so the package needs
/// Flutter with Impeller on native or WebGL2 in a supported browser.
///
/// `await initialize()` once before the first [render] (loading the bundle is
/// asynchronous); after that [render] is synchronous so it can be called from
/// a frame callback.
///
/// The render targets (colour + depth) are reused: a ring of four per viewport
/// size is allocated once and cycled, so a steady frame rate creates no
/// textures — only the command buffer and the `ui.Image` handle per frame.
/// Four and not one, because the native image a frame returns wraps the target's
/// texture and the raster thread may still be reading it a few frames later
/// (see [_kTargetRing]).
///
/// The vertex streams the frame is built into are reused too: the batches are
/// cleared (`clear()` keeps the growable buffer) and the upload goes into one
/// `HostBuffer` that the renderer keeps and resets each submit — its own ring
/// of four frames of device buffers, so a block is not overwritten while the
/// previous frames may still be reading it. The command buffer cannot be
/// reused (`CommandBuffer.submit` throws on a second call and the API has no
/// reset), so that one is still created per frame.
class SpriteStackGpuRenderer {
  SpriteStackGpuRenderer({
    required this.atlas,
    this.footprints,
    GpuPixelArt pixelArt = GpuPixelArt.soft,
  })  : _pixelArt = pixelArt,
        sceneBatch = GpuSceneBatch(atlas, footprints: footprints);

  GpuPixelArt _pixelArt;

  /// Dynamic buffer payload of the most recent frame, excluding padding.
  int lastUploadBytes = 0;

  final _viewport = Float32List(2);
  late final _viewportBytes = _viewport.buffer.asByteData();
  late final _zeroShift = _inkShiftBytes(0, 0);
  late final _shifts = [
    for (final d in _kInkShiftDirections) _inkShiftBytes(d.dx, d.dy),
  ];
  final _neutralCutout = cutoutUniform().buffer.asByteData();

  // The WebGL backend's texture default is linear if no sampler is supplied.
  // Sprite (and footprint) pixels must stay nearest-filtered on every backend.
  final gpu.SamplerOptions _spriteSampler = gpu.SamplerOptions(
    minFilter: gpu.MinMagFilter.nearest,
    magFilter: gpu.MinMagFilter.nearest,
  );

  /// How body and ink sampling snaps to the core's art-pixel grid.
  ///
  /// Defaults to [GpuPixelArt.soft]: a half-art-pixel grid, between the
  /// continuous [GpuPixelArt.off] look and the core-exact [GpuPixelArt.grid].
  /// Changing it rebuilds the scratch batches (their float buffers are
  /// reallocated) and takes effect on the next frame.
  GpuPixelArt get pixelArt => _pixelArt;
  set pixelArt(GpuPixelArt value) {
    if (value == _pixelArt) return;
    _pixelArt = value;
    _bodyBatch = _makeBatch(_pixelArt);
    _inkBatch = _makeBatch(value);
  }

  /// The atlas every stack is sampled from.
  final SpriteStackAtlas atlas;

  /// Footprint masks for the ground shadows. When null, no shadow is drawn in
  /// either mode — the rest of the frame is unchanged.
  final SpriteStackFootprintAtlas? footprints;

  /// Projects a core `SpriteStackScene` for [renderScene]. Holds no GPU state,
  /// so it can also be used on its own to inspect a frame's stats headless.
  final GpuSceneBatch sceneBatch;

  /// Emits the sky / background / ground of a core `SpriteStackScene` for
  /// [renderScene]. Holds no GPU state either.
  final GpuBackdropBatch backdropBatch = const GpuBackdropBatch();

  /// Counters from the last [renderScene] call: props drawn, culled and the
  /// slice LOD saving.
  GpuSceneStats lastSceneStats = const GpuSceneStats();

  /// The scratch streams a frame is built into, reused across calls: `clear()`
  /// keeps the growable float buffer, so a steady scene stops re-allocating it
  /// every frame. Only the renderer touches them and each call clears what it
  /// fills, so nothing from the previous frame can leak into the next.
  late SliceQuadBatch _bodyBatch = _makeBatch(_pixelArt);
  SliceQuadBatch _makeBatch(GpuPixelArt mode) => _instancing
      ? instanceBatch(atlas, mode,
          retain: _persistent, tightEffects: _tightEffects)
      : SliceQuadBatch(atlas, pixelArt: mode);

  final _bodyStorage = _RetainedStream();
  final _inkStorage = _RetainedStream();
  final _shadowStorage = _RetainedStream();

  void _bindSlices(gpu.RenderPass pass, gpu.BufferView view) {
    if (_instancing) {
      pass.bindVertexBuffer(_quad ??= _createQuad());
      pass.bindVertexBuffer(view, slot: 1);
    } else {
      pass.bindVertexBuffer(view);
    }
  }

  void _drawSlices(gpu.RenderPass pass, SliceQuadBatch batch) {
    if (_instancing) {
      pass.draw(6, instanceCount: batch.vertexCount);
    } else {
      pass.draw(batch.vertexCount);
    }
  }

  gpu.BufferView? _quad;
  gpu.BufferView _createQuad() {
    final bytes = Float32List.fromList([0, 0, 1, 0, 1, 1, 0, 0, 1, 1, 0, 1])
        .buffer
        .asByteData();
    final size = bytes.lengthInBytes;
    final buffer =
        gpu.gpuContext.createDeviceBuffer(gpu.StorageMode.hostVisible, size);
    if (!buffer.overwrite(bytes, destinationOffsetInBytes: 0)) {
      gpu.gpuHost.releaseBuffer(buffer);
      throw StateError('Could not upload the shared slice quad');
    }
    buffer.flush(offsetInBytes: 0, lengthInBytes: size);
    return gpu.BufferView(buffer, offsetInBytes: 0, lengthInBytes: size);
  }

  late SliceQuadBatch _inkBatch = _makeBatch(_pixelArt);
  late final SliceQuadBatch _shadowBatch = _makeBatch(GpuPixelArt.off);
  final SolidQuadBatch _backdropBatch = SolidQuadBatch();
  final GroundQuadBatch _floorBatch = GroundQuadBatch();

  /// Pixel particles: solid quads drawn after the bodies, depth-tested against
  /// them. Stack particles ride [_bodyBatch] (they are tiny props) and the
  /// ink stream is not involved — a particle has no outline.
  final SolidQuadBatch _particleBatch = SolidQuadBatch();

  /// The staging area the frame's vertices and uniforms are written into.
  /// Kept across frames and cycled through a ring of device-buffer slots,
  /// instead of creating buffers per frame. See [GpuFrameUploads] for why it
  /// is not a `gpu.HostBuffer`.
  GpuFrameUploads? _uploads;

  gpu.ShaderLibrary? _library;
  gpu.Shader? _vertexShader;
  gpu.Shader? _fragmentShader;
  gpu.Shader? _inkFragmentShader;
  gpu.Shader? _solidVertexShader;
  gpu.Shader? _groundVertexShader;
  gpu.Shader? _groundFragmentShader;
  gpu.RenderPipeline? _pipeline;
  gpu.RenderPipeline? _inkPipeline;
  gpu.RenderPipeline? _solidPipeline;
  gpu.RenderPipeline? _groundPipeline;
  gpu.Texture? _atlasTexture;
  gpu.Texture? _footprintTexture;

  /// The perspective ground images uploaded through [prepareGroundTexture],
  /// keyed by the `ui.Image` the scene's texture holds.
  final Map<ui.Image, gpu.Texture> _groundTextures = <ui.Image, gpu.Texture>{};
  final _pendingGround = Map<ui.Image, Future<void>>.identity();
  Future<void>? _initializing;
  // A disposed renderer may be initialized again while old reads are pending.
  int _generation = 0;

  /// Reusable render targets, cycled per frame (see [_acquireTarget]).
  final List<_GpuTarget> _targets = <_GpuTarget>[];
  int _targetWidth = 0;
  int _targetHeight = 0;
  int _nextTarget = 0;

  /// The shader library loaded by [initialize]. Kept alive because the library
  /// owns the wrapped shaders.
  gpu.ShaderLibrary? get shaderLibrary => _library;

  /// Whether [initialize] has finished and [render] can be called.
  bool get isInitialized =>
      _pipeline != null &&
      _inkPipeline != null &&
      _solidPipeline != null &&
      _groundPipeline != null;

  /// Loads the shader bundle and uploads the atlas texture.
  ///
  /// Shader library loading and GPU backend initialization are asynchronous, so
  /// this must be awaited once before the first [render] call (after which
  /// [render] stays synchronous, so it can run inside a frame callback).
  /// Calls share a future until [dispose] or a failure. A failed attempt can
  /// be retried. Disposing during initialization discards the pending result.
  Future<void> initialize() => _initializing ??= _initialize(_generation);

  Future<void> _initialize(int generation) async {
    try {
      await gpu.initializeGpu();
      if (generation != _generation) return;
      final library = await _loadShaderLibrary();
      if (generation != _generation) return;
      _createResources(library);
    } catch (_) {
      if (generation == _generation) _initializing = null;
      rethrow;
    }
  }

  void _createResources(gpu.ShaderLibrary library) {
    final vertex = library[_kVertexShaderName];
    final fragment = library[_kFragmentShaderName];
    final inkFragment = library[_kInkFragmentShaderName];
    final solidVertex = library[_kSolidVertexShaderName];
    final solidFragment = library[_kSolidFragmentShaderName];
    final groundVertex = library[_kGroundVertexShaderName];
    final groundFragment = library[_kGroundFragmentShaderName];
    if (vertex == null ||
        fragment == null ||
        inkFragment == null ||
        solidVertex == null ||
        solidFragment == null ||
        groundVertex == null ||
        groundFragment == null) {
      throw StateError(
        'Shader bundle $_kShaderBundleName is missing '
        '$_kVertexShaderName, $_kFragmentShaderName, '
        '$_kInkFragmentShaderName, '
        '$_kSolidVertexShaderName, $_kSolidFragmentShaderName, '
        '$_kGroundVertexShaderName or $_kGroundFragmentShaderName.',
      );
    }
    final pipeline = gpu.gpuContext.createRenderPipeline(vertex, fragment,
        vertexLayout: _instancing ? _instanceLayout : null);
    final inkPipeline = gpu.gpuContext.createRenderPipeline(vertex, inkFragment,
        vertexLayout: _instancing ? _instanceLayout : null);
    final solidPipeline = gpu.gpuContext.createRenderPipeline(
      solidVertex,
      solidFragment,
    );
    final groundPipeline = gpu.gpuContext.createRenderPipeline(
      groundVertex,
      groundFragment,
    );

    final texture = _uploadRgba(atlas.width, atlas.height, atlas.rgbaPixels);
    final footprints = this.footprints;
    gpu.Texture? masks;
    try {
      if (footprints != null) {
        masks = _uploadRgba(
            footprints.width, footprints.height, footprints.rgbaPixels);
      }
    } catch (_) {
      gpu.gpuHost.releaseTexture(texture);
      rethrow;
    }

    // Publish only a complete set. A failed upload must leave isInitialized false.
    _library = library;
    _vertexShader = vertex;
    _fragmentShader = fragment;
    _inkFragmentShader = inkFragment;
    _solidVertexShader = solidVertex;
    _groundVertexShader = groundVertex;
    _groundFragmentShader = groundFragment;
    _pipeline = pipeline;
    _inkPipeline = inkPipeline;
    _solidPipeline = solidPipeline;
    _groundPipeline = groundPipeline;
    _atlasTexture = texture;
    _footprintTexture = masks;
  }

  gpu.Texture _uploadRgba(int width, int height, Uint8List pixels) {
    final texture = gpu.gpuContext.createTexture(
      gpu.StorageMode.hostVisible,
      width,
      height,
      format: gpu.PixelFormat.r8g8b8a8UNormInt,
      enableRenderTargetUsage: false,
      enableShaderReadUsage: true,
    );
    try {
      texture.overwrite(ByteData.sublistView(pixels));
      return texture;
    } catch (_) {
      gpu.gpuHost.releaseTexture(texture);
      rethrow;
    }
  }

  /// Resolves the target-specific bundle emitted by the Scene build hook.
  Future<gpu.ShaderLibrary> _loadShaderLibrary() async {
    final key = await gpu.resolveShaderBundleKey(
      _kShaderBundleName,
      package: _kPackageName,
    );
    final library = await gpu.loadShaderLibraryAsync(key);
    if (library == null) {
      throw StateError(
        'SpriteStackGpuRenderer could not load shader bundle $key. '
        'Did the build hook produce the shader bundle?',
      );
    }
    return library;
  }

  /// Uploads the decoded image of a perspective ground texture to the GPU, so
  /// [renderScene] can paint a scene whose `ground.textureMode` is
  /// [SpriteStackGroundTextureMode.perspective].
  ///
  /// A `ui.Image` yields its pixels asynchronously, so this is the one ground
  /// call that has to be awaited before the first frame: call it once, when
  /// the texture is loaded. Scenes without a perspective floor never need it
  /// (the mosaic mode reads its raw bytes on the CPU and is unaffected).
  ///
  /// The upload is cached by the identity of [image] — calling it again with
  /// the same image does nothing, and [hasGroundTexture] tells whether it is
  /// ready. The textures stay alive until [dispose].
  Future<void> prepareGroundTexture(ui.Image image) {
    if (_groundTextures.containsKey(image)) return Future<void>.value();
    return _pendingGround.putIfAbsent(
        image, () => _prepareGround(image, _generation));
  }

  Future<void> _prepareGround(ui.Image image, int generation) async {
    try {
      await gpu.initializeGpu();
      if (generation != _generation) return;
      final pixels = await _readImagePixels(image);
      if (generation != _generation) return;
      _groundTextures[image] = _uploadRgba(image.width, image.height, pixels);
    } finally {
      if (generation == _generation) unawaited(_pendingGround.remove(image));
    }
  }

  /// Whether [prepareGroundTexture] has uploaded [image].
  bool hasGroundTexture(ui.Image image) => _groundTextures.containsKey(image);

  /// Straight-alpha RGBA bytes of [image], like `SpriteStackGroundTexture.decode`
  /// reads for the CPU path: partially transparent texels must keep their
  /// colour instead of arriving premultiplied.
  Future<Uint8List> _readImagePixels(ui.Image image) async {
    ByteData? data;
    try {
      data = await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
    } on Object {
      data = null;
    }
    data ??= await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (data == null) {
      throw StateError('Could not read the pixels of the ground texture');
    }
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }

  /// Renders [draws] into a [width] x [height] texture and returns it.
  ///
  /// [clearColor] starts the target; anything not covered by a slice keeps it.
  /// [draws] are painted in ascending [GpuSpriteStackDraw.depth], and inside a
  /// stack higher slices are in front of lower ones.
  ///
  /// The returned image is owned by the caller: dispose it when done. The
  /// colour and depth targets are reused (a ring of four per viewport size), so
  /// the image is a fresh handle over a recycled texture — finish with it
  /// before the same target comes round again, which is what
  /// `SpriteStackGpuFrame`'s one-frame disposal deferral buys.
  ui.Image render({
    required int width,
    required int height,
    required List<GpuSpriteStackDraw> draws,
    ui.Color clearColor = const ui.Color(0x00000000),
  }) {
    _requireInitialized();
    final batch = _bodyBatch..clear();
    final ink = _inkBatch..clear();
    final shadows = _shadowBatch..clear();
    _buildBatch(batch, ink, shadows, draws);
    return _submit(
      batch: batch,
      ink: ink,
      shadows: shadows,
      width: width,
      height: height,
      clearColor: clearColor,
    );
  }

  /// Renders the objects of a core [SpriteStackScene] into a [width] x
  /// [height] texture and returns it.
  ///
  /// The scene's own camera, zoom, culling thresholds and slice LOD decide
  /// what is drawn and where; [sceneBatch] turns that into quads and the GPU
  /// draws them in one call. Every stack the scene draws must be packed in
  /// [atlas].
  ///
  /// The backdrop of the scene — its `sky` gradient (or `background` colour)
  /// and its `ground` grid — is painted first, in the same render pass, by
  /// [backdropBatch]. Translucent shadows blend over the floor without
  /// writing depth. Bodies then write scene depth for the outline pass.
  ///
  /// `scene.cutout` works too: the window is resolved from the scene, a prop
  /// nearer than the subject whose bounds touch it is flagged in its vertices,
  /// and the shaders punch the disc (or fade the prop) for that prop only —
  /// revealing what the painter already drew behind it, like the CPU's
  /// `saveLayer` + `dstOut`.
  ///
  /// The stats of the frame land in [lastSceneStats]; the returned image is
  /// owned by the caller, dispose it when done. Native frames wrap a target
  /// from the renderer's reusable ring; web frames are snapshots.
  ///
  /// Call it at most once per display frame. Repeated submissions during a
  /// drag can recycle a target that the compositor is still reading. Accumulate
  /// camera changes in gesture callbacks and render once from the ticker.
  ///
  /// [ground] paints extra floor rectangles on top of the scene's own ground
  /// cells (streets, sidewalks, lawns — see [GpuGroundPatch]). They need a
  /// `scene.ground` with a positive `extent` to be emitted; the scene's grid
  /// lines stay above them.
  ///
  /// A ground in [SpriteStackGroundTextureMode.perspective] is drawn as a
  /// textured mesh from the texture's image. The image must have been uploaded
  /// with [prepareGroundTexture] first; without it `renderScene` throws, since
  /// a frame without its texture is a bug in the call order, not something to
  /// paint around. The texture quad count lands in
  /// `lastSceneStats.groundTextured`.
  ui.Image renderScene({
    required SpriteStackScene scene,
    required int width,
    required int height,
    ui.Color clearColor = const ui.Color(0x00000000),
    List<GpuGroundPatch>? ground,
  }) {
    _requireInitialized();
    final batch = _bodyBatch..clear();
    final ink = _inkBatch..clear();
    final shadows = _shadowBatch..clear();
    final particleBatch = _particleBatch..clear();
    final size = ui.Size(width.toDouble(), height.toDouble());
    final stats = sceneBatch.addScene(
      scene,
      size,
      batch,
      ink: ink,
      shadows: shadows,
      particles: particleBatch,
    );
    final backdrop = _backdropBatch..clear();
    final floor = _floorBatch..clear();
    final backdropStats = backdropBatch.addBackdrop(
      scene,
      size,
      backdrop,
      patches: ground,
      floor: floor,
    );
    var floorTexture = _groundTextures[scene.ground?.texture?.image];
    if (!floor.isEmpty && floorTexture == null) {
      throw StateError(
        'renderScene: the scene ground uses the perspective texture but its '
        'image has not been uploaded. Await '
        'renderer.prepareGroundTexture(ground.texture.image) once before '
        'rendering this scene.',
      );
    }
    if (floor.isEmpty) floorTexture = null;
    lastSceneStats = stats.withBackdrop(backdropStats);
    return _submit(
      batch: batch,
      ink: ink,
      outlineRanges: sceneBatch.outlineRanges,
      shadows: shadows,
      writeShadowDepth: false,
      backdrop: backdrop,
      floor: floor,
      particles: particleBatch,
      floorTexture: floorTexture,
      width: width,
      height: height,
      clearColor: clearColor,
      groundTexture: scene.ground?.texture,
      cutoutWindow: scene.cutout?.resolve(scene, size),
      cutout: scene.cutout,
    );
  }

  void _requireInitialized() {
    if (!isInitialized) {
      throw StateError(
        'SpriteStackGpuRenderer.initialize() must be awaited before render().',
      );
    }
  }

  ui.Image _submit({
    required SliceQuadBatch batch,
    SliceQuadBatch? ink,
    List<({int bodyStart, int bodyEnd, int inkStart, int inkEnd})>?
        outlineRanges,
    SliceQuadBatch? shadows,
    bool writeShadowDepth = true,
    SolidQuadBatch? backdrop,
    GroundQuadBatch? floor,
    SolidQuadBatch? particles,
    gpu.Texture? floorTexture,
    SpriteStackGroundTexture? groundTexture,
    required int width,
    required int height,
    required ui.Color clearColor,
    SpriteStackCutoutWindow? cutoutWindow,
    SpriteStackSceneCutout? cutout,
  }) {
    final context = gpu.gpuContext;
    lastUploadBytes = 0;
    final readers = <_ResidentBuffer>[];
    final hasBackdrop = backdrop != null && !backdrop.isEmpty;
    final hasFloor = floor != null &&
        !floor.isEmpty &&
        floorTexture != null &&
        groundTexture != null;
    final hasInk = ink != null && !ink.isEmpty;
    final hasParticles = particles != null && !particles.isEmpty;
    final hasShadows =
        shadows != null && !shadows.isEmpty && _footprintTexture != null;

    final target = _acquireTarget(width, height);
    final depthTexture = target.depth;

    final commands = context.createCommandBuffer();
    final pass = commands.createRenderPass(
      gpu.RenderTarget.singleColor(
        gpu.ColorAttachment(
          texture: target.color,
          loadAction: gpu.LoadAction.clear,
          storeAction: gpu.StoreAction.store,
          clearValue: vm.Vector4(
            clearColor.r,
            clearColor.g,
            clearColor.b,
            clearColor.a,
          ),
        ),
        depthStencilAttachment: gpu.DepthStencilAttachment(
          texture: depthTexture,
          depthClearValue: 0,
          depthStoreAction: gpu.StoreAction.dontCare,
        ),
      ),
    );

    pass.setViewport(gpu.Viewport(width: width, height: height));
    pass.setPrimitiveType(gpu.PrimitiveType.triangle);
    pass.setCullMode(gpu.CullMode.none);
    pass.setDepthCompareOperation(gpu.CompareFunction.greaterEqual);
    pass.setDepthWriteEnable(true);
    pass.setColorBlendEnable(true);
    final normalBlend = gpu.ColorBlendEquation(
      colorBlendOperation: gpu.BlendOperation.add,
      sourceColorBlendFactor: gpu.BlendFactor.sourceAlpha,
      destinationColorBlendFactor: gpu.BlendFactor.oneMinusSourceAlpha,
      alphaBlendOperation: gpu.BlendOperation.add,
      sourceAlphaBlendFactor: gpu.BlendFactor.one,
      destinationAlphaBlendFactor: gpu.BlendFactor.oneMinusSourceAlpha,
    );
    pass.setColorBlendEquation(normalBlend);

    if (!batch.isEmpty ||
        hasBackdrop ||
        hasFloor ||
        hasInk ||
        hasShadows ||
        hasParticles) {
      final host = (_uploads ??= GpuFrameUploads(context))..reset();
      _viewport[0] = width.toDouble();
      _viewport[1] = height.toDouble();
      final frameInfo = host.emplace(_viewportBytes);
      late final cutoutView = host.emplace(_cutoutBytes(cutoutWindow, cutout));
      late final zeroShift = host.emplace(_zeroShift);

      // The backdrop first: sky at depth 0 and the ground at 0.004..0.006, so
      // every prop (0.02 and up) paints over it.
      if (hasBackdrop) {
        // Every block starts from a clean binding state. `flutter_gpu`'s pass
        // keeps every texture binding it was handed (keyed by the shader's
        // own binding, in an unordered_map) and re-posts all of them on each
        // draw, so two shaders that sample a `tex` at the same descriptor slot
        // collide and the map's iteration order decides the winner. Clearing
        // here and re-binding what the block needs keeps each draw
        // self-contained: without it the body pass sampled the ground's
        // texture instead of the atlas (props came out as green silhouettes
        // with only the ink outline showing).
        pass.clearBindings();
        final solidStream = backdrop.vertices;
        final solidView = host.emplace(
          solidStream.buffer.asByteData(
            solidStream.offsetInBytes,
            solidStream.lengthInBytes,
          ),
        );
        pass.bindPipeline(_solidPipeline!);
        pass.bindVertexBuffer(solidView);
        pass.bindUniform(
          _solidVertexShader!.getUniformSlot(_kFrameInfoUniform),
          frameInfo,
        );
        pass.draw(backdrop.vertexCount);
      }

      // The perspective ground mesh: one textured quad per screen-space cell,
      // in its own pipeline because it samples the ground image instead of the
      // prop atlas. Its depth sits between the ground cells / flat fill below
      // and the patches and grid lines above, so the order the solid batch was
      // drawn in does not matter: the depth test keeps the patches on top.
      if (hasFloor) {
        pass.clearBindings();
        final floorMesh = floor;
        final floorGpuTexture = floorTexture;
        final textureSettings = groundTexture;
        final floorStream = floorMesh.vertices;
        final floorView = host.emplace(
          floorStream.buffer.asByteData(
            floorStream.offsetInBytes,
            floorStream.lengthInBytes,
          ),
        );
        final groundInfo = host.emplace(_groundInfoBytes(textureSettings));
        pass.bindPipeline(_groundPipeline!);
        pass.bindVertexBuffer(floorView);
        pass.bindUniform(
          _groundVertexShader!.getUniformSlot(_kFrameInfoUniform),
          frameInfo,
        );
        pass.bindUniform(
          _groundFragmentShader!.getUniformSlot(_kGroundInfoUniform),
          groundInfo,
        );
        pass.bindTexture(
          _groundFragmentShader!.getUniformSlot(_kTextureUniform),
          floorGpuTexture,
          sampler: _groundSampler(textureSettings),
        );
        pass.draw(floorMesh.vertexCount);
      }

      // The ground shadows are masked quads, so they ride the ink pipeline
      // with the footprint texture instead of the atlas: the vertex carries
      // the shadow colour and the mask's alpha is the coverage.
      if (hasShadows) {
        pass.clearBindings();
        final shadowView = _shadowStorage.upload(host, shadows, readers);
        pass.bindPipeline(_inkPipeline!);
        _bindSlices(pass, shadowView);
        pass.bindUniform(
          _vertexShader!.getUniformSlot(_kFrameInfoUniform),
          frameInfo,
        );
        pass.bindUniform(
          _inkFragmentShader!.getUniformSlot(_kCutoutUniform),
          cutoutView,
        );
        pass.bindUniform(
          _vertexShader!.getUniformSlot(_kInkShiftUniform),
          zeroShift,
        );
        pass.bindTexture(
          _inkFragmentShader!.getUniformSlot(_kTextureUniform),
          _footprintTexture!,
          sampler: _spriteSampler,
        );
        // Coplanar scene shadows interpolate the same depth through different
        // triangles. Rounding can otherwise reject part of a second shadow.
        // Keep the floor depth test and the flat API's explicit depth bands.
        if (!writeShadowDepth) pass.setDepthWriteEnable(false);
        _drawSlices(pass, shadows);
        if (!writeShadowDepth) pass.setDepthWriteEnable(true);
      }

      late final bodyView = _bodyStorage.upload(host, batch, readers);
      if (!batch.isEmpty) {
        pass.clearBindings();
        final vertexView = bodyView;
        pass.bindPipeline(_pipeline!);
        _bindSlices(pass, vertexView);
        pass.bindUniform(
          _vertexShader!.getUniformSlot(_kFrameInfoUniform),
          frameInfo,
        );
        pass.bindUniform(
          _fragmentShader!.getUniformSlot(_kCutoutUniform),
          cutoutView,
        );
        pass.bindUniform(
          _vertexShader!.getUniformSlot(_kInkShiftUniform),
          zeroShift,
        );
        pass.bindTexture(
          _fragmentShader!.getUniformSlot(_kTextureUniform),
          _atlasTexture!,
          sampler: _spriteSampler,
        );
        _drawSlices(pass, batch);
      }

      // Each range gets a stencil silhouette independent of scene depth.
      // Only disjoint silhouettes can share the same stencil reference.
      // The ink is depth tested against the completed scene as usual.
      if (hasInk) {
        final inkView = _inkStorage.upload(host, ink, readers);
        void bindBodyMask() {
          pass.clearBindings();
          pass.bindPipeline(_pipeline!);
          pass.bindUniform(
              _vertexShader!.getUniformSlot(_kFrameInfoUniform), frameInfo);
          pass.bindUniform(
              _vertexShader!.getUniformSlot(_kInkShiftUniform), zeroShift);
          pass.bindUniform(
              _fragmentShader!.getUniformSlot(_kCutoutUniform), cutoutView);
          pass.bindTexture(
              _fragmentShader!.getUniformSlot(_kTextureUniform), _atlasTexture!,
              sampler: _spriteSampler);
        }

        void bindInk() {
          pass.clearBindings();
          pass.bindPipeline(_inkPipeline!);
          pass.bindUniform(
              _vertexShader!.getUniformSlot(_kFrameInfoUniform), frameInfo);
          pass.bindUniform(
              _inkFragmentShader!.getUniformSlot(_kCutoutUniform), cutoutView);
          pass.bindTexture(_inkFragmentShader!.getUniformSlot(_kTextureUniform),
              _atlasTexture!,
              sampler: _spriteSampler);
        }

        // All outlines use the same four translations for this frame.
        final shiftViews = [for (final shift in _shifts) host.emplace(shift)];
        final shiftSlot = _vertexShader!.getUniformSlot(_kInkShiftUniform);
        void drawInk(gpu.BufferView view, int count) {
          _bindSlices(pass, view);
          for (final shift in shiftViews) {
            pass.bindUniform(shiftSlot, shift);
            if (_instancing) {
              pass.draw(6, instanceCount: count);
            } else {
              pass.draw(count);
            }
          }
        }

        if (outlineRanges == null) {
          // Flat draws have painter depth bands, with ink behind their body.
          bindInk();
          drawInk(inkView, ink.vertexCount);
        } else {
          final preserveColor = gpu.ColorBlendEquation(
            colorBlendOperation: gpu.BlendOperation.add,
            sourceColorBlendFactor: gpu.BlendFactor.zero,
            destinationColorBlendFactor: gpu.BlendFactor.one,
            alphaBlendOperation: gpu.BlendOperation.add,
            sourceAlphaBlendFactor: gpu.BlendFactor.zero,
            destinationAlphaBlendFactor: gpu.BlendFactor.one,
          );
          gpu.BufferView rangeView(
              gpu.BufferView view, int total, int start, int end) {
            final stride = view.lengthInBytes ~/ total;
            return gpu.BufferView(view.buffer,
                offsetInBytes: view.offsetInBytes + start * stride,
                lengthInBytes: (end - start) * stride);
          }

          void drawRange(int count) {
            if (_instancing) {
              pass.draw(6, instanceCount: count);
            } else {
              pass.draw(count);
            }
          }

          final mark = gpu.StencilConfig(
            depthStencilPassOperation: gpu.StencilOperation.setToReferenceValue,
          );
          final outside = gpu.StencilConfig(
            compareFunction: gpu.CompareFunction.notEqual,
            writeMask: 0,
          );
          final erase = gpu.StencilConfig(
            depthStencilPassOperation: gpu.StencilOperation.zero,
          );
          // Stencil starts at zero. A fresh reference makes all previous
          // silhouettes irrelevant, even where two objects overlap. Before
          // recycling the 8-bit IDs, replay the preceding masks as one span.
          var reference = 0, spanStart = 0, spanEnd = 0;
          for (final range in outlineRanges) {
            bindBodyMask();
            pass.setDepthWriteEnable(false);
            pass.setDepthCompareOperation(gpu.CompareFunction.always);
            pass.setColorBlendEquation(preserveColor);
            if (reference == 255) {
              pass.setStencilConfig(erase);
              _bindSlices(pass,
                  rangeView(bodyView, batch.vertexCount, spanStart, spanEnd));
              drawRange(spanEnd - spanStart);
              reference = 0;
            }
            if (reference == 0) spanStart = range.bodyStart;
            spanEnd = range.bodyEnd;
            pass.setStencilReference(++reference);
            pass.setStencilConfig(mark);
            _bindSlices(
                pass,
                rangeView(bodyView, batch.vertexCount, range.bodyStart,
                    range.bodyEnd));
            drawRange(range.bodyEnd - range.bodyStart);

            bindInk();
            pass.setDepthCompareOperation(gpu.CompareFunction.greaterEqual);
            pass.setDepthWriteEnable(true);
            pass.setColorBlendEquation(normalBlend);
            pass.setStencilConfig(outside);
            drawInk(
                rangeView(
                    inkView, ink.vertexCount, range.inkStart, range.inkEnd),
                range.inkEnd - range.inkStart);
          }
          pass.setStencilReference(0);
          pass.setStencilConfig(gpu.StencilConfig());
          pass.setDepthCompareOperation(gpu.CompareFunction.greaterEqual);
          pass.setDepthWriteEnable(true);
          pass.setColorBlendEquation(normalBlend);
        }
      }

      // Pixel particles last, as solid quads. They are translucent, so they
      // cannot ride the body stream (a prop drawn after one would be depth-
      // rejected instead of showing through it); drawn after every body, the
      // depth test alone hides the ones a prop stands in front of.
      if (hasParticles) {
        pass.clearBindings();
        final particleStream = particles.vertices;
        final particleView = host.emplace(
          particleStream.buffer.asByteData(
            particleStream.offsetInBytes,
            particleStream.lengthInBytes,
          ),
        );
        pass.bindPipeline(_solidPipeline!);
        pass.bindVertexBuffer(particleView);
        pass.bindUniform(
          _solidVertexShader!.getUniformSlot(_kFrameInfoUniform),
          frameInfo,
        );
        pass.draw(particles.vertexCount);
      }
      lastUploadBytes = host.bytesWritten;
    }

    if (readers.isEmpty) {
      commands.submit();
    } else {
      _submitWithReaders(commands, readers);
    }
    return target.color.asImage();
  }

  /// Picks the render target for the next frame, allocating the ring on first
  /// use or after a size change.
  ///
  /// A viewport change retires the whole ring (the old textures are dropped and
  /// collected); its replacement is filled lazily, one target per frame until
  /// [_kTargetRing] is reached, so a resize costs a single allocation.
  _GpuTarget _acquireTarget(int width, int height) {
    final context = gpu.gpuContext;
    if (width != _targetWidth || height != _targetHeight) {
      _releaseTargets();
      _targetWidth = width;
      _targetHeight = height;
      _nextTarget = 0;
    }
    if (_targets.length < _kTargetRing) {
      final color = context.createTexture(
        gpu.StorageMode.devicePrivate,
        width,
        height,
        format: context.defaultColorFormat,
        enableRenderTargetUsage: true,
        enableShaderReadUsage: true,
      );
      try {
        final depth = context.createTexture(
          gpu.StorageMode.deviceTransient,
          width,
          height,
          format: context.defaultDepthStencilFormat,
          enableRenderTargetUsage: true,
        );
        _targets.add(_GpuTarget(color: color, depth: depth));
      } catch (_) {
        gpu.gpuHost.releaseTexture(color);
        rethrow;
      }
    }
    final target = _targets[_nextTarget % _targets.length];
    _nextTarget++;
    return target;
  }

  /// The `Cutout` uniform block of a pass: centre, radius, the inner edge of
  /// the feather (1 - `feather`), the fade opacity, the mode (0 hole, 1 fade),
  /// the style (0 soft, 1 pixel dither) and the dither cell side. Neutral when
  /// the pass has no cutout, although no vertex carries the flag then anyway.
  ByteData _cutoutBytes(
    SpriteStackCutoutWindow? window,
    SpriteStackSceneCutout? cutout,
  ) =>
      window == null && cutout == null
          ? _neutralCutout
          : cutoutUniform(window: window, cutout: cutout).buffer.asByteData();

  /// The `InkShift` uniform block: the screen direction (one of
  /// [_kInkShiftDirections], or `(0, 0)` for the body and the shadows) the
  /// vertex shader multiplies by the vertex's `shift` attribute.
  ByteData _inkShiftBytes(double dx, double dy) =>
      Float32List.fromList(<double>[dx, dy]).buffer.asByteData();

  /// The `GroundInfo` uniform block: one float, `1` when the ground texture
  /// tiles and `0` when it is a decal (see `shaders/ground.frag`).
  ByteData _groundInfoBytes(SpriteStackGroundTexture texture) =>
      Float32List.fromList(<double>[texture.repeat ? 1 : 0])
          .buffer
          .asByteData();

  /// Sampler for the ground image: nearest or bilinear from the texture's
  /// [SpriteStackGroundTexture.filterQuality], tile or clamp from its
  /// [SpriteStackGroundTexture.repeat].
  ///
  /// There are no mipmaps in the upload (the API has no mip level for a
  /// sampled texture), so `FilterQuality.medium` degrades to bilinear here.
  gpu.SamplerOptions _groundSampler(SpriteStackGroundTexture texture) {
    final filter = texture.filterQuality == ui.FilterQuality.none
        ? gpu.MinMagFilter.nearest
        : gpu.MinMagFilter.linear;
    final address = texture.repeat
        ? gpu.SamplerAddressMode.repeat
        : gpu.SamplerAddressMode.clampToEdge;
    return gpu.SamplerOptions(
      minFilter: filter,
      magFilter: filter,
      mipFilter: gpu.MipFilter.nearest,
      widthAddressMode: address,
      heightAddressMode: address,
    );
  }

  /// Sorts the draws back to front and gives each one a depth band: band `i`
  /// is `0.02 + i / n * 0.96 ..`, so the next draw's lowest slice still wins a
  /// `greaterEqual` test over the previous draw's highest one. Inside the band
  /// the first slots are the shadow (see [GpuSceneBatch.shadowBandFraction])
  /// and the outline ([GpuSceneBatch.inkBandFraction]); the body slices take
  /// the rest, exactly like the scene path.
  void _buildBatch(
    SliceQuadBatch batch,
    SliceQuadBatch ink,
    SliceQuadBatch shadows,
    List<GpuSpriteStackDraw> draws,
  ) {
    final sorted = List<GpuSpriteStackDraw>.of(draws)
      ..sort((a, b) => a.depth.compareTo(b.depth));
    final count = sorted.length;
    final stride = count == 0 ? 0.0 : 0.96 / count;
    final footprints = this.footprints;
    for (var i = 0; i < count; i++) {
      final draw = sorted[i];
      final bandLow = kGpuPropDepthLow + i * stride;
      final group = draw.group;
      final shadowDepth =
          bandLow + stride * GpuSceneBatch.shadowBandFraction * 0.5;
      final inkDepth = bandLow + stride * GpuSceneBatch.inkBandFraction * 0.5;
      final bodyLow = bandLow + stride * GpuSceneBatch.inkBandFraction;
      // What this draw makes of the prop and its shadow: `only` keeps the
      // shadow and drops the slices and the ink, `none` the other way round.
      final drawShadow = draw.shadow != SpriteStackShadowMode.none;
      final drawBody = draw.shadow != SpriteStackShadowMode.only;
      if (group != null) {
        if (footprints != null &&
            drawShadow &&
            footprints.containsGroup(group)) {
          shadows.addGroupFootprint(
            group,
            position: draw.position,
            footprints: footprints,
            color: draw.shadowColor,
            depth: shadowDepth,
            yaw: draw.yaw,
            pitch: draw.pitch,
            scale: draw.scale,
            spacing: draw.spacing,
            frame: draw.frame,
            roll: draw.roll,
            rollPivot: draw.rollPivot,
            shadowOffset: draw.shadowOffset,
          );
        }
        if (draw.outline && drawBody) {
          ink.addGroupInk(
            group,
            position: draw.position,
            color: draw.outlineColor,
            depth: inkDepth,
            shift: draw.scale,
            yaw: draw.yaw,
            pitch: draw.pitch,
            scale: draw.scale,
            spacing: draw.spacing,
            frame: draw.frame,
            sliceStep: draw.sliceStep,
            motion: draw.motion,
            time: draw.time,
            cut: draw.cut,
            roll: draw.roll,
            rollPivot: draw.rollPivot,
          );
        }
        if (drawBody) {
          batch.addGroup(
            group,
            position: draw.position,
            yaw: draw.yaw,
            pitch: draw.pitch,
            scale: draw.scale,
            spacing: draw.spacing,
            frame: draw.frame,
            sliceStep: draw.sliceStep,
            depthLow: bodyLow,
            depthHigh: bandLow + stride,
            motion: draw.motion,
            time: draw.time,
            cut: draw.cut,
            roll: draw.roll,
            rollPivot: draw.rollPivot,
          );
        }
        continue;
      }
      if (footprints != null && drawShadow && footprints.contains(draw.stack)) {
        shadows.addFootprint(
          draw.stack,
          position: draw.position,
          uvRect: footprints.uvRectFor(draw.stack, frame: draw.frame),
          color: draw.shadowColor,
          depth: shadowDepth,
          yaw: draw.yaw,
          pitch: draw.pitch,
          scale: draw.scale,
          spacing: draw.spacing,
          frame: draw.frame,
          roll: draw.roll,
          rollPivot: draw.rollPivot,
          shadowOffset: draw.shadowOffset,
        );
      }
      if (draw.outline && drawBody) {
        ink.addInk(
          draw.stack,
          position: draw.position,
          color: draw.outlineColor,
          depth: inkDepth,
          shift: draw.scale,
          yaw: draw.yaw,
          pitch: draw.pitch,
          scale: draw.scale,
          spacing: draw.spacing,
          frame: draw.frame,
          sliceStep: draw.sliceStep,
          motion: draw.motion,
          time: draw.time,
          cut: draw.cut,
          roll: draw.roll,
          rollPivot: draw.rollPivot,
        );
      }
      if (drawBody) {
        batch.addStack(
          draw.stack,
          position: draw.position,
          yaw: draw.yaw,
          pitch: draw.pitch,
          scale: draw.scale,
          spacing: draw.spacing,
          frame: draw.frame,
          sliceStep: draw.sliceStep,
          depthLow: bodyLow,
          depthHigh: bandLow + stride,
          motion: draw.motion,
          time: draw.time,
          cut: draw.cut,
          roll: draw.roll,
          rollPivot: draw.rollPivot,
        );
      }
    }
  }

  /// Drops the GPU resources. Scene Core can release web textures and buffers
  /// explicitly; on native the host defers to Flutter GPU's own lifetime.
  void dispose() {
    _generation++;
    _pendingGround.clear();
    final atlasTexture = _atlasTexture;
    if (atlasTexture != null) gpu.gpuHost.releaseTexture(atlasTexture);
    final footprintTexture = _footprintTexture;
    if (footprintTexture != null) {
      gpu.gpuHost.releaseTexture(footprintTexture);
    }
    _atlasTexture = null;
    _footprintTexture = null;
    for (final texture in _groundTextures.values) {
      gpu.gpuHost.releaseTexture(texture);
    }
    _groundTextures.clear();
    final quad = _quad;
    if (quad != null) gpu.gpuHost.releaseBuffer(quad.buffer);
    _quad = null;
    _bodyStorage.dispose();
    _inkStorage.dispose();
    _shadowStorage.dispose();
    _uploads?.dispose();
    _uploads = null;
    _releaseTargets();
    _targetWidth = 0;
    _targetHeight = 0;
    _nextTarget = 0;
    _pipeline = null;
    _inkPipeline = null;
    _solidPipeline = null;
    _groundPipeline = null;
    _initializing = null;
    _vertexShader = null;
    _fragmentShader = null;
    _inkFragmentShader = null;
    _solidVertexShader = null;
    _groundVertexShader = null;
    _groundFragmentShader = null;
    _library = null;
  }

  void _releaseTargets() {
    for (final target in _targets) {
      gpu.gpuHost.releaseTexture(target.color);
      gpu.gpuHost.releaseTexture(target.depth);
    }
    _targets.clear();
  }
}

/// One reusable render target: the colour texture a frame is drawn into and
/// the depth texture that resolves its slices, allocated together.
class _GpuTarget {
  _GpuTarget({required this.color, required this.depth});

  final gpu.Texture color;
  final gpu.Texture depth;
}

// Multiple submissions may read an unchanged buffer concurrently. Writes
// must wait for every reader, even when a render target has been recycled.
void _submitWithReaders(
    gpu.CommandBuffer commands, List<_ResidentBuffer> readers) {
  for (final slot in readers) {
    slot.readers++;
  }
  void complete(gpu.CompletionStatus status) {
    for (final slot in readers) {
      slot.readers--;
      if (status != gpu.CompletionStatus.successful) slot.revision = -1;
    }
  }

  try {
    commands.submit(completionCallback: complete);
  } catch (_) {
    complete(gpu.CompletionStatus.error);
    rethrow;
  }
}

class _ResidentBuffer {
  _ResidentBuffer(this.view);
  final gpu.BufferView view;
  int revision = -1;
  int readers = 0;
}

// Promote repeated or sparsely changing streams. A busy copy is read-only.
// Each idle copy is patched from its own revision, never from the last draw.
class _RetainedStream {
  SliceQuadBatch? _owner;
  int _revision = -1;
  int _length = 0;
  final _slots = <_ResidentBuffer>[];

  gpu.BufferView upload(GpuFrameUploads host, SliceQuadBatch batch,
      List<_ResidentBuffer> readers) {
    final bytes = ByteData.sublistView(batch.vertices);
    if (!_persistent) return host.emplace(bytes);
    final length = bytes.lengthInBytes;
    final revision = streamRevision(batch);
    final writes = revision - _revision;
    if (!identical(batch, _owner) ||
        length != _length ||
        (writes != 0 && (!_partial || writes * 2 >= batch.vertexCount))) {
      dispose();
      _owner = batch;
      _revision = revision;
      _length = length;
      return host.emplace(bytes);
    }
    _revision = revision;

    _ResidentBuffer? idle;
    for (final slot in _slots) {
      if (slot.revision == revision) {
        if (_partial) readers.add(slot);
        return slot.view;
      }
      if (slot.readers == 0 &&
          (idle == null || slot.revision > idle.revision)) {
        idle = slot;
      }
    }

    if (idle == null) {
      if (_slots.length >= 3) return host.emplace(bytes);
      final buffer = gpu.gpuContext
          .createDeviceBuffer(gpu.StorageMode.hostVisible, length);
      idle = _ResidentBuffer(
          gpu.BufferView(buffer, offsetInBytes: 0, lengthInBytes: length));
      _slots.add(idle);
    }

    final slot = idle;
    final patches = streamPatches(batch, slot.revision);
    // A failed or interrupted write must never become a valid cache hit.
    slot.revision = -1;
    final buffer = slot.view.buffer;
    for (final patch in patches ?? [(start: 0, end: length)]) {
      final data = ByteData.sublistView(bytes, patch.start, patch.end);
      if (!buffer.overwrite(data, destinationOffsetInBytes: patch.start)) {
        _slots.remove(slot);
        gpu.gpuHost.releaseBuffer(buffer);
        return host.emplace(bytes);
      }
      buffer.flush(
          offsetInBytes: patch.start, lengthInBytes: data.lengthInBytes);
      host.bytesWritten += data.lengthInBytes;
    }
    slot.revision = revision;
    if (_partial) readers.add(slot);
    return slot.view;
  }

  void dispose() {
    for (final slot in _slots) {
      gpu.gpuHost.releaseBuffer(slot.view.buffer);
    }
    _slots.clear();
    _owner = null;
    _revision = -1;
    _length = 0;
  }
}
