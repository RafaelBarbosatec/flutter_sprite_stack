import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'slice_cut.dart';
import 'sprite_stack.dart';
import 'sprite_stack_animation.dart';
import 'sprite_stack_camera.dart';
import 'sprite_stack_collision.dart';
import 'sprite_stack_ground_clip.dart';
import 'sprite_stack_ground_texture.dart';
import 'sprite_stack_homography.dart';
import 'sprite_stack_motion.dart';
import 'sprite_stack_point.dart';
import 'sprite_stack_quality.dart';
import 'sprite_stack_raycast.dart';
import 'sprite_stack_sky.dart';
import 'sprite_stack_volume.dart';
import 'sprite_stack_world_bounds.dart';

/// Identity transform for the texture shader.
///
/// With [Vertices] the shader is evaluated in the space of the per-vertex
/// texture coordinates, so the shader itself stays affine and needs no matrix.
final Float64List _identityMatrix = Float64List.fromList(<double>[
  1, 0, 0, 0, //
  0, 1, 0, 0, //
  0, 0, 1, 0, //
  0, 0, 0, 1, //
]);

/// How [SpriteStackGround.texture] is applied to the floor.
enum SpriteStackGroundTextureMode {
  /// One colour per ground cell, sampled from the texel at the cell centre.
  ///
  /// Exact by construction — a flat-coloured quad cannot warp — and blocky by
  /// design. Detail is capped by [SpriteStackGround.cellSize], and the cost
  /// grows with the number of cells in the window.
  mosaic,

  /// The whole plane as **one mesh**, textured from [SpriteStackGround.texture].
  ///
  /// The quad is split into a triangle fan and every vertex carries its own
  /// texel; the rasteriser interpolates those texels with a divide by depth, so
  /// the mapping is perspective-correct in every backend. Detail comes from the
  /// image instead of the cell grid, and it costs one draw call no matter how
  /// fine the texture is.
  ///
  /// Requires [SpriteStackGroundTexture.image]; a texture built from raw bytes
  /// only falls back to [mosaic]. `fadeColor`/`fadeDistance` are per-cell and do
  /// not apply — add your own fog pass if you need distance fade here.
  perspective,
}

/// Optional ground plane painted under the objects of a `SpriteStackScene`.
///
/// The plane lies on `z = 0` and spans `-extent..extent` on both horizontal
/// axes. Grid lines are clipped against the camera's near plane, so they stay
/// correct even with the camera at ground level.
///
/// The floor itself is painted cell by cell (see [fill], [checker] and
/// [colorAt]); each cell is a projected quad clipped against the near plane.
/// Cells are flat colours, not textures: a texture would need subdivision or a
/// textured rasterizer to be perspective-correct.
class SpriteStackGround {
  const SpriteStackGround({
    this.extent = 800,
    this.step = 100,
    this.color = const Color(0x3326323F),
    this.axisColor = const Color(0x663A4A5E),
    this.strokeWidth = 1,
    this.cellSize = 100,
    this.fill,
    this.checker = const <Color>[],
    this.colorAt,
    this.texture,
    this.textureMode = SpriteStackGroundTextureMode.mosaic,
    this.fadeColor,
    this.fadeDistance = 0,
    this.followCamera = false,
  });

  /// Half the grid size, in world units.
  final double extent;

  /// Distance between lines, in world units. `0` hides the lines.
  final double step;

  /// Color of the regular lines.
  final Color color;

  /// Color of the two lines through the origin.
  final Color axisColor;

  /// Stroke width in logical pixels.
  final double strokeWidth;

  /// Side of a painted cell, in world units. Only used when the floor is
  /// painted; `0` disables cell painting.
  final double cellSize;

  /// Base color of the floor.
  ///
  /// Used when neither [checker] nor [colorAt] provide a color. Leave it `null`
  /// to keep the floor transparent.
  final Color? fill;

  /// Colors alternated by cell parity: `(ix + iy) % checker.length`.
  final List<Color> checker;

  /// Per-cell color from the world position of the cell centre.
  ///
  /// Overrides [texture], [fill] and [checker]. Return `null` for a cell to
  /// fall through to them, which is how a procedural track sits on top of a
  /// textured floor. Called once per painted cell; useful for procedural floors
  /// (roads, grass, water, noise).
  final Color? Function(double x, double y)? colorAt;

  /// Image sampled once per cell, giving the floor a mosaic texture.
  ///
  /// Overrides [fill] and [checker], and is overridden by [colorAt]. Transparent
  /// texels return `null`, so the floor's own colour shows through there.
  ///
  /// This is not a stretched texture: each cell takes the colour of the texel
  /// under its centre, which is why it stays perspective-correct without
  /// subdividing anything. Keep [cellSize] small relative to [texture]'s
  /// `tileSize` to control how much detail survives.
  final SpriteStackGroundTexture? texture;

  /// How [texture] is applied: per cell ([SpriteStackGroundTextureMode.mosaic])
  /// or as a single perspective quad
  /// ([SpriteStackGroundTextureMode.perspective]).
  ///
  /// Defaults to the mosaic, so nothing changes for existing scenes.
  final SpriteStackGroundTextureMode textureMode;

  /// Color distant cells are mixed towards. `null` disables the fade.
  final Color? fadeColor;

  /// Camera distance at which [fadeColor] is fully applied. `0` disables it.
  final double fadeDistance;

  /// Whether the painted window recentres on the camera instead of staying
  /// anchored at the world origin.
  ///
  /// A floor spans `-extent..extent` around its centre, so once a follow camera
  /// travels further than that, the boundary enters the frame and a wedge of
  /// backdrop shows where the floor ends — and sweeps in and out as the camera
  /// moves. With this on, the window recentres on the camera's eye, so the
  /// boundary is always [extent] away and never becomes visible, however far the
  /// scene travels.
  ///
  /// The window snaps to whole [cellSize] steps, so the checker pattern stays
  /// locked to world coordinates and the cells do not slide as the camera
  /// moves. Keep [fadeDistance] at or below [extent] so anything at the
  /// boundary is already fully faded; otherwise the edge is still a hard line,
  /// just a distant one.
  ///
  /// Off by default: with a camera that stays near the origin, an anchored floor
  /// is the same thing and never re-snaps.
  final bool followCamera;

  /// Whether the floor paints any cell.
  bool get paintsFloor =>
      fill != null || checker.isNotEmpty || colorAt != null || texture != null;
}

/// A prop placed in a [SpriteStackScene].
///
/// [position] is the point the prop stands on: the centre of its ground
/// footprint. The sprite is drawn around it with
/// [SpriteStackAnchor.footprintCentre], so the prop turns in place while the
/// camera orbits and its pixels stay inside its collision box.
/// [yaw] is the prop's world rotation. By default the scene derives the visible
/// sprite yaw from the camera basis, so the prop stays aligned with the
/// projected ground plane and reads as a fixed object on the map while the
/// camera moves.
///
/// Set [billboard] to `true` for a true billboard: the prop is drawn with its
/// [yaw] as a fixed screen-space angle, so it always keeps one facing on screen
/// instead of turning with the world.
///
/// [scale] is a multiplier on the projected art scale. The scene does not own
/// the [stack]; dispose it yourself when no scene uses it.
class SpriteStackSceneObject {
  SpriteStackSceneObject({
    required this.stack,
    this.position = SpriteStackPoint.zero,
    this.yaw = 0,
    this.billboard = false,
    this.footprintYawFit = true,
    this.scale = 1,
    this.spacing = 1,
    this.frame = 0,
    this.time = 0,
    this.motion,
    this.cut,
    this.outline = true,
    this.shadow = true,
    this.pixelSnap = true,
    this.outlineColor = const Color(0xFF181C24),
    this.shadowColor = const Color(0xFFBAC6D4),
    this.roll = 0,
    this.rollPivot = 0,
    this.collider,
    this.pickPadding = 0,
    this.userData,
    this.animation,
  });

  final SpriteStack stack;
  SpriteStackPoint position;
  double yaw;

  /// Anything you want to attach to this prop — a model, a game entity, an id.
  ///
  /// Carried through to collision results: every body built from this object
  /// exposes it as [SpriteStackCollisionBody.object], so a hit tells you which
  /// prop (and which of your objects) was touched.
  Object? userData;

  /// Optional frame player for this prop, advanced by [SpriteStackScene.update].
  ///
  /// When set, `update(dt)` steps it and copies its current frame into [frame].
  /// Leave it `null` and drive [frame] yourself, as before. The animation must
  /// play this object's [stack]; the scene does not create, pause or dispose it.
  SpriteStackAnimation? animation;

  /// When `true`, [yaw] is a fixed screen-space angle and the camera orbit does
  /// not rotate the prop. The default `false` keeps the prop aligned with the
  /// projected ground plane, which is what most scenery should use.
  bool billboard;

  /// Whether the scene may nudge [yaw] by up to ~20° so the sprite matches the
  /// projected footprint of its own collider.
  ///
  /// On by default: away from the centre of the frame a perspective ground
  /// plane does not keep its lines parallel, so the projected footprint turns
  /// towards its vanishing point. Solving the least-squares fit of the drawn
  /// parallelogram against that quad is what keeps small props glued to the
  /// ground as a follow camera sweeps past them.
  ///
  /// Turn it off for **large structures** — grandstands, long buildings, walls.
  /// A prop that spans a big angle of the view gets a bigger correction, and a
  /// few degrees of rotation read as the whole building swinging as it leaves
  /// the frame. With `false`, `yaw` is used exactly as given.
  bool footprintYawFit;

  double scale;
  double spacing;
  int frame;
  double time;
  StackMotion? motion;
  SliceCut? cut;
  bool outline;
  bool shadow;
  bool pixelSnap;
  Color outlineColor;
  Color shadowColor;

  /// Screen-space tilt of the finished sprite, in radians, forwarded to
  /// `SpriteStack.render`.
  ///
  /// Like the pitch squash it is a drawing effect, not a re-projection: the
  /// silhouette rotates and no new side of the prop is revealed. The baked
  /// ground shadow tilts with the body, so pair a banked airborne prop with
  /// `shadow: false`.
  double roll;

  /// Pivot of [roll], as a fraction of the prop's projected body height above
  /// its ground point: `0` is the feet (it leans, grounded), `0.5` the middle,
  /// `1` the top.
  double rollPivot;

  /// Collision proxy for this prop, or `null` for a walk-through prop.
  ///
  /// A plain `const SpriteStackCollider()` derives the footprint from the
  /// stack volume (see [SpriteStack.toVolume]); give it an explicit `size` for
  /// stacks built with `SpriteStack.fromImage`, which cannot be read back.
  ///
  /// The volume is built once and cached on this object, so a scene can query
  /// [SpriteStackScene.collisionBodies] every frame without re-scanning the
  /// atlas.
  SpriteStackCollider? collider;

