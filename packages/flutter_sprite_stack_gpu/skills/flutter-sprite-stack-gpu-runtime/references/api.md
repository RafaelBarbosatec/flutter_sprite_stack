# flutter_sprite_stack_gpu — API reference

Everything is exported by `package:flutter_sprite_stack_gpu/flutter_sprite_stack_gpu.dart`.
The core types (`SpriteStack`, `SpriteStackGroup`, `SpriteStackScene`,
`SpriteStackSceneObject`, `SpriteStackCamera`, `SpriteStackGround`, `SpriteStackSky`,
`StackMotion`, `SliceCut`, `SpriteStackAnimator`, `SpriteStackClip`,
`SpriteStackStateMachine`,
`SpriteStackFollowCamera`, `SpriteStackSceneCutout`, `SpriteStackAtlas` and the
`SpriteStackCollider` / `move` API) come from `flutter_sprite_stack`.

## `SpriteStackGpuRenderer`

```dart
SpriteStackGpuRenderer({required SpriteStackAtlas atlas, SpriteStackFootprintAtlas? footprints, GpuPixelArt pixelArt = GpuPixelArt.soft})
Future<void> initialize()                      // idempotent; await before the first render
Future<void> prepareGroundTexture(ui.Image image) // once, for a perspective ground
bool hasGroundTexture(ui.Image image)
bool get isInitialized
gpu.ShaderLibrary? get shaderLibrary // Scene Core
int get lastUploadBytes
GpuSceneStats get lastSceneStats               // set by the last renderScene
GpuSceneBatch get sceneBatch                   // headless projection half
GpuBackdropBatch get backdropBatch
ui.Image render({required int width, required int height,
                 required List<GpuSpriteStackDraw> draws,
                 ui.Color clearColor = transparent})
ui.Image renderScene({required SpriteStackScene scene,
                      required int width, required int height,
                      ui.Color clearColor = transparent,
                      List<GpuGroundPatch>? ground})
void dispose()
```

`render` and `renderScene` **throw** if `initialize()` has not completed. Both
return a fresh `ui.Image` owned by the caller. `renderScene` also paints the
scene's `sky`/`background`, `ground` cells + grid lines and `ground:` patches.

For an interactive view, submit at most once per display frame from the
ticker. Native images wrap reusable render targets. Multiple submissions
can overwrite a texture still being displayed. Web images are snapshots,
but redundant submissions still cost work.

A `ground` in `SpriteStackGroundTextureMode.perspective` is drawn as the CPU
scene draws it: a 48 px screen-space mesh whose corners are ray-cast onto the
plane, sampling one image. The image must be uploaded first with
`await renderer.prepareGroundTexture(ground.texture.image)` — the upload is
asynchronous, cached by the image's identity, and `renderScene` **throws** if
the scene's perspective ground has no uploaded image. The texture's `repeat`
(tile vs decal), `filterQuality` (nearest vs bilinear; there are no mipmaps)
and `tileSize`/`offset` (world units) drive the sampler and the uv mapping.

`renderScene` consumes the scene as-is: camera, `zoom`, `objects`, culling
(`minimumProjectedPixels`), `sliceLod` / `sliceLodPixels`, `drawOutlines`,
`drawShadows`, `outlineMinimumPixels`, `shadowMinimumPixels`, `cutout`, per
object `outline`, `shadow`, `shadowColor`, `shadowOffset` (art px; falls back
to `scene.shadowOffset`, default `(+2, +3)`), `outlineColor`, `sliceStep`,
`cut`, `motion` + `time`, `animation` (via `object.frame` / `object.stack`),
`spacing`, `scale`, `yaw`, `billboard`, `roll` / `rollPivot`, `pixelSnap`.

## `GpuSpriteStackDraw` (flat path)

```dart
GpuSpriteStackDraw({
  SpriteStack? stack,                 // required unless group is given
  SpriteStackGroup? group,            // draws the group as one strip
  required ui.Offset position,        // bottom-centre of the ground slice, target px
  double yaw = 0,
  double pitch = SpriteStack.defaultPitch,
  double scale = 1,
  double spacing = 1,
  int frame = 0,
  int sliceStep = 1,
  double depth = 0,                   // painter slot; higher = nearer
  bool outline = true,
  ui.Color outlineColor = const ui.Color(0xFF181C24),
  bool shadow = true,
  ui.Color shadowColor = const ui.Color(0x55000000),
  ui.Offset shadowOffset = const ui.Offset(2, 3),   // art px; scene offset (core)
  StackMotion? motion,
  double time = 0,
  SliceCut? cut,
  double roll = 0,
  double rollPivot = 0,
})
```

Values must be `dart:ui` types (`ui.Color`, `ui.Offset`).

## `SpriteStackGpuFrame`

```dart
const SpriteStackGpuFrame({Key? key, required ui.Image? image,
                           BoxFit fit = BoxFit.fill, Widget? placeholder})
```

Paints `image` with `FilterQuality.none` and **owns it**: frees the image it
replaces after that frame is painted, and the last one on unmount. Don't
dispose images you gave to it. `placeholder` shows while `image == null`.

## `GpuGroundPatch`

```dart
const GpuGroundPatch({required Rect rect, required Color color})
```

World rectangle on `z = 0` (`left..right` on x, `top..bottom` on y), flat
colour, painted over the ground cells and under the grid lines, in list order.
Cheaper than cells for large floors (streets, lawns): dozens of quads at any
camera distance.