  /// Extra area around this prop's projected bounds when picking, in art
  /// pixels, scaled by [scale]. Negative shrinks the rectangle.
  ///
  /// Only [SpriteStackScene.objectAt] reads it. Use it when transparent
  /// margins make the rectangle a poor match for the art — a wide sprite with
  /// thin wheels, say — or to give a small prop a comfortable tap target:
  ///
  /// ```dart
  /// SpriteStackSceneObject(stack: lamp, pickPadding: 3, scale: 2);
  /// ```
  ///
  /// The scene-wide `objectAt(..., padding:)` is added on top of this.
  double pickPadding;

  /// Manual slice decimation for this prop, or `null` to let the scene derive
  /// one from the projected scale.
  ///
  /// `1` draws every cross-section; `N` draws every `N`th one. The scene's
  /// [SpriteStackScene.sliceLod] controls the automatic choice.
  int? sliceStep;

  SpriteStackVolume? _collisionVolume;
  int? _collisionVolumeThreshold;

  /// Volume backing [collider], built on first use and reused afterwards.
  ///
  /// Throws [StateError] when the stack has no raw pixels and the collider
  /// does not provide an explicit [SpriteStackCollider.size].
  SpriteStackVolume collisionVolume(int alphaThreshold) {
    final cached = _collisionVolume;
    if (cached != null && _collisionVolumeThreshold == alphaThreshold) {
      return cached;
    }
    final volume = stack.toVolume(alphaThreshold: alphaThreshold);
    _collisionVolume = volume;
    _collisionVolumeThreshold = alphaThreshold;
    return volume;
  }
}

/// Where a [SpriteStackSceneObject] lands on screen.
class SpriteStackSceneProjection {
  const SpriteStackSceneProjection({
    required this.position,
    required this.depth,
    required this.scale,
    required this.yaw,
    required this.pitch,
    required this.bounds,
  });

  /// Ground point of the prop in screen coordinates: the centre of its
  /// footprint, ready for `SpriteStack.render(position:,
  /// anchor: SpriteStackAnchor.footprintCentre)`.
  ///
  /// This point does not depend on the camera's yaw: it is the projection of
  /// [SpriteStackSceneObject.position], so it stays on the grid cell the prop
  /// occupies while the camera orbits.
  final Offset position;

  /// Camera-space depth: smaller is closer to the camera.
  final double depth;

  /// Art-pixel scale the stack is drawn with.
  final double scale;

  /// Prop yaw passed to `SpriteStack.render`: derived from the camera-to-prop
  /// vector for world-aligned props, or the fixed screen-space yaw for
  /// billboards.
  final double yaw;

  /// Prop pitch passed to `SpriteStack.render`: the camera's elevation above
  /// the prop, derived from the camera-to-prop vector.
  final double pitch;

  /// Projected bounds of the stack at [position].
  final Rect bounds;

  /// Whether these bounds touch a canvas of [size].
  bool isVisibleIn(Size size) => bounds.overlaps(Offset.zero & size);
}

/// Counters from the last [SpriteStackScene.paint].
///
/// Useful to see culling at work: a scene with 200 props spread over a big
/// world should draw only the ones on screen.
class SpriteStackSceneStats {
  const SpriteStackSceneStats({
    this.drawn = 0,
    this.culled = 0,
    this.behindCamera = 0,
    this.tooSmall = 0,
    this.slicesDrawn = 0,
    this.slicesTotal = 0,
  });

  /// Props that reached `SpriteStack.render`.
  final int drawn;

  /// Props whose projected bounds miss the canvas.
  final int culled;

  /// Props behind the camera's near plane.
  final int behindCamera;

  /// Props smaller than [SpriteStackScene.minimumProjectedPixels].
  final int tooSmall;

  /// Cross-sections the last frame asked the rasterizer to draw, after slice
  /// LOD. A `SliceCut` can still hide some of them.
  final int slicesDrawn;

  /// Cross-sections [drawn] props would have asked for without slice LOD.
  final int slicesTotal;

  /// How much slice LOD saved, as a fraction of [slicesTotal].
  double get sliceLodSaving =>
      slicesTotal == 0 ? 0 : 1 - slicesDrawn / slicesTotal;

  /// Every prop in the scene.
  int get total => drawn + culled + behindCamera + tooSmall;

  @override
  String toString() => 'drawn $drawn, culled $culled, behind $behindCamera, '
      'tiny $tooSmall, slices $slicesDrawn/$slicesTotal';
}

/// A set of sprite stacks drawn with an orbiting 3D camera.
///
/// The renderer stays [SpriteStack] itself: the scene only projects each prop's
/// ground point, derives the visible yaw from the camera, scales by perspective
/// and sorts by depth. The volume and the mesh are not drawn; use them to
/// delimit props for collision and culling.
///
/// ```dart
/// final scene = SpriteStackScene(
///   camera: SpriteStackCamera.orbit(yaw: 0.6, pitch: 0.5, distance: 700),
///   zoom: 1.5,
///   sky: const SpriteStackSky(),
///   ground: const SpriteStackGround(),
///   objects: [
///     SpriteStackSceneObject(stack: car, position: SpriteStackPoint(0, 0, 0)),
///   ],
/// );
///
/// scene.paint(canvas, size);
/// ```
///
/// Sorting is per object (painter's algorithm), so two intersecting props
/// cannot resolve per pixel.
class SpriteStackScene {
  SpriteStackScene({
    SpriteStackCamera? camera,
    this.zoom = 1,
    this.background,
    this.sky,
    this.ground,
    List<SpriteStackSceneObject>? objects,
  })  : camera = camera ?? SpriteStackCamera.orbit(),
        objects = objects ?? <SpriteStackSceneObject>[];

  /// Camera used to project the scene.
  SpriteStackCamera camera;

  /// Art pixels per world unit **at the camera's target plane**. Objects
  /// closer to the camera grow above this value, objects farther shrink.
  double zoom;

  /// Flat colour painted before anything else when set. Ignored when [sky] is
  /// set.
  Color? background;

  /// Gradient backdrop painted behind the ground and the objects.
  ///
  /// Takes precedence over [background]. Its horizon follows the camera, so
  /// [horizonY] is the same line both use.
  SpriteStackSky? sky;

  /// Optional ground grid painted before the objects.
  SpriteStackGround? ground;

  /// Props in the scene. Order only breaks depth ties.
  List<SpriteStackSceneObject> objects;

  /// Seconds accumulated by [update].
  ///
  /// [update] is the only writer; reset it when you restart the scene clock.
  double time = 0;

  /// Props whose projected bounds are smaller than this many pixels on **both**
  /// axes are skipped: at that size they cannot add a visible pixel.
  ///
  /// `0` disables the check. Culling runs before the stack is rendered, so it
  /// saves the software rasterizer's full pass.
  double minimumProjectedPixels = 0.5;

  /// Props whose projected bounds are smaller than this many pixels on **both**
  /// axes skip the 1 px outline pass.
  ///
  /// At that size the ink ring is most of the prop, so it reads as a blot and
  /// costs a full second sweep of the rasterizer's buffer. `0` keeps the
  /// outline at every size.
  double outlineMinimumPixels = 0;

  /// Props below this size on both axes skip their ground shadow. `0` keeps
  /// the shadow at every size.
  double shadowMinimumPixels = 0;

  /// Whether props draw their outline at all. Turning it off saves one buffer
  /// sweep per prop; [SpriteStackSceneObject.outline] still applies per object.
  bool drawOutlines = true;

  /// Whether props draw their ground shadow at all. [SpriteStackSceneObject.shadow]
  /// still applies per object.
  bool drawShadows = true;

  /// Whether distant props drop cross-sections they cannot show.
  ///
  /// Consecutive slices are [SpriteStackSceneObject.spacing] art pixels apart,
  /// so a prop drawn at a scale below 1 puts them closer together than a device
  /// pixel — the downscale merges them anyway. When this is on, the scene draws
  /// every `N`th slice for those props, each one still at its true height, so
  /// the silhouette does not move: only sections that were already
  /// indistinguishable stop costing a full rasterizer pass.
  ///
  /// [sliceLodPixels] sets how far apart drawn slices may land. `false`
  /// restores the full-slice render for every prop, and
  /// [SpriteStackSceneObject.sliceStep] overrides the choice per object.
  bool sliceLod = true;

  /// Maximum distance between drawn slices, in device pixels, when [sliceLod]
  /// is on. Raising it decimates harder; `1` is the conservative default.
  double sliceLodPixels = 1;

  /// Replays the last painted frame while nothing that affects it changes.
  ///
  /// A still diorama costs one `drawPicture` instead of re-rasterising every
  /// prop, which is the single biggest saving this renderer has: the software
  /// rasterizer is CPU-bound per pixel, and a still scene repeats the same
  /// pixels every frame.
  ///
  /// Off by default, because the cache cannot see two things:
  /// [SpriteStackGround.colorAt] reading state other than its arguments, and a
  /// stack image changing behind the scene's back. Turn it on when the paint is
  /// a pure function of the scene's fields, and call [clearStillCache] if you
  /// dispose a stack that a cached frame still references.
  bool cacheStillFrames = false;

  /// How many paints replayed a cached still frame. Useful in a demo or a test.
  int get stillFrameHits => _stillFrameHits;
  int _stillFrameHits = 0;

  int? _stillKey;
  Picture? _stillPicture;
  SpriteStackSceneStats _stillStats = const SpriteStackSceneStats();

  /// Drops the cached still frame and the next paint re-renders everything.
  void clearStillCache() {
    _stillPicture?.dispose();
    _stillPicture = null;
    _stillKey = null;
    _stillFrameHits = 0;
  }

  /// Applies a [SpriteStackSceneDetail]: the culling size, the outline and
  /// shadow size floors, the two global passes and the slice LOD budget.
  ///
  /// A [SpriteStackQualityGovernor] returns one of these from frame times.
  void applyDetail(SpriteStackSceneDetail detail) {
    minimumProjectedPixels = detail.minimumProjectedPixels;
    outlineMinimumPixels = detail.outlineMinimumPixels;
    shadowMinimumPixels = detail.shadowMinimumPixels;
    drawOutlines = detail.outlines;
    drawShadows = detail.shadows;
    sliceLodPixels = detail.sliceLodPixels;
  }

  // Cached backdrop paint. The gradient only changes when the sky, the canvas
  // size or the horizon move, so an orbit keeps reusing the same shader.
  Paint? _skyPaint;
  SpriteStackSky? _skyPaintKey;
  Size? _skyPaintSize;
  double? _skyPaintHorizon;
  final Paint _skyBottomPaint = Paint();

  /// Counters from the last [paint], updated in place.
  SpriteStackSceneStats stats = const SpriteStackSceneStats();

  /// Projects [object] for [size], or returns `null` when it is behind the
  /// camera.
  SpriteStackSceneProjection? projectObject(
    SpriteStackSceneObject object,
    Size size,
  ) =>
      _projectObject(object, size, camera.basis);

  /// The homography that maps a ground point `(x, y)` to canvas coordinates.
  ///
  /// [projectPoint] gives the same answer for one point; this gives the whole
  /// plane as a matrix. Useful on its own for decals, shadows and anything that
  /// has to land on the floor with the right skew. (The perspective ground
  /// texture builds its mesh from the same projection, one vertex at a time.)
  ///
  /// ```dart
  /// final h = scene.groundHomography(size);
  /// final canvasPoint = h.apply(worldX, worldY);
  /// ```
  ///
  /// The mapping is only meaningful in front of the camera: `W` is the point's
  /// depth, so `apply` returns infinity on the horizon and beyond.
  SpriteStackHomography groundHomography(Size size) {
    final basis = camera.basis;
    final forward = basis.forward;
    final right = basis.right;
    final up = basis.up;
    final eye = basis.eye;
    final focal = zoom * camera.distance;
    final halfWidth = size.width / 2;
    final halfHeight = size.height / 2;

    // `depth = forward·(P - eye)` and friends, with `z = 0` folded into the
    // constant term: the result is the projective map of the plane.
    final forwardEye =
        forward.x * eye.x + forward.y * eye.y + forward.z * eye.z;
    final rightEye = right.x * eye.x + right.y * eye.y + right.z * eye.z;
    final upEye = up.x * eye.x + up.y * eye.y + up.z * eye.z;

    return SpriteStackHomography(
      halfWidth * forward.x + focal * right.x,
      halfWidth * forward.y + focal * right.y,
      -(halfWidth * forwardEye + focal * rightEye),
      halfHeight * forward.x - focal * up.x,
      halfHeight * forward.y - focal * up.y,
      -halfHeight * forwardEye + focal * upEye,
      forward.x,
      forward.y,
      -forwardEye,
    );
  }

  /// Projects any world point to screen, or returns `null` when it is behind
  /// the camera near plane.
  ///
  /// [projectObject] is the prop-specific version: it also derives the sprite's
  /// visible yaw and pitch and returns the projected bounds. This one is the
  /// raw camera projection, useful for debug overlays, labels and hit testing
  /// against the ground plane (`z = 0`).
  Offset? projectPoint(SpriteStackPoint point, Size size) {
    final basis = camera.basis;
    final relative = point - basis.eye;
    final depth = relative.dot(basis.forward);
    if (depth < camera.near) return null;
    final perspective = zoom * camera.distance / depth;
    return Offset(
      size.width / 2 + relative.dot(basis.right) * perspective,
      size.height / 2 - relative.dot(basis.up) * perspective,
    );
  }

  /// The inverse of [projectPoint] on the ground plane: the world point at
  /// `z = 0` under the canvas position [screen].
  ///
  /// This is what turns a tap into a place to walk to. The canvas is assumed to
  /// fill [size] at the origin, so subtract any parent offset before calling
  /// it. Returns `null` when the ray through [screen] never meets the ground:
  /// above the horizon (the ray climbs), behind the eye, or a camera exactly
  /// level with the plane.
  ///
  /// ```dart
  /// GestureDetector(
  ///   onTapDown: (tap) {
  ///     final target = scene.groundPointAt(tap.localPosition, size);
  ///     if (target != null) walkTowards(target);
  ///   },
  /// )
  /// ```
  SpriteStackPoint? groundPointAt(Offset screen, Size size) {
    if (size.isEmpty) return null;
    final basis = camera.basis;
    // Pixels per world unit at depth 1 — the `perspective` of [projectPoint].
    final focal = zoom * camera.distance;
    if (!focal.isFinite || focal <= 0) return null;

    final alongRight = (screen.dx - size.width / 2) / focal;
    final alongUp = (size.height / 2 - screen.dy) / focal;
    final direction = SpriteStackPoint(
      basis.forward.x + basis.right.x * alongRight + basis.up.x * alongUp,
      basis.forward.y + basis.right.y * alongRight + basis.up.y * alongUp,
      basis.forward.z + basis.right.z * alongRight + basis.up.z * alongUp,
    );

    if (direction.z.abs() < 1e-9) return null; // Ray runs along the ground.
    final distance = -basis.eye.z / direction.z;
    if (distance <= 0) return null; // The ground is behind the eye.
    return SpriteStackPoint(
      basis.eye.x + direction.x * distance,
      basis.eye.y + direction.y * distance,
      0,
    );
  }

  /// The prop drawn under the canvas position [screen], or `null` for empty
  /// space.
  ///
  /// Picking is by projected [SpriteStackSceneProjection.bounds], not by the
  /// sprite's silhouette: the transparent corners of a stack still count as a
  /// hit. That keeps the test cheap and is what you want for "click the crate";
  /// use [raycastGround] with a collider when the shape has to be exact.
  ///
  /// When props overlap on screen the nearest one to the camera wins, which is
  /// the one the user can actually see.
  ///
  /// [padding] grows the rectangle on every prop, in art pixels, so `3` adds
  /// three source pixels around the sprite on all sides. Negative values shrink
  /// it, and a rectangle that collapses completely stops being pickable. It is
  /// added to [SpriteStackSceneObject.pickPadding] (the per-prop knob) and both
  /// scale with the prop's projected size, so a target keeps the same feel at
  /// any zoom.
  ///
  /// [ignore] skips one object, normally the character itself.
  SpriteStackSceneObject? objectAt(
    Offset screen,
    Size size, {
    double padding = 0,
    SpriteStackSceneObject? ignore,
  }) {
    SpriteStackSceneObject? nearest;
    var nearestDepth = double.infinity;
    for (final object in objects) {
      if (identical(object, ignore)) continue;
      final projection = _projectObject(object, size, camera.basis);
      if (projection == null) continue;

      final extra = (padding + object.pickPadding) * projection.scale;
      final bounds =
          extra == 0 ? projection.bounds : projection.bounds.inflate(extra);
      if (bounds.isEmpty) continue; // Shrunk out of existence.
      if (!bounds.contains(screen)) continue;
      if (projection.depth >= nearestDepth) continue;
      nearestDepth = projection.depth;
      nearest = object;
    }
    return nearest;
  }

  /// Casts a ray along the ground plane from [from] and returns the first
  /// collider it enters, or `null` when nothing blocks it.
  ///
  /// * [direction] is the ground direction (`z` is ignored); it does not need
  ///   to be normalised. A zero vector or a zero [maxDistance] is a miss.
  /// * [maxDistance] caps the reach, in world units — pass the range of a melee
  ///   attack, a spell or an aggro radius.
  /// * [ignore] skips one object, normally the caster. Bodies built by hand are
  ///   always included.
  /// * [stepHeight] leaves out bodies no taller than it, matching [move], so a
  ///   ray does not stop at a curb the character can walk over.
  ///
  /// [from] only contributes its `x`/`y`; the ray always lives on the ground
  /// plane. Use the 3D `raycast` (see the visibility support) when the height
  /// of the origin matters.
  ///
  /// ```dart
  /// final hit = scene.raycastGround(
  ///   player.position,
  ///   direction,
  ///   maxDistance: 64,
  ///   ignore: player,
  /// );
  /// if (hit?.object case final Door door) door.open();
  /// ```
  SpriteStackRayHit? raycastGround(
    SpriteStackPoint from,
    Offset direction, {
    double maxDistance = double.infinity,
    SpriteStackSceneObject? ignore,
    double stepHeight = 0,
  }) {
    final length = direction.distance;
    if (length < 1e-9 || maxDistance <= 0 || maxDistance.isNaN) return null;
    final unit = Offset(direction.dx / length, direction.dy / length);
    final origin = Offset(from.x, from.y);

    SpriteStackRayHit? nearest;
    for (final body in collisionBodies(
      ignore: ignore,
      stepHeight: stepHeight,
    )) {
      final distance = body.rayDistance(
        origin,
        unit,
        maxDistance: maxDistance,
      );
      if (distance == null) continue;
      if (nearest != null && distance >= nearest.distance) continue;
      nearest = SpriteStackRayHit(
        body: body,
        point: SpriteStackPoint(
          origin.dx + unit.dx * distance,
          origin.dy + unit.dy * distance,
          0,
        ),
        distance: distance,
      );
    }
    return nearest;
  }

  /// Casts a ray through world space from [from] and returns the first collider
  /// it enters, or `null` when nothing blocks it.
  ///
  /// The 3D counterpart of [raycastGround]: a body only blocks the ray inside
  /// `z = 0 .. height`, so a shot clears a low wall and a sentry looks over a
  /// crate. [from] is used at its real height — pass the eye, not the feet — and
  /// [direction] is a world vector that may point up or down; it is normalised
  /// internally, so it does not need length 1.
  ///
  /// * [maxDistance] caps the reach, in world units.
  /// * [ignore] skips one object, normally the caster.
  /// * [ignoreAll] skips several: a line-of-sight query passes the target here,
  ///   because its own body would stop the ray at its surface.
  /// * [stepHeight] leaves out bodies no taller than it, matching [move], so a
  ///   ray does not stop at a curb the character can walk over.
  ///
  /// ```dart
  /// final eye = player.position + const SpriteStackPoint(0, 0, 40);
  /// final hit = scene.raycast(eye, aim, maxDistance: 400, ignore: player);
  /// if (hit?.object case final Door door) door.open();
  /// ```
  SpriteStackRayHit? raycast(
    SpriteStackPoint from,
    SpriteStackPoint direction, {
    double maxDistance = double.infinity,
    SpriteStackSceneObject? ignore,
    Iterable<SpriteStackSceneObject> ignoreAll = const [],
    double stepHeight = 0,
  }) {
    final length = direction.length;
    if (length < 1e-9 || maxDistance <= 0 || maxDistance.isNaN) return null;
    final unit = direction * (1 / length);

    SpriteStackRayHit? nearest;
    for (final body in collisionBodies(
      ignore: ignore,
      ignoreAll: ignoreAll,
      stepHeight: stepHeight,
    )) {
      final distance = body.rayDistance3D(from, unit, maxDistance: maxDistance);
      if (distance == null) continue;
      if (nearest != null && distance >= nearest.distance) continue;
      nearest = SpriteStackRayHit(
        body: body,
        point: from + unit * distance,
        distance: distance,
      );
    }
    return nearest;
  }