## Headless geometry (testable without a GPU)

### `SliceQuadBatch`

```dart
SliceQuadBatch(SpriteStackAtlas atlas)
int get vertexCount
Float32List get vertices        // vertexCount * 10 floats: r,g,b,a,x,y,u,v,depth,cut
int get sliceCount
int get inkQuadCount
int get footprintQuadCount
bool get isEmpty
void clear()

void addStack(SpriteStack stack, {required Offset position, double yaw = 0,
    double pitch = SpriteStack.defaultPitch, double scale = 1, double spacing = 1,
    int frame = 0, int sliceStep = 1, bool pixelSnap = true,
    SpriteStackAnchor anchor = SpriteStackAnchor.bottomCentre,
    double depthLow = 0, double depthHigh = 1, StackMotion? motion, double time = 0,
    SliceCut? cut, double roll = 0, double rollPivot = 0, bool cutout = false})

void addInk(SpriteStack stack, {required Offset position, required Color color,
    required double depth, required double shift, ...same geometry knobs})

void addFootprint(SpriteStack stack, {required Offset position, required Rect uvRect,
    required Color color, required double depth, ...same geometry knobs,
    Offset shadowOffset = const Offset(2, 3)})   // art px, translated * scale

void addGroup(SpriteStackGroup group, {...})         // parent + children merged
void addGroupInk(SpriteStackGroup group, {...})
void addGroupFootprint(SpriteStackGroup group, {...shadowOffset as above})
```

`kSpriteStackVertexFloats == 11`.

### `GpuSceneBatch`

```dart
GpuSceneBatch(SpriteStackAtlas atlas, {SpriteStackFootprintAtlas? footprints, GpuPixelArt pixelArt = GpuPixelArt.soft})
GpuSceneStats addScene(SpriteStackScene scene, Size size, SliceQuadBatch batch,
                       {SliceQuadBatch? ink, SliceQuadBatch? shadows,
                        SolidQuadBatch? particles})
```

Projects `scene.objects` with the core scene's own math (`scene.projectObject`),
sorts back to front by depth and assigns each prop a depth band. When the scene
has a `SpriteStackParticleSystem` (`scene.particles`), its particles go into the
same order: pixel particles into `particles` (one solid quad each — the renderer
draws that stream after the bodies), stack particles into `batch` (before the
prop they are behind, the fade-out as a `SliceCut`).

### `GpuSceneStats`

`drawn`, `culled`, `behindCamera`, `tooSmall`, `slicesDrawn`, `slicesTotal`,
`outlined`, `inkQuads`, `shadowed`, `cutouts`, `groundCells`, `groundTextured`,
`groundPatches`, `groundLines`, `sky`, `particles`.

### `GpuBackdropBatch` / `SolidQuadBatch`

```dart
const GpuBackdropBatch()
GpuBackdropStats addBackdrop(SpriteStackScene scene, Size size, SolidQuadBatch batch,
                             {List<GpuGroundPatch>? patches,
                              GroundQuadBatch? floor})
```

`SolidQuadBatch`: `addTriangle` / `addQuad` helpers, `vertexCount`,
`triangleCount`, `vertices` (`kSolidVertexFloats` floats each), `isEmpty`,
`clear()`.

`GroundQuadBatch` is the textured floor stream of that pass (`addQuad` takes
the four screen corners and their four uv corners, in tile units; tint white by
default): `vertexCount`, `triangleCount`, `vertices` (`kGroundVertexFloats == 9`
floats each: r, g, b, a, x, y, u, v, depth), `isEmpty`, `clear()`.
`GpuBackdropStats` counts the mesh quads in `textured`.

Backdrop depths: `kGpuSkyDepth` < `kGpuGroundDepth` (cells and the floor fill)
< `kGpuGroundTextureDepth` (perspective mesh) < `kGpuGroundPatchDepth`
(`GpuGroundPatch`) < `kGpuGroundLineDepth` < `kGpuPropDepthLow`.

## Atlases

### `SpriteStackAtlas` (core)

```dart
static Future<SpriteStackAtlas> pack(List<SpriteStack> stacks, {int padding = 1})
```

### `SpriteStackFootprintAtlas` (GPU package)

```dart
static SpriteStackFootprintAtlas pack(List<SpriteStack> stacks,
    {List<SpriteStackGroup> groups = const [], int maxWidth = 4096,
     int maxHeight = 4096, int padding = 1})
int get width, height, padding
Uint8List get rgbaPixels                // width*height*4; coverage in alpha
bool contains(SpriteStack stack)
bool containsGroup(SpriteStackGroup group)
Rect rectFor(SpriteStack stack, {int frame = 0})
Rect uvRectFor(SpriteStack stack, {int frame = 0})
Rect groupRectFor(SpriteStackGroup group, {int frame = 0})
Rect groupBoundsFor(SpriteStackGroup group)
```

Throws `StateError` when the masks don't fit `maxWidth`/`maxHeight`, and when a
stack has no readable pixels (`SpriteStack.fromImage`).

## Platform notes

Native rendering uses Impeller and Flutter GPU. Browser rendering uses
WebGL2 snapshots. Both support groups and perspective ground textures.
Test geometry in the VM and check rendered pixels in a device or browser app.