  /// Whether a straight line from [from] to [to] arrives without entering a
  /// collider.
  ///
  /// Both ends are world points, so pass the eye and the target at their real
  /// heights: a guard whose eye is at `z = 40` sees over a 30-unit fence, and
  /// the same guard blocks his own view if you pass his feet.
  ///
  /// [ignore] is the observer and [ignoreAll] takes the rest — normally the
  /// target, whose own body would otherwise stop the line at its surface.
  /// [stepHeight] drops bodies short enough to walk over, so a curb does not
  /// break sight.
  ///
  /// ```dart
  /// final seen = scene.hasLineOfSight(
  ///   guard.position + const SpriteStackPoint(0, 0, 40),
  ///   player.position + const SpriteStackPoint(0, 0, 20),
  ///   ignore: guard,
  ///   ignoreAll: [player],
  /// );
  /// ```
  bool hasLineOfSight(
    SpriteStackPoint from,
    SpriteStackPoint to, {
    SpriteStackSceneObject? ignore,
    Iterable<SpriteStackSceneObject> ignoreAll = const [],
    double stepHeight = 0,
  }) {
    final delta = to - from;
    final distance = delta.length;
    if (distance < 1e-9) return true;
    final hit = raycast(
      from,
      delta,
      maxDistance: distance,
      ignore: ignore,
      ignoreAll: ignoreAll,
      stepHeight: stepHeight,
    );
    return hit == null;
  }

  /// Whether [target] sits inside a cone of [halfAngle] radians around
  /// [direction], measured from [origin].
  ///
  /// Pure geometry: it never looks at colliders. Compose it with
  /// [hasLineOfSight] for aggro that needs both an angle and a clear line.
  ///
  /// [direction] need not be normalised and may point up or down, so a flying
  /// prop can scan a cone in 3D. [halfAngle] is half the cone's opening —
  /// `pi / 4` is a 90-degree field of view — and [maxDistance] caps the range.
  ///
  /// ```dart
  /// final inCone = scene.inFieldOfView(
  ///   guard.position,
  ///   SpriteStackFollowCamera.forwardOf(guard.yaw),
  ///   player.position,
  ///   halfAngle: 0.7,
  ///   maxDistance: 300,
  /// );
  /// ```
  bool inFieldOfView(
    SpriteStackPoint origin,
    SpriteStackPoint direction,
    SpriteStackPoint target, {
    double halfAngle = math.pi / 4,
    double maxDistance = double.infinity,
  }) {
    final delta = target - origin;
    final distance = delta.length;
    if (distance > maxDistance) return false;
    if (distance < 1e-9) return true;
    if (direction.length < 1e-9) return false;
    if (halfAngle.isNaN || halfAngle < 0) return false;
    final limit = halfAngle.clamp(0.0, math.pi).toDouble();
    return delta.normalized.dot(direction.normalized) >= math.cos(limit);
  }

  SpriteStackSceneProjection? _projectObject(
    SpriteStackSceneObject object,
    Size size,
    SpriteStackCameraBasis basis,
  ) {
    final relative = object.position - basis.eye;
    final depth = relative.dot(basis.forward);
    if (depth < camera.near) return null;

    // Pixels per world unit at this depth, from the camera's focal length
    // (`zoom` art px per world unit at `camera.distance`).
    //
    // This is deliberately *not* multiplied by [SpriteStackSceneObject.scale]:
    // that is the prop's art scale, which changes how big the sprite is drawn,
    // never where its ground point lands. Folding it in here (as this code
    // used to) moved the prop away from screen centre in proportion to its art
    // scale — a prop with `scale: 1.4` was drawn 40% further out than the grid
    // cell it actually stands on. Because that error grows and shrinks as the
    // camera moves, the prop looked like it was sliding across the map instead
    // of staying in its cell.
    final perspective = zoom * camera.distance / depth;
    final screen = Offset(
      size.width / 2 + relative.dot(basis.right) * perspective,
      size.height / 2 - relative.dot(basis.up) * perspective,
    );
    final scale = perspective * object.scale;

    // The camera direction from the prop to the eye drives the sprite's own
    // yaw/pitch. Using the global camera yaw/pitch for every prop is only
    // exact at the orbit target; deriving per-prop values keeps off-centre
    // props glued to the ground as a follow camera moves past them.
    final toCamera = basis.eye - object.position;
    final horizontal =
        math.sqrt(toCamera.x * toCamera.x + toCamera.y * toCamera.y);
    final pitch =
        horizontal < 1e-9 ? math.pi / 2 : math.atan2(toCamera.z, horizontal);

    var yaw = object.yaw;
    if (!object.billboard) {
      // World-aligned: express the camera direction in the prop's local
      // horizontal axes (right = source +X, forward = source +Y) and take its
      // azimuth. At the orbit target this reduces to
      // `camera.yaw - object.yaw + π`.
      final cosY = math.cos(object.yaw);
      final sinY = math.sin(object.yaw);
      yaw = math.atan2(
        -(toCamera.x * cosY + toCamera.y * sinY),
        -toCamera.x * sinY + toCamera.y * cosY,
      );

      // The ray azimuth is exact on the optical axis, but a perspective
      // ground plane does not keep its lines parallel: away from the centre of
      // the frame the projected footprint turns towards its vanishing point,
      // and a sprite drawn with the ray yaw sits slightly rotated against its
      // own collider.
      //
      // Only the yaw is corrected. The squash has to stay the physical
      // `sin(elevation)`, because the renderer applies it to the whole body,
      // not just to the footprint: solving for the squash that makes **both**
      // edges exactly parallel forces it to `0.05x..2.5x` of the physical
      // value as the camera orbits, and has no solution at all for roughly a
      // tenth of the angles. That reads as props breathing and snapping, which
      // is far worse than the few degrees it removes.
      //
      // So the squash stays put and the yaw splits the residual between the
      // two edges: the least-squares fit of the footprint parallelogram to the
      // projected quad, in closed form, taking the branch nearest the ray
      // azimuth so the sprite never flips its facing.
      final focal = zoom * camera.distance;
      final depthSquared = depth * depth;
      final eyeRight = relative.dot(basis.right);
      final eyeUp = relative.dot(basis.up);
      Offset groundDerivative(double wx, double wy) {
        // Derivative of the projection along the horizontal world direction
        // `(wx, wy, 0)`.
        final dRight = wx * basis.right.x + wy * basis.right.y;
        final dUp = wx * basis.up.x + wy * basis.up.y;
        final dForward = wx * basis.forward.x + wy * basis.forward.y;
        return Offset(
          focal * (dRight * depth - eyeRight * dForward) / depthSquared,
          -focal * (dUp * depth - eyeUp * dForward) / depthSquared,
        );
      }

      // The renderer turns the source `x` axis the other way round from the
      // prop's world `x` axis, and keeps `y` pointing the same way.
      final along = groundDerivative(-cosY, -sinY);
      final across = groundDerivative(-sinY, cosY);
      final squash = SpriteStack.squashFor(pitch);
      final rayYaw = yaw;
      final alongX = along.dx;
      final alongY = along.dy;
      final acrossX = across.dx;
      final acrossY = across.dy;
      final alongLengthSquared = alongX * alongX + alongY * alongY;
      final acrossLengthSquared = acrossX * acrossX + acrossY * acrossY;
      // With the camera at ground level the two footprint axes project onto
      // almost the same screen line: the quad has collapsed, any yaw fits it
      // equally badly, and the fit is ill-conditioned. Keep the ray there.
      final opening = alongLengthSquared > 1e-12 && acrossLengthSquared > 1e-12
          ? (alongX * acrossY - alongY * acrossX).abs() /
              math.sqrt(alongLengthSquared * acrossLengthSquared)
          : 0.0;
      if (object.footprintYawFit && opening > 0.02) {
        final squashSquared = squash * squash;
        // `J(theta) = k1 cos^2 + k2 sin^2 + k3 cos sin` is the squared
        // cross-product residual of the two drawn edges against the projected
        // ones; its minimum is a closed-form `atan2`, and the function has
        // period pi so the candidates are pi/2 apart.
        final k1 = alongY * alongY / alongLengthSquared +
            squashSquared * acrossX * acrossX / acrossLengthSquared;
        final k2 = squashSquared * alongX * alongX / alongLengthSquared +
            acrossY * acrossY / acrossLengthSquared;
        final k3 = 2 *
            squash *
            (-alongY * alongX / alongLengthSquared +
                acrossY * acrossX / acrossLengthSquared);
        var bestYaw = rayYaw;
        var bestCost = double.infinity;
        for (var quadrant = 0; quadrant < 4; quadrant++) {
          final candidate =
              0.5 * math.atan2(k3, k1 - k2) + quadrant * math.pi / 2;
          final cosCandidate = math.cos(candidate);
          final sinCandidate = math.sin(candidate);
          final cost = k1 * cosCandidate * cosCandidate +
              k2 * sinCandidate * sinCandidate +
              k3 * cosCandidate * sinCandidate;
          if (cost < bestCost) {
            bestCost = cost;
            bestYaw = candidate;
          }
        }
        // A yaw is a facing, not a line, and the cost has period pi: reduce
        // modulo pi, then take the branch nearest the ray azimuth so the
        // sprite never swaps front for back.
        var correction = bestYaw - rayYaw;
        correction -= math.pi * (correction / math.pi).roundToDouble();
        // A prop seen almost edge-on can beg for a wild correction; capping it
        // keeps the sprite sane and still follows the projected edges.
        const maxCorrection = 0.35; // ~20 degrees
        yaw =
            rayYaw + correction.clamp(-maxCorrection, maxCorrection).toDouble();
      }
    }

    final bounds = object.stack.boundsFor(
      yaw: yaw,
      pitch: pitch,
      scale: scale,
      spacing: object.spacing,
      cut: object.cut,
      outline: object.outline,
      shadow: object.shadow,
      roll: object.roll,
      rollPivot: object.rollPivot,
      anchor: SpriteStackAnchor.footprintCentre,
      frame: object.frame,
    );
    return SpriteStackSceneProjection(
      position: screen,
      depth: depth,
      scale: scale,
      yaw: yaw,
      pitch: pitch,
      bounds: bounds.rectAt(screen),
    );
  }

  /// Slice decimation for [object] at its current [projection].
  ///
  /// Drawn slices stay at most [sliceLodPixels] device pixels apart: at a
  /// projected scale of `0.5` with `spacing: 1` every second cross-section
  /// would land half a pixel from the one below it, so drawing both is work
  /// the downscale throws away.
  int _autoSliceStep(
    SpriteStackSceneObject object,
    SpriteStackSceneProjection projection,
  ) {
    if (!sliceLod) return 1;
    final gap = object.spacing * projection.scale;
    if (gap <= 0) return 1;
    final step = (sliceLodPixels / gap).floor();
    return step < 1 ? 1 : step;
  }

  /// How many slices `render(sliceStep: step)` draws out of [sliceCount]:
  /// every `step`th one, plus the top slice if the stride does not land on it.
  static int _drawnSliceCount(int sliceCount, int step) {
    if (step <= 1) return sliceCount;
    if (sliceCount <= 0) return 0;
    final multiples = (sliceCount - 1) ~/ step + 1;
    return (sliceCount - 1) % step == 0 ? multiples : multiples + 1;
  }

  /// Screen y of the horizon for [size]: the vanishing line of the ground
  /// plane at `z = 0`.
  ///
  /// The value follows the camera pitch and can fall outside `0..size.height`
  /// — a top-down-ish orbit view pushes it far above the viewport — so clamp it
  /// before using it as a canvas coordinate. Same line the [sky] gradient and
  /// the [ground] fade are built around.
  double horizonY(Size size) {
    final basis = camera.basis;
    // Every horizontal direction lies on the ground plane; project the camera's
    // horizontal heading and take the depth → infinity limit.
    final heading = SpriteStackPoint(basis.forward.x, basis.forward.y, 0);
    if (heading.length < 1e-9) return -size.height;
    final unit = heading.normalized;
    final along = unit.dot(basis.forward);
    if (along < 1e-9) return -size.height;

    final focal = zoom * camera.distance;
    return size.height / 2 - (unit.dot(basis.up) / along) * focal;
  }

  /// Resolves [object]'s [SpriteStackSceneObject.collider] to a world-space
  /// body, or `null` when the prop is walk-through or has an empty footprint.
  ///
  /// The body is centred on the same point the sprite stands on — the centre of
  /// the prop's footprint at [SpriteStackSceneObject.position] — and its faces
  /// come from the volume bounds, in source pixels, or from an explicit
  /// [SpriteStackCollider.size]. Because the renderer also pivots the sprite on
  /// that centre ([SpriteStackAnchor.footprintCentre]), the drawn prop and its
  /// proxy stay on top of each other while the camera orbits.
  ///
  /// Sizes are scaled by the object's `scale`; the height also takes `spacing`
  /// into account.
  SpriteStackCollisionBody? collisionBodyOf(SpriteStackSceneObject object) {
    final collider = object.collider;
    if (collider == null) return null;
    final scale = object.scale;
    if (scale <= 0) return null;

    final double halfWidth;
    final double halfDepth;
    final double height;

    final size = collider.size;
    if (size != null) {
      halfWidth = size.width / 2;
      halfDepth = size.height / 2;
      height = collider.height ?? double.infinity;
    } else {
      final volume = object.collisionVolume(collider.alphaThreshold);
      final bounds = volume.bounds;
      if (bounds == null) return null;
      halfWidth = bounds.width / 2;
      halfDepth = bounds.depth / 2;
      height = collider.height ?? (bounds.maxZ + 1) * object.spacing;
    }

    final padding = collider.padding;
    final boxHalfWidth = (halfWidth + padding) * scale;
    final boxHalfDepth = (halfDepth + padding) * scale;
    if (boxHalfWidth <= 0 || boxHalfDepth <= 0) return null;

    final yaw = object.yaw;
    final cosYaw = math.cos(yaw);
    final sinYaw = math.sin(yaw);
    // The offset is from the footprint centre, in the prop's local frame, so
    // it rotates with the prop and never with the camera.
    final offset = collider.offset * scale;
    final offsetX = offset.dx * cosYaw - offset.dy * sinYaw;
    final offsetY = offset.dx * sinYaw + offset.dy * cosYaw;

    return SpriteStackCollisionBody(
      center: Offset(
        object.position.x + offsetX,
        object.position.y + offsetY,
      ),
      halfWidth: boxHalfWidth,
      halfDepth: boxHalfDepth,
      yaw: yaw,
      height: height * scale,
      object: object,
      trigger: collider.trigger,
    );
  }

  /// Resolves every blocking prop to a world-space body.
  ///
  /// [ignore] skips one object, normally the character being moved (pass the
  /// same object to [move]). [ignoreAll] skips several — a set of observers, or
  /// the target of a line-of-sight query, whose own body would otherwise block
  /// the line to its centre. Bodies no taller than [stepHeight] are left out, so
  /// a character can step over curbs and low props.
  ///
  /// Objects without a [SpriteStackSceneObject.collider] are walk-through and
  /// cost nothing. Volume resolution is cached per object, so repeated calls
  /// only redo the projection maths.
  ///
  /// Trigger bodies (see [SpriteStackCollider.trigger]) are left out unless
  /// [includeTriggers] is set, which is what keeps [move], [blocks] and the
  /// rays from stopping on a checkpoint. [collisionsAt] asks for them.
  List<SpriteStackCollisionBody> collisionBodies({
    SpriteStackSceneObject? ignore,
    Iterable<SpriteStackSceneObject> ignoreAll = const [],
    double stepHeight = 0,
    bool includeTriggers = false,
  }) {
    Set<SpriteStackSceneObject>? skipped;
    if (ignoreAll.isNotEmpty) {
      skipped = Set<SpriteStackSceneObject>.identity()..addAll(ignoreAll);
    }
    final bodies = <SpriteStackCollisionBody>[];
    for (final object in objects) {
      if (identical(object, ignore)) continue;
      if (skipped != null && skipped.contains(object)) continue;
      final body = collisionBodyOf(object);
      if (body == null) continue;
      if (body.trigger && !includeTriggers) continue;
      // A trigger is meant to be driven over, so stepHeight never hides one.
      if (!body.trigger && body.height <= stepHeight) continue;
      bodies.add(body);
    }
    return bodies;
  }

  /// Every body a circle at [position] touches, and therefore every prop —
  /// walls **and** triggers.
  ///
  /// This is [blocks] with the results kept instead of collapsed to a `bool`:
  /// use it for "what am I standing on / inside" queries without moving, and
  /// read [SpriteStackCollisionBody.object] to find the prop.
  ///
  /// It is the counterpart of [move]: [move] only reports what pushed the
  /// character, so a checkpoint or boost pad never shows up there. Here it
  /// does, and `body.trigger` tells the two apart.
  ///
  /// * [radius] is the circle's radius in world units. `0` tests a point.
  /// * [ignore] skips one object, normally the character itself.
  /// * [stepHeight] leaves out blocking bodies no taller than it, matching
  ///   [move]. Triggers ignore it: they are meant to be driven over.
  List<SpriteStackCollisionBody> collisionsAt(
    SpriteStackPoint position, {
    double radius = 0,
    SpriteStackSceneObject? ignore,
    double stepHeight = 0,
  }) {
    final point = Offset(position.x, position.y);
    final hits = <SpriteStackCollisionBody>[];
    for (final body in collisionBodies(
      ignore: ignore,
      stepHeight: stepHeight,
      includeTriggers: true,
    )) {
      if (body.overlaps(point, radius)) hits.add(body);
    }
    return hits;
  }

  /// Draws the collision proxies over a painted frame, for debugging.
  ///
  /// Call it right after [paint], with the same canvas and size. Every prop
  /// with a [SpriteStackSceneObject.collider] is projected back to the screen
  /// as a filled, stroked quad — the same oriented box [move] resolves against,
  /// so what you see is what pushes the character. A vertical post at each
  /// corner shows the proxy height.
  ///
  /// * [ignore] leaves one object out, normally the character.
  /// * [stepHeight] paints bodies no taller than it in [steppedOverColor],
  ///   because [move] walks over them.
  /// * Triggers (see [SpriteStackCollider.trigger]) are painted in
  ///   [triggerColor]: they are reported by [collisionsAt] but never block.
  /// * [circle] and [circleRadius] draw a character's ground circle as 24
  ///   projected segments; a world circle is not a circle on screen under
  ///   perspective.
  ///
  /// Debug only: it rebuilds the bodies on every call, so leave it off in
  /// release. Objects without a collider draw nothing.
  void paintCollisionDebug(
    Canvas canvas,
    Size size, {
    Color color = const Color(0xCC39FF88),
    Color fillColor = const Color(0x1F39FF88),
    Color steppedOverColor = const Color(0xCCFFB020),
    Color steppedOverFillColor = const Color(0x29FFB020),
    Color triggerColor = const Color(0xCC4FC3F7),
    Color triggerFillColor = const Color(0x1F4FC3F7),
    double strokeWidth = 1,
    SpriteStackSceneObject? ignore,
    double stepHeight = 0,
    SpriteStackPoint? circle,
    double circleRadius = 0,
    bool heightPosts = true,
  }) {
    final fill = Paint()..style = PaintingStyle.fill;
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeJoin = StrokeJoin.miter;

    for (final object in objects) {
      if (identical(object, ignore)) continue;
      final body = collisionBodyOf(object);
      if (body == null || body.isDegenerate) continue;

      final steppedOver = !body.trigger && body.height <= stepHeight;
      stroke.color = body.trigger
          ? triggerColor
          : steppedOver
              ? steppedOverColor
              : color;
      fill.color = body.trigger
          ? triggerFillColor
          : steppedOver
              ? steppedOverFillColor
              : fillColor;

      final corners = _bodyCorners(body);
      final path = Path();
      var visible = true;
      for (var i = 0; i < corners.length; i++) {
        final screen = projectPoint(
          SpriteStackPoint(corners[i].dx, corners[i].dy, 0),
          size,
        );
        if (screen == null) {
          visible = false;
          break;
        }
        if (i == 0) {
          path.moveTo(screen.dx, screen.dy);
        } else {
          path.lineTo(screen.dx, screen.dy);
        }
      }
      if (!visible) continue;
      path.close();
      canvas.drawPath(path, fill);
      canvas.drawPath(path, stroke);

      if (heightPosts && body.height.isFinite && body.height > 0) {
        for (final corner in corners) {
          final bottom = projectPoint(
            SpriteStackPoint(corner.dx, corner.dy, 0),
            size,
          );
          final top = projectPoint(
            SpriteStackPoint(corner.dx, corner.dy, body.height),
            size,
          );
          if (bottom != null && top != null) {
            canvas.drawLine(bottom, top, stroke);
          }
        }
      }
    }

    if (circle != null && circleRadius > 0) {
      stroke.color = color;
      const segments = 24;
      final path = Path();
      var visible = true;
      for (var i = 0; i <= segments; i++) {
        final angle = i * 2 * math.pi / segments;
        final screen = projectPoint(
          SpriteStackPoint(
            circle.x + math.cos(angle) * circleRadius,
            circle.y + math.sin(angle) * circleRadius,
            circle.z,
          ),
          size,
        );
        if (screen == null) {
          visible = false;
          break;
        }
        if (i == 0) {
          path.moveTo(screen.dx, screen.dy);
        } else {
          path.lineTo(screen.dx, screen.dy);
        }
      }
      if (visible) canvas.drawPath(path, stroke);
    }
  }

  /// The four world corners of a body's footprint, in order around the box.
  static List<Offset> _bodyCorners(SpriteStackCollisionBody body) {
    final c = math.cos(body.yaw);
    final s = math.sin(body.yaw);
    final ax = Offset(c, s) * body.halfWidth;
    final ay = Offset(-s, c) * body.halfDepth;
    return [
      body.center - ax - ay,
      body.center + ax - ay,
      body.center + ax + ay,
      body.center - ax + ay,
    ];
  }

  /// Whether a circle at [position] with [radius] overlaps any blocking prop.
  ///
  /// A cheap query for "can I stand here?"; [move] uses the same bodies.
  bool blocks(
    SpriteStackPoint position, {
    double radius = 0,
    SpriteStackSceneObject? ignore,
    double stepHeight = 0,
  }) {
    final point = Offset(position.x, position.y);
    for (final body in collisionBodies(
      ignore: ignore,
      stepHeight: stepHeight,
    )) {
      if (body.overlaps(point, radius)) return true;
    }
    return false;
  }

  /// Moves a circle from [position] by [delta], sliding along blocking props.
  ///
  /// The move is swept in substeps no longer than [radius] (or four world
  /// units when [radius] is `0`) so a fast character cannot tunnel through a
  /// prop between frames, and every substep is pushed out of contact along
  /// the contact normal. Pushing along the normal is what keeps the tangential
  /// part of the movement: walking diagonally into a wall slides along it
  /// instead of stopping dead.
  ///
  /// * [radius] is the character's ground radius in world units. `0` is a
  ///   point.
  /// * [ignore] skips one object, normally the character itself.
  /// * [stepHeight] ignores bodies no taller than this, so a curb can be
  ///   walked over.
  /// * [maxSubsteps] caps the sweep cost. The substep is always at most
  ///   [radius], so a move longer than `maxSubsteps × radius` is **truncated**
  ///   instead of taking a long step through a prop. The default covers
  ///   `32 × radius` world units per frame.
  /// * [bounds] keeps the body inside a playable region. It is applied at every
  ///   substep, and again after the props resolve, so the region always has the
  ///   last word: a prop that straddles the edge can end up overlapped, but the
  ///   body never leaves the region. [SpriteStackMoveResult.bounds] reports
  ///   where it ended up, including how far into the soft band it travelled.
  ///
  /// The returned position keeps the requested `z`. Nothing here mutates the
  /// object: move it yourself with the result.
  ///
  /// ```dart
  /// final result = scene.move(
  ///   player.position,
  ///   delta: Offset(vx * dt, vy * dt),
  ///   radius: 12,
  ///   ignore: player,
  ///   bounds: SpriteStackWorldBounds.rect(field, softMargin: 60),
  /// );
  /// player.position = result.position;
  /// if (result.bounds?.outside ?? false) speed *= 0.9; // off the road
  /// ```
  SpriteStackMoveResult move(
    SpriteStackPoint position, {
    required Offset delta,
    double radius = 0,
    SpriteStackSceneObject? ignore,
    double stepHeight = 0,
    int maxSubsteps = 32,
    SpriteStackWorldBounds? bounds,
  }) {
    final start = Offset(position.x, position.y);
    final end = start + delta;
    final bodies = collisionBodies(ignore: ignore, stepHeight: stepHeight);

    SpriteStackWorldBoundsResult? boundsResult;
    var boundsStopped = false;
    Offset settleInBounds(Offset point) {
      if (bounds == null) return point;
      final result = bounds.constrain(point, radius: radius);
      boundsResult = result;
      if (result.clamped) boundsStopped = true;
      return result.position;
    }

    if (bodies.isEmpty || (delta.dx == 0 && delta.dy == 0)) {
      final settled = settleInBounds(end);
      return SpriteStackMoveResult(
        position: SpriteStackPoint(settled.dx, settled.dy, position.z),
        applied: settled - start,
        bounds: boundsResult,
        clampedToBounds: boundsStopped,
      );
    }

    // Broad phase: nothing whose world AABB misses the swept box (inflated by
    // the character radius) can be touched, so open-space movement skips the
    // substep loop entirely.
    final swept = Rect.fromLTRB(
      math.min(start.dx, end.dx) - radius,
      math.min(start.dy, end.dy) - radius,
      math.max(start.dx, end.dx) + radius,
      math.max(start.dy, end.dy) + radius,
    );
    var blockedCandidate = false;
    for (final body in bodies) {
      if (body.bounds.overlaps(swept)) {
        blockedCandidate = true;
        break;
      }
    }
    if (!blockedCandidate) {
      final settled = settleInBounds(end);
      return SpriteStackMoveResult(
        position: SpriteStackPoint(settled.dx, settled.dy, position.z),
        applied: settled - start,
        bounds: boundsResult,
        clampedToBounds: boundsStopped,
      );
    }

    final stride = radius > 1e-6 ? radius : 4.0;
    var steps = (delta.distance / stride).ceil();
    if (steps < 1) steps = 1;
    // Never lengthen a substep to fit the budget: truncate the sweep instead.
    // A substep longer than the radius could land the circle deep inside a
    // prop and resolve out through its far face, which is tunnelling.
    var sweep = delta;
    if (steps > maxSubsteps) {
      steps = maxSubsteps;
      sweep = delta / delta.distance * (maxSubsteps * stride);
    }
    final step = sweep / steps.toDouble();

    var current = start;
    final hits = <SpriteStackCollisionBody>[];
    for (var i = 0; i < steps; i++) {
      var next = settleInBounds(current + step);
      // Settle corners where one body pushes the circle into another; more
      // passes than this tend to fight between two overlapping props.
      for (var pass = 0; pass < 4; pass++) {
        var pushed = false;
        for (final body in bodies) {
          final resolved = body.resolve(next, radius);
          if (resolved == null) continue;
          next = resolved;
          if (!hits.contains(body)) hits.add(body);
          pushed = true;
        }
        if (!pushed) break;
      }
      // The region wins over contact: being nudged into a prop that straddles
      // the edge is recoverable, leaving the world is not.
      next = settleInBounds(next);
      current = next;
    }

    // Report the final position, not the last substep: a prop may have pushed
    // the body back into the soft band (or out of it) after the clamp ran.
    if (bounds != null) {
      boundsResult = bounds.constrain(current, radius: radius);
    }
    return SpriteStackMoveResult(
      position: SpriteStackPoint(current.dx, current.dy, position.z),
      applied: current - start,
      hits: hits,
      bounds: boundsResult,
      clampedToBounds: boundsStopped,
    );
  }

  /// Advances the scene clock by [dt] seconds.
  ///
  /// The per-frame upkeep the scene can do for you, so every caller does not
  /// have to wire a ticker just to keep things moving:
  ///
  /// * accumulates [time];
  /// * adds [dt] to every prop's [SpriteStackSceneObject.time], which drives
  ///   `StackMotion` sway;
  /// * steps each prop's [SpriteStackSceneObject.animation] and copies its
  ///   current frame into [SpriteStackSceneObject.frame].
  ///
  /// Call it once per frame from your ticker, before [paint]. It never moves a
  /// prop by itself: position, yaw, colliders and the camera stay yours.
  ///
  /// ```dart
  /// void tick(Duration elapsed) {
  ///   scene.update(dt);        // sway and frame animation
  ///   player.position = ...;   // your own movement
  /// }
  /// ```
  ///
  /// A prop without an animation keeps whatever `frame` you set. If you drive
  /// `object.time` by hand, do not call this — or the clock advances twice.
  /// Non-finite or non-positive deltas are ignored.
  void update(double dt) {
    if (!dt.isFinite || dt <= 0) return;
    time += dt;
    for (final object in objects) {
      object.time += dt;
      final animation = object.animation;
      if (animation != null) {
        animation.update(dt);
        object.frame = animation.frame;
      }
    }
  }

  /// Draws the backdrop, the ground grid and every visible prop, far to near.
  ///
  /// With [cacheStillFrames] on, the frame is recorded once and replayed while
  /// the scene's fields stay the same; see [stillFrameHits].
  void paint(Canvas canvas, Size size) {
    if (!cacheStillFrames) {
      _paint(canvas, size);
      return;
    }

    final key = _stillKeyFor(size);
    if (key == _stillKey) {
      var picture = _stillPicture;
      if (picture == null) {
        // The second identical frame: record it once, then replay. Recording
        // runs the rasterizer exactly like a normal paint; every frame after
        // this one is a display-list replay.
        final recorder = PictureRecorder();
        _paint(Canvas(recorder), size);
        picture = recorder.endRecording();
        _stillPicture = picture;
        _stillStats = stats;
      } else {
        stats = _stillStats;
      }
      _stillFrameHits++;
      canvas.drawPicture(picture);
      return;
    }

    _stillKey = key;
    _stillPicture?.dispose();
    _stillPicture = null;
    _paint(canvas, size);
  }

  void _paint(Canvas canvas, Size size) {
    final basis = camera.basis;
    _paintBackdrop(canvas, size);

    _paintGround(canvas, size, basis);

    final drawables = <_Drawable>[];
    var behindCamera = 0;
    var culled = 0;
    var tooSmall = 0;
    var slicesDrawn = 0;
    var slicesTotal = 0;
    final minPixels = minimumProjectedPixels;
    for (var index = 0; index < objects.length; index++) {
      final object = objects[index];
      final projection = _projectObject(object, size, basis);
      if (projection == null) {
        behindCamera++;
        continue;
      }
      if (!projection.isVisibleIn(size)) {
        culled++;
        continue;
      }
      if (minPixels > 0 &&
          projection.bounds.width < minPixels &&
          projection.bounds.height < minPixels) {
        tooSmall++;
        continue;
      }
      final step = object.sliceStep ?? _autoSliceStep(object, projection);
      final count = object.stack.sliceCount;
      slicesTotal += count;
      slicesDrawn += _drawnSliceCount(count, step);
      drawables.add(_Drawable(index, object, projection, step));
    }
    stats = SpriteStackSceneStats(
      drawn: drawables.length,
      culled: culled,
      behindCamera: behindCamera,
      tooSmall: tooSmall,
      slicesDrawn: slicesDrawn,
      slicesTotal: slicesTotal,
    );
    drawables.sort((a, b) {
      final byDepth = b.projection.depth.compareTo(a.projection.depth);
      return byDepth != 0 ? byDepth : a.index.compareTo(b.index);
    });

    final outlineFloor = outlineMinimumPixels;
    final shadowFloor = shadowMinimumPixels;
    for (final item in drawables) {
      final object = item.object;
      final projection = item.projection;
      final projectedWidth = projection.bounds.width;
      final projectedHeight = projection.bounds.height;
      // Detail tiers: ink and shadow are each a full sweep of the rasterizer's
      // buffer, and below a few pixels they read as a blot rather than detail.
      final outline = drawOutlines &&
          object.outline &&
          !(outlineFloor > 0 &&
              projectedWidth < outlineFloor &&
              projectedHeight < outlineFloor);
      final shadow = drawShadows &&
          object.shadow &&
          !(shadowFloor > 0 &&
              projectedWidth < shadowFloor &&
              projectedHeight < shadowFloor);
      object.stack.render(
        canvas,
        position: projection.position,
        yaw: projection.yaw,
        pitch: projection.pitch,
        scale: projection.scale,
        spacing: object.spacing,
        frame: object.frame,
        motion: object.motion,
        time: object.time,
        cut: object.cut,
        outline: outline,
        shadow: shadow,
        pixelSnap: object.pixelSnap,
        outlineColor: object.outlineColor,
        shadowColor: object.shadowColor,
        roll: object.roll,
        rollPivot: object.rollPivot,
        sliceStep: item.step,
        anchor: SpriteStackAnchor.footprintCentre,
      );
    }
  }

  /// A hash of everything [paint] reads. Equal hash means an equal frame.
  ///
  /// Written next to the paint code on purpose: a new field that affects the
  /// picture has to be added here too, or the still-frame cache would replay a
  /// stale one. The cache tests change each field in turn.
  int _stillKeyFor(Size size) {
    var hash = size.width.hashCode;
    hash = Object.hash(hash, size.height);

    final camera = this.camera;
    hash = Object.hash(
      hash,
      camera.yaw,
      camera.pitch,
      camera.distance,
      camera.near,
      camera.target.x,
      camera.target.y,
      camera.target.z,
    );
    hash = Object.hash(hash, zoom, background);
    hash = Object.hash(
      hash,
      minimumProjectedPixels,
      outlineMinimumPixels,
      shadowMinimumPixels,
      drawOutlines,
      drawShadows,
      sliceLod,
      sliceLodPixels,
    );

    final sky = this.sky;
    if (sky == null) {
      hash = Object.hash(hash, 0);
    } else {
      hash = Object.hash(
        hash,
        1,
        sky.top,
        sky.horizon,
        sky.bottom,
        sky.horizonFraction,
      );
    }

    final ground = this.ground;
    if (ground == null) {
      hash = Object.hash(hash, 0);
    } else {
      hash = Object.hash(
        hash,
        1,
        ground.extent,
        ground.step,
        ground.color,
        ground.axisColor,
        ground.strokeWidth,
        ground.cellSize,
        ground.fill,
        ground.colorAt,
        ground.fadeColor,
        ground.fadeDistance,
        Object.hashAll(ground.checker),
      );
    }

    final objects = this.objects;
    hash = Object.hash(hash, objects.length);
    for (final object in objects) {
      hash = Object.hash(
        hash,
        identityHashCode(object.stack),
        object.position.x,
        object.position.y,
        object.position.z,
        object.yaw,
        object.billboard,
        object.footprintYawFit,
        object.scale,
        object.spacing,
        object.frame,
        object.outline,
        object.shadow,
        object.pixelSnap,
        object.outlineColor,
        object.shadowColor,
        object.roll,
        object.rollPivot,
        object.sliceStep,
      );
      final motion = object.motion;
      if (motion == null) {
        hash = Object.hash(hash, 0);
      } else {
        // `time` only affects the picture when a motion reads it.
        hash = Object.hash(
          hash,
          1,
          object.time,
          motion.sway,
          motion.speed,
          motion.wave,
          motion.phase,
          motion.lean,
        );
      }
      final cut = object.cut;
      if (cut == null) {
        hash = Object.hash(hash, 0);
      } else {
        hash = Object.hash(hash, cut.top, cut.bottom);
      }
    }
    return hash;
  }

  void _paintBackdrop(Canvas canvas, Size size) {
    final sky = this.sky;
    if (sky != null) {
      _paintSky(canvas, size, sky);
      return;
    }

    final backgroundColor = background;
    if (backgroundColor != null) {
      canvas.drawRect(Offset.zero & size, Paint()..color = backgroundColor);
    }
  }

  void _paintSky(Canvas canvas, Size size, SpriteStackSky sky) {
    final horizon = sky.horizonFraction == null
        ? horizonY(size)
        : sky.horizonFraction! * size.height;
    final below = sky.bottom ?? sky.horizon;

    // The gradient spans the visible sky band, so a sliver of sky still reads
    // as a gradient instead of a single haze tone.
    final skyBottom = horizon.clamp(0.0, size.height).toDouble();
    if (skyBottom > 0) {
      final cached = _skyPaint;
      if (cached == null ||
          _skyPaintKey != sky ||
          _skyPaintSize != size ||
          _skyPaintHorizon != horizon) {
        _skyPaint = Paint()
          ..shader = Gradient.linear(
            Offset.zero,
            Offset(0, horizon),
            <Color>[sky.top, sky.horizon],
          );
        _skyPaintKey = sky;
        _skyPaintSize = size;
        _skyPaintHorizon = horizon;
      }
      canvas.drawRect(
        Rect.fromLTWH(0, 0, size.width, skyBottom),
        _skyPaint!,
      );
    }
    if (skyBottom < size.height) {
      canvas.drawRect(
        Rect.fromLTRB(0, skyBottom, size.width, size.height),
        _skyBottomPaint..color = below,
      );
    }
  }

  void _paintGround(Canvas canvas, Size size, SpriteStackCameraBasis basis) {
    final ground = this.ground;
    if (ground == null || ground.extent <= 0) return;

    // The window of world cells and grid lines the floor covers. Anchored at the
    // origin by default; with `followCamera` it recentres on the eye so the
    // boundary never enters the frame. The recentre happens in whole cells, so
    // the pattern stays locked to world coordinates and nothing slides.
    final cell = ground.cellSize;
    var cellOriginX = -ground.extent;
    var cellOriginY = -ground.extent;
    var cellParityX = 0;
    var cellParityY = 0;
    if (ground.followCamera && cell > 0) {
      // Snap the *origin* to the cell grid rather than offsetting the anchored
      // origin by the eye: `extent` is not always a whole number of cells
      // (2400 / 90 = 26.67), and then the checker would sit off the grid lines.
      cellOriginX =
          ((basis.eye.x - ground.extent) / cell).floorToDouble() * cell;
      cellOriginY =
          ((basis.eye.y - ground.extent) / cell).floorToDouble() * cell;
      cellParityX = (cellOriginX / cell).round();
      cellParityY = (cellOriginY / cell).round();
    }

    final step = ground.step;
    var lineOriginX = 0.0;
    var lineOriginY = 0.0;
    if (ground.followCamera && step > 0) {
      lineOriginX = (basis.eye.x / step).floorToDouble() * step;
      lineOriginY = (basis.eye.y / step).floorToDouble() * step;
    }

    if (ground.paintsFloor) {
      final perspective =
          ground.textureMode == SpriteStackGroundTextureMode.perspective &&
              ground.texture?.image != null;
      if (perspective) {
        _paintGroundPerspective(canvas, size, basis, ground);
      } else {
        _paintGroundCells(
          canvas,
          size,
          basis,
          ground,
          cellOriginX,
          cellOriginY,
          cellParityX,
          cellParityY,
        );
      }
    }
    if (step <= 0) return;

    final paint = Paint()
      ..strokeWidth = ground.strokeWidth
      ..style = PaintingStyle.stroke;

    final steps = (ground.extent / step).floor();
    for (var i = -steps; i <= steps; i++) {
      final offset = i * step;
      final x = lineOriginX + offset;
      final y = lineOriginY + offset;
      paint.color = x.abs() < 1e-9 ? ground.axisColor : ground.color;
      _drawGroundSegment(
        canvas,
        paint,
        SpriteStackPoint(x, lineOriginY - ground.extent, 0),
        SpriteStackPoint(x, lineOriginY + ground.extent, 0),
        size,
        basis,
      );
      paint.color = y.abs() < 1e-9 ? ground.axisColor : ground.color;
      _drawGroundSegment(
        canvas,
        paint,
        SpriteStackPoint(lineOriginX - ground.extent, y, 0),
        SpriteStackPoint(lineOriginX + ground.extent, y, 0),
        size,
        basis,
      );
    }
  }

  /// Draws the floor as one textured mesh built from the plane's projection.
  ///
  /// One `drawVertices` for the whole floor: the texture is sampled from one
  /// texel per image pixel, so detail is independent of
  /// [SpriteStackGround.cellSize]. The plane is split into world-space cells and
  /// each cell is projected, which keeps the texture's affine interpolation
  /// inside a cell accurate to well under a pixel. Cells behind the near plane
  /// or absurdly far off-canvas are skipped, for the same reason the cells are:
  /// a corner next to the near plane projects millions of pixels away and
  /// overflows the rasteriser's fixed point.
  void _paintGroundPerspective(
    Canvas canvas,
    Size size,
    SpriteStackCameraBasis basis,
    SpriteStackGround ground,
  ) {
    final texture = ground.texture;
    final image = texture?.image;
    if (texture == null || image == null || texture.tileSize <= 0) return;

    final extent = ground.extent;
    // With `followCamera` the window rides with the eye; the texture is anchored
    // to world coordinates by the shader, so it does not slide either way.
    final left = ground.followCamera ? basis.eye.x - extent : -extent;
    final top = ground.followCamera ? basis.eye.y - extent : -extent;
    final right = left + extent * 2;
    final bottom = top + extent * 2;

    final clipped = _clipGroundPolygon(
      <SpriteStackPoint>[
        SpriteStackPoint(left, top, 0),
        SpriteStackPoint(right, top, 0),
        SpriteStackPoint(right, bottom, 0),
        SpriteStackPoint(left, bottom, 0),
      ],
      basis,
    );
    if (clipped.length < 3) return;

    final kx = image.width / texture.tileSize;
    final ky = image.height / texture.tileSize;
    final worldToTexture = SpriteStackHomography(
      kx,
      0,
      -kx * texture.offset.dx,
      0,
      ky,
      -ky * texture.offset.dy,
      0,
      0,
      1,
    );

    // Flat colour under the texture: the clipped quad is exact and cheap.
    final projected = <Offset>[
      for (final point in clipped) _toScreen(point, size, basis),
    ];
    final outline = clipGroundPolygonToRect(
      projected,
      Rect.fromLTRB(-1, -1, size.width + 1, size.height + 1),
    );
    if (outline.length >= 3) {
      final path = Path()..moveTo(outline.first.dx, outline.first.dy);
      for (var i = 1; i < outline.length; i++) {
        path.lineTo(outline[i].dx, outline[i].dy);
      }
      path.close();
      final fill = ground.fill;
      if (fill != null) canvas.drawPath(path, Paint()..color = fill);
    }

    // A **screen-space** grid, not a world-space one.
    //
    // `drawVertices` interpolates the texture coordinates affinely, so the
    // error inside a cell grows with its size *on screen*. A world-space grid
    // is tiny in the distance and huge right in front of the camera: the floor
    // shears, and cells entering or leaving the clip rectangle pop in and out
    // as the camera moves (the big squares that flash on the track). Laying the
    // grid out in canvas pixels keeps every cell the same size, so the
    // interpolation error stays sub-pixel and the cells only change at the
    // horizon.
    const cell = 48.0;
    final focal = zoom * camera.distance;
    final eye = basis.eye;
    final forward = basis.forward;
    final axisRight = basis.right;
    final axisUp = basis.up;

    SpriteStackPoint? groundAt(double sx, double sy) {
      final alongRight = (sx - size.width / 2) / focal;
      final alongUp = (size.height / 2 - sy) / focal;
      final dx = forward.x + axisRight.x * alongRight + axisUp.x * alongUp;
      final dy = forward.y + axisRight.y * alongRight + axisUp.y * alongUp;
      final dz = forward.z + axisRight.z * alongRight + axisUp.z * alongUp;
      if (dz.abs() < 1e-9) return null;
      final distance = -eye.z / dz;
      if (distance <= 0) return null;
      return SpriteStackPoint(
        eye.x + dx * distance,
        eye.y + dy * distance,
        0,
      );
    }

    final positions = <Offset>[];
    final texels = <Offset>[];
    final indices = <int>[];
    for (var y0 = 0.0; y0 < size.height; y0 += cell) {
      final y1 = math.min(y0 + cell, size.height);
      for (var x0 = 0.0; x0 < size.width; x0 += cell) {
        final x1 = math.min(x0 + cell, size.width);
        final p00 = groundAt(x0, y0);
        final p10 = groundAt(x1, y0);
        final p11 = groundAt(x1, y1);
        final p01 = groundAt(x0, y1);
        // A corner above the horizon has no ground point: the cell straddles
        // the sky and is skipped. Everything below the horizon is covered.
        if (p00 == null || p10 == null || p11 == null || p01 == null) {
          continue;
        }
        final base = positions.length;
        positions
          ..add(Offset(x0, y0))
          ..add(Offset(x1, y0))
          ..add(Offset(x1, y1))
          ..add(Offset(x0, y1));
        texels
          ..add(worldToTexture.apply(p00.x, p00.y))
          ..add(worldToTexture.apply(p10.x, p10.y))
          ..add(worldToTexture.apply(p11.x, p11.y))
          ..add(worldToTexture.apply(p01.x, p01.y));
        indices.addAll(<int>[
          base,
          base + 1,
          base + 2,
          base,
          base + 2,
          base + 3,
        ]);
      }
    }
    if (indices.isEmpty) return;

    final vertices = Vertices(
      VertexMode.triangles,
      positions,
      textureCoordinates: texels,
      indices: indices,
    );
    final tileMode = texture.repeat ? TileMode.repeated : TileMode.decal;
    final shader = ImageShader(
      image,
      tileMode,
      tileMode,
      _identityMatrix,
      filterQuality: texture.filterQuality,
    );
    canvas.drawVertices(vertices, BlendMode.srcOver, Paint()..shader = shader);
    vertices.dispose();
    shader.dispose();
  }

  void _paintGroundCells(
    Canvas canvas,
    Size size,
    SpriteStackCameraBasis basis,
    SpriteStackGround ground,
    double originX,
    double originY,
    int cellX,
    int cellY,
  ) {
    final cellSize = ground.cellSize;
    if (cellSize <= 0) return;

    final count = (ground.extent * 2 / cellSize).ceil();
    final farX = originX + ground.extent * 2;
    final farY = originY + ground.extent * 2;
    final paint = Paint()
      ..style = PaintingStyle.fill
      // Adjacent cells share edges; anti-aliasing them shows hairline seams.
      ..isAntiAlias = false;

    // Per-frame constants for the cheap reject below.
    final eye = basis.eye;
    final forward = basis.forward;
    final right = basis.right;
    final up = basis.up;
    final focal = zoom * camera.distance;
    final near = camera.near;
    final halfDiag = cellSize * 0.7071067811865476; // half the cell diagonal
    final halfWidth = size.width / 2;
    final halfHeight = size.height / 2;

    for (var iy = 0; iy < count; iy++) {
      final y0 = originY + iy * cellSize;
      final y1 = math.min(y0 + cellSize, farY);
      for (var ix = 0; ix < count; ix++) {
        final x0 = originX + ix * cellSize;
        final x1 = math.min(x0 + cellSize, farX);
        final centerX = (x0 + x1) / 2;
        final centerY = (y0 + y1) / 2;

        // Cells fully behind the near plane, or whose projected centre is
        // farther outside the canvas than the cell's own projected radius,
        // cannot contribute a pixel. Skipping them here avoids building and
        // clipping a polygon (and four projected points) per hidden cell —
        // most of a large floor when the camera looks at one corner.
        final rx = centerX - eye.x;
        final ry = centerY - eye.y;
        final rz = -eye.z;
        final depth = rx * forward.x + ry * forward.y + rz * forward.z;
        if (depth + halfDiag <= near) continue;
        final scale = focal / math.max(depth, near);
        final screenX =
            halfWidth + (rx * right.x + ry * right.y + rz * right.z) * scale;
        final screenY =
            halfHeight - (rx * up.x + ry * up.y + rz * up.z) * scale;
        final radius = halfDiag * focal / math.max(depth - halfDiag, near) + 2;
        if (screenX < -radius ||
            screenX > size.width + radius ||
            screenY < -radius ||
            screenY > size.height + radius) {
          continue;
        }

        var color = ground.colorAt?.call(centerX, centerY);
        color ??= ground.texture?.colorAt(centerX, centerY);
        color ??= ground.checker.isNotEmpty
            // The parity comes from the world cell index, so the checker stays
            // put in the world when the window re-snaps.
            ? ground.checker[(ix + cellX + iy + cellY) % ground.checker.length]
            : ground.fill;
        if (color == null) continue;

        final fadeColor = ground.fadeColor;
        if (fadeColor != null && ground.fadeDistance > 0) {
          final t = (depth / ground.fadeDistance).clamp(0.0, 1.0).toDouble();
          if (t > 0) color = Color.lerp(color, fadeColor, t)!;
        }

        paint.color = color;
        _fillGroundCell(
          canvas,
          paint,
          x0,
          y0,
          x1,
          y1,
          size,
          basis,
        );
      }
    }
  }

  void _fillGroundCell(
    Canvas canvas,
    Paint paint,
    double x0,
    double y0,
    double x1,
    double y1,
    Size size,
    SpriteStackCameraBasis basis,
  ) {
    final corners = <SpriteStackPoint>[
      SpriteStackPoint(x0, y0, 0),
      SpriteStackPoint(x1, y0, 0),
      SpriteStackPoint(x1, y1, 0),
      SpriteStackPoint(x0, y1, 0),
    ];
    final clipped = _clipGroundPolygon(corners, basis);
    if (clipped.length < 3) return;

    // Bound the projected coordinates to the canvas *before* building the path.
    // A corner just past the near plane projects millions of pixels away, and a
    // fill at that magnitude overflows the rasteriser's fixed point — the stray
    // wedges that flicker over the floor. Clipping in screen space is exact, so
    // the visible pixels are unchanged.
    final projected = <Offset>[
      for (final point in clipped) _toScreen(point, size, basis),
    ];
    final visible = clipGroundPolygonToRect(
      projected,
      Rect.fromLTRB(-1, -1, size.width + 1, size.height + 1),
    );
    if (visible.length < 3) return;

    final path = Path()..moveTo(visible.first.dx, visible.first.dy);
    for (var i = 1; i < visible.length; i++) {
      path.lineTo(visible[i].dx, visible[i].dy);
    }
    path.close();
    canvas.drawPath(path, paint);
  }

  /// Sutherland-Hodgman against the camera's near plane.
  List<SpriteStackPoint> _clipGroundPolygon(
    List<SpriteStackPoint> polygon,
    SpriteStackCameraBasis basis,
  ) {
    final clipped = <SpriteStackPoint>[];
    for (var i = 0; i < polygon.length; i++) {
      final current = polygon[i];
      final next = polygon[(i + 1) % polygon.length];
      final currentDepth = (current - basis.eye).dot(basis.forward);
      final nextDepth = (next - basis.eye).dot(basis.forward);
      final currentInside = currentDepth >= camera.near;
      final nextInside = nextDepth >= camera.near;

      if (currentInside) clipped.add(current);
      if (currentInside != nextInside) {
        final t = (camera.near - currentDepth) / (nextDepth - currentDepth);
        clipped.add(current + (next - current) * t);
      }
    }
    return clipped;
  }

  void _drawGroundSegment(
    Canvas canvas,
    Paint paint,
    SpriteStackPoint from,
    SpriteStackPoint to,
    Size size,
    SpriteStackCameraBasis basis,
  ) {
    var start = from;
    var end = to;
    final startDepth = (start - basis.eye).dot(basis.forward);
    final endDepth = (end - basis.eye).dot(basis.forward);
    if (startDepth < camera.near && endDepth < camera.near) return;

    if (startDepth < camera.near) {
      final t = (camera.near - startDepth) / (endDepth - startDepth);
      start = start + (end - start) * t;
    } else if (endDepth < camera.near) {
      final t = (camera.near - endDepth) / (startDepth - endDepth);
      end = end + (start - end) * t;
    }

    // A grid line that passes close to the eye is clipped at the near plane a
    // few units in front of it, but still runs kilometres to the side, so it
    // projects to coordinates in the millions of pixels. Stroke rasterisation
    // at that magnitude is where the light streaks come from. Clip in screen
    // space: the visible part of the line is preserved exactly.
    final pad = paint.strokeWidth + 2;
    final segment = clipGroundSegmentToRect(
      _toScreen(start, size, basis),
      _toScreen(end, size, basis),
      Rect.fromLTRB(-pad, -pad, size.width + pad, size.height + pad),
    );
    if (segment == null) return;

    canvas.drawLine(segment.$1, segment.$2, paint);
  }

  Offset _toScreen(
    SpriteStackPoint point,
    Size size,
    SpriteStackCameraBasis basis,
  ) {
    final relative = point - basis.eye;
    final depth = math.max(relative.dot(basis.forward), 1e-6);
    final scale = zoom * camera.distance / depth;
    return Offset(
      size.width / 2 + relative.dot(basis.right) * scale,
      size.height / 2 - relative.dot(basis.up) * scale,
    );
  }
}

class _Drawable {
  const _Drawable(this.index, this.object, this.projection, this.step);

  final int index;
  final SpriteStackSceneObject object;
  final SpriteStackSceneProjection projection;
  final int step;
}
