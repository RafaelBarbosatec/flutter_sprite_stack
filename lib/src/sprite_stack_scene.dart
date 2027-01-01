import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'slice_cut.dart';
import 'sprite_stack.dart';
import 'sprite_stack_animation.dart';
import 'sprite_stack_camera.dart';
import 'sprite_stack_collision.dart';
import 'sprite_stack_cutout.dart';
import 'sprite_stack_group.dart';
import 'sprite_stack_ground_clip.dart';
import 'sprite_stack_ground_texture.dart';
import 'sprite_stack_homography.dart';
import 'sprite_stack_motion.dart';
import 'sprite_stack_particles.dart';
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

/// Where a prop's ground shadow is cast when [SpriteStackSceneObject.position]
/// is above the ground.
enum SpriteStackShadowAnchor {
  /// The shadow travels with the prop: lifting it lifts the shadow too. The
  /// default, and what every prop did before this existed.
  prop,

  /// The shadow stays on the ground plane (`z = 0`) under the prop, the way a
  /// jump reads: the body rises, its shadow does not. `shadowHeightSpread`
  /// then widens and lightens the shadow with height.
  ground,
}

/// A prop placed in a [SpriteStackScene].
///
/// [position] is the point the prop stands on: the centre of its ground
/// footprint. The sprite is drawn around it with
/// [SpriteStackAnchor.footprintCentre], so the prop turns in place while the
/// camera orbits and its pixels stay inside its collision box.
/// [yaw] is the prop's world rotation. By default the scene derives the visible
/// sprite yaw from the camera's orientation and the pitch from the prop's own
/// elevation to the eye, so the prop stays aligned with the projected ground
/// plane and reads as a fixed object on the map while the camera moves: orbiting
/// turns it with the world, travelling past it does not rotate it, and distance
/// closes it up towards edge-on.
///
/// Set [billboard] to `true` for a true billboard: the prop is drawn with its
/// [yaw] as a fixed screen-space angle, so it always keeps one facing on screen
/// instead of turning with the world.
///
/// [scale] is a multiplier on the projected art scale. The scene does not own
/// the [stack]; dispose it yourself when no scene uses it.
class SpriteStackSceneObject {
  SpriteStackSceneObject({
    required SpriteStack stack,
    this.group,
    this.position = SpriteStackPoint.zero,
    this.yaw = 0,
    this.billboard = false,
    this.scale = 1,
    this.spacing = 1,
    this.frame = 0,
    this.time = 0,
    this.motion,
    this.cut,
    this.outline = true,
    this.shadow = SpriteStackShadowMode.cast,
    this.shadowAnchor = SpriteStackShadowAnchor.prop,
    this.shadowHeightSpread = 0,
    this.pixelSnap = true,
    this.outlineColor = const Color(0xFF181C24),
    this.shadowColor = const Color(0x55000000),
    this.shadowOffset,
    this.roll = 0,
    this.rollPivot = 0,
    this.collider,
    this.pickPadding = 0,
    this.userData,
    this.animation,
  }) : _stack = stack {
    final g = group;
    assert(
      g == null || identical(g.stack, stack),
      'SpriteStackSceneObject.group has to be built around the same stack the '
      'prop is created with: pass `stack: group.stack`.',
    );
    assert(
      shadowHeightSpread >= 0,
      'shadowHeightSpread widens the shadow per unit of height, so it '
      'cannot be negative.',
    );
  }

  SpriteStack _stack;

  /// The stack this prop draws.
  ///
  /// Mutable so a prop can switch animation strips at runtime — usually
  /// through [animation], a `SpriteStackAnimator` whose clips use different
  /// stacks: `scene.update(dt)` points this field at the active clip's stack.
  /// Changing it drops the cached collision volume, which is rebuilt from the
  /// new stack on demand. With a [group] the parent is the stack the group
  /// draws and the prop cannot switch stacks. The collider and the picking
  /// bounds follow whichever stack is current.
  SpriteStack get stack => _stack;
  set stack(SpriteStack value) {
    if (identical(value, _stack)) return;
    assert(
      group == null,
      'A grouped prop draws its group parent: clear `group` before switching '
      '`stack` (or animate the parent\'s frames instead).',
    );
    _stack = value;
    _collisionVolume = null;
    _collisionVolumeThreshold = null;
    _collisionBody = null;
    _collisionBodyKey = null;
  }

  /// Parts drawn around [stack], or `null` for a plain stack.
  ///
  /// A [SpriteStackGroup] merges the parent and its children — steering wheels,
  /// a turret, a rotor — into one silhouette with one outline and one shadow.
  /// The scene treats the group as one prop: the projection, the culling, the
  /// picking bounds and the cutout window all use
  /// `SpriteStackGroup.boundsFor`, so a wheel that sticks out past the body is
  /// inside the pick rectangle and keeps the prop from being culled, and
  /// `paint` (or the GPU `renderScene`) draws the merged group in the prop's
  /// depth band.
  ///
  /// [stack] must be `group.stack`. [SpriteStackScene.update] does not swap
  /// the stack of a grouped prop — the group owns its parent — though its
  /// animation still drives [frame]. The collision volume comes from [stack]
  /// alone, not from the children: give the prop an explicit
  /// [SpriteStackCollider.size] when the wheels are what the player bumps into.
  final SpriteStackGroup? group;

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
  /// A [SpriteStackAnimation] plays one stack's frames; a
  /// [SpriteStackAnimator] plays one of several named clips (idle, run, ...)
  /// and may switch the prop to another stack. When set, `update(dt)` steps
  /// the player, copies its current frame into [frame] and, if the player's
  /// stack changed, points [stack] at it (the collision volume is rebuilt on
  /// demand). Leave it `null` and drive [frame] (and [stack]) yourself. The
  /// scene does not create, pause or dispose the player or its stacks.
  SpriteStackFramePlayer? animation;

  /// When `true`, [yaw] is a fixed screen-space angle and the camera orbit does
  /// not rotate the prop. The default `false` keeps the prop aligned with the
  /// projected ground plane, which is what most scenery should use.
  bool billboard;

  double scale;
  double spacing;
  int frame;
  double time;
  StackMotion? motion;
  SliceCut? cut;
  bool outline;

  /// What this prop draws of itself and its ground shadow, forwarded to
  /// `SpriteStack.render`: [SpriteStackShadowMode.cast] (the default) draws the
  /// prop with its shadow, [SpriteStackShadowMode.none] draws the prop alone
  /// and [SpriteStackShadowMode.only] draws just the shadow — an invisible
  /// caster, still depth-sorted at its ground point.
  SpriteStackShadowMode shadow;
  bool pixelSnap;
  Color outlineColor;
  Color shadowColor;

  /// Where the shadow lands when [position] is above the ground.
  ///
  /// `prop` (the default) draws the shadow with the body, so lifting the prop
  /// lifts the shadow; `ground` keeps the shadow on the plane under it while
  /// the body rises — a jump, a take-off. The shadow sorts by its own ground
  /// point, so a nearer prop still covers it.
  SpriteStackShadowAnchor shadowAnchor;

  /// How much the ground shadow spreads and fades with height.
  ///
  /// `0` (the default) keeps the shadow the size and opacity [shadowColor]
  /// asks for. With `f = 1 + z * shadowHeightSpread` the shadow is drawn `f`
  /// times as wide while [shadowColor]'s alpha is divided by `f`: at `0.01`, a
  /// prop 50 units up casts a shadow 1.5× as wide at about two thirds of the
  /// opacity — the soft, spreading penumbra of a thing high off the floor.
  ///
  /// Only applies when [shadowAnchor] is [SpriteStackShadowAnchor.ground]; a
  /// prop whose shadow travels with it scales as a whole already.
  double shadowHeightSpread;

  /// Where this prop throws its ground shadow, in art pixels; `null` (the
  /// default) uses [SpriteStackScene.shadowOffset]. Set it to make one prop
  /// catch the light differently (a lamp, a fire, a prop under a canopy).
  Offset? shadowOffset;

  /// Screen-space tilt of the finished sprite, in radians, forwarded to
  /// `SpriteStack.render`.
  ///
  /// Like the pitch squash it is a drawing effect, not a re-projection: the
  /// silhouette rotates and no new side of the prop is revealed. The baked
  /// ground shadow tilts with the body, so pair a banked airborne prop with
  /// `shadow: SpriteStackShadowMode.none`.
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
  SpriteStackCollisionBody? _collisionBody;
  Object? _collisionBodyKey;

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

  /// Prop yaw passed to `SpriteStack.render`: derived from the camera's yaw for
  /// world-aligned props, or the fixed screen-space yaw for billboards.
  final double yaw;

  /// Prop pitch passed to `SpriteStack.render`: the elevation from the prop to
  /// the eye for world-aligned props, so a distant prop is seen more edge-on,
  /// or the camera's pitch for billboards.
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
    this.cutouts = 0,
    this.slicesDrawn = 0,
    this.slicesTotal = 0,
    this.particles = 0,
  });

  /// Props that reached `SpriteStack.render`.
  final int drawn;

  /// Props whose projected bounds miss the canvas.
  final int culled;

  /// Props behind the camera's near plane.
  final int behindCamera;

  /// Props smaller than [SpriteStackScene.minimumProjectedPixels].
  final int tooSmall;

  /// Props that had a cutout applied in the last frame.
  ///
  /// One or two is the normal case; a number that keeps growing means the
  /// window radius is too large for the scene's prop density, and every one of
  /// them costs an extra layer composite.
  final int cutouts;

  /// Cross-sections the last frame asked the rasterizer to draw, after slice
  /// LOD. A `SliceCut` can still hide some of them.
  final int slicesDrawn;

  /// Cross-sections [drawn] props would have asked for without slice LOD.
  final int slicesTotal;

  /// Particles the last frame painted, from
  /// [SpriteStackScene.particles]; `0` without a particle system.
  final int particles;

  /// How much slice LOD saved, as a fraction of [slicesTotal].
  double get sliceLodSaving =>
      slicesTotal == 0 ? 0 : 1 - slicesDrawn / slicesTotal;

  /// Every prop in the scene.
  int get total => drawn + culled + behindCamera + tooSmall;

  @override
  String toString() => 'drawn $drawn, culled $culled, behind $behindCamera, '
      'tiny $tooSmall, cut $cutouts, slices $slicesDrawn/$slicesTotal'
      '${particles > 0 ? ', particles $particles' : ''}';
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
/// Sorting uses world bounds to order separated props where their projected
/// bounds overlap, with centre depth as a fallback. Two intersecting props
/// cannot resolve per pixel.
class SpriteStackScene {
  SpriteStackScene({
    SpriteStackCamera? camera,
    this.zoom = 1,
    this.background,
    this.sky,
    this.ground,
    this.cutout,
    this.particles,
    this.shadowOffset = const Offset(2, 3),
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

  /// Window cut through props that stand between the camera and a subject.
  ///
  /// `null` (the default) leaves every prop opaque. See
  /// [SpriteStackSceneCutout] for the two modes and what they cost.
  SpriteStackSceneCutout? cutout;

  /// Props in the scene. Order only breaks depth ties.
  List<SpriteStackSceneObject> objects;

  /// Particle system drawn with the props, or `null` for none.
  ///
  /// The scene advances it in [update] and paints it in depth order among the
  /// props ([SpriteStackParticleSystem.paintFarTo]): smoke behind a house
  /// stays behind it. [SpriteStackSceneStats.particles] counts what the last
  /// frame drew.
  SpriteStackParticleSystem? particles;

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

  /// Where the scene's light throws the ground shadows, in art pixels:
  /// `(2, 3)` (down-right) by default, the same offset `SpriteStack.render`
  /// uses. Change it to move the sun — the props' shadows all swing together,
  /// and returning it to `Offset(2, 3)` restores the default look.
  ///
  /// The shadow is the prop's ground silhouette translated, not stretched, so
  /// a few art pixels each way reads as a light direction; a long offset
  /// leaves the shadow floating away from the prop. Per object, see
  /// [SpriteStackSceneObject.shadowOffset].
  ///
  /// The still-frame cache hashes it, so a scene that animates the offset
  /// repaints, and a scene that leaves it alone still caches.
  Offset shadowOffset;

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
    _disposeGroundShader();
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

  /// The projection of the shadow [object] casts on the ground while its body
  /// is lifted ([SpriteStackSceneObject.shadowAnchor] is
  /// [SpriteStackShadowAnchor.ground]).
  ///
  /// The point is the prop's own `x`/`y` with `z = 0`, and the scale carries
  /// [SpriteStackSceneObject.shadowHeightSpread] so the shadow spreads with
  /// height and keeps the ground's pitch instead of tilting with the body.
  /// Returns `null` when the shadow travels with the prop (`shadowAnchor` is
  /// `prop`), when [SpriteStackSceneObject.position] is on the ground or when
  /// the point is behind the camera. Whether the shadow is drawn at all is a
  /// separate question: `scene.drawShadows`, `object.shadow` and the
  /// `shadowMinimumPixels` tier still apply.
  SpriteStackSceneProjection? projectGroundShadow(
    SpriteStackSceneObject object,
    Size size,
  ) {
    if (object.shadowAnchor != SpriteStackShadowAnchor.ground) return null;
    if (object.position.z == 0) return null;
    final basis = camera.basis;
    final rx = object.position.x - basis.eye.x;
    final ry = object.position.y - basis.eye.y;
    final rz = -basis.eye.z;
    final depth =
        rx * basis.forward.x + ry * basis.forward.y + rz * basis.forward.z;
    if (depth < camera.near) return null;
    final perspective = zoom * camera.distance / depth;
    final screen = Offset(
      size.width / 2 +
          (rx * basis.right.x + ry * basis.right.y + rz * basis.right.z) *
              perspective,
      size.height / 2 -
          (rx * basis.up.x + ry * basis.up.y + rz * basis.up.z) * perspective,
    );
    final horizontal = math.sqrt(rx * rx + ry * ry);
    final pitch = object.billboard
        ? camera.pitch
        : (horizontal < 1e-9 ? math.pi / 2 : math.atan2(-rz, horizontal));
    final yaw =
        object.billboard ? object.yaw : camera.yaw - object.yaw + math.pi;
    final scale = perspective * object.scale * _shadowHeightFactor(object);
    return SpriteStackSceneProjection(
      position: screen,
      depth: depth,
      scale: scale,
      yaw: yaw,
      pitch: pitch,
      bounds: _groundShadowBounds(object, screen, yaw, pitch, scale),
    );
  }

  /// `1 + z * shadowHeightSpread`: how much wider a ground shadow is drawn at
  /// the prop's height. `1` when the spread is off.
  static double _shadowHeightFactor(SpriteStackSceneObject object) {
    final spread = object.shadowHeightSpread;
    if (spread <= 0) return 1;
    final z = object.position.z.abs();
    return z <= 0 ? 1 : 1 + z * spread;
  }

  /// `1 / (1 + z * shadowHeightSpread)`: the share of [shadowColor]'s alpha a
  /// ground shadow keeps at the prop's height, so a shadow that spreads also
  /// thins out.
  static double _shadowHeightAlpha(SpriteStackSceneObject object) =>
      1 / _shadowHeightFactor(object);

  /// The projected box of the footprint [object] throws on the ground, used by
  /// the shadow's own depth-sort entry for culling and the cutout touch test.
  Rect _groundShadowBounds(
    SpriteStackSceneObject object,
    Offset screen,
    double yaw,
    double pitch,
    double scale,
  ) {
    const cut = SliceCut(top: 0);
    final group = object.group;
    if (group == null) {
      return object.stack
          .boundsFor(
            yaw: yaw,
            pitch: pitch,
            scale: scale,
            spacing: object.spacing,
            cut: cut,
            outline: false,
            shadow: SpriteStackShadowMode.only,
            shadowOffset: object.shadowOffset ?? shadowOffset,
            anchor: SpriteStackAnchor.footprintCentre,
            frame: object.frame,
          )
          .rectAt(screen);
    }
    return group
        .boundsFor(
          yaw: yaw,
          pitch: pitch,
          scale: scale,
          spacing: object.spacing,
          cut: cut,
          outline: false,
          shadow: SpriteStackShadowMode.only,
          anchor: SpriteStackAnchor.footprintCentre,
          frame: object.frame,
        )
        .rectAt(screen);
  }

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

  /// Frames [points] in a target of [size] the way a diorama is shot, and
  /// returns the zoom it set on [zoom] and the camera.
  ///
  /// This is the overview camera for a whole scene: it points [camera] from
  /// [yaw] and [pitch], pulls it far enough back that the projection reads as
  /// a **parallel** one, pans the target until the projected bounds of
  /// [points] sit in the middle of the frame, and sets [zoom] to the largest
  /// value that keeps every point inside with [margin] pixels to spare.
  ///
  /// The distance is the point of it. This projection scales a prop by
  /// `zoom * distance / depth` and takes its elevation from the eye
  /// (`atan2(height, horizontalDistance)`), so a close camera over a wide
  /// scene draws the near props larger and with a steeper roof than the far
  /// ones: identical props look crooked against each other, and a travelling
  /// chase camera makes every prop change shape as it passes. With the
  /// distance solved from the bounds (400 × their radius, or [distance] when
  /// given) the scale and elevation spread across the frame stays under half a
  /// percent and the scene reads as the parallel projection its grid is laid
  /// out for. The scale at the target is [zoom] whatever the distance, so
  /// nothing else about the framing changes — the same town fits a square, a
  /// portrait phone or a wide window.
  ///
  /// [points] are the world points that have to stay visible — usually the
  /// corners of the terrain plus the top of every prop (see
  /// [SpriteStackSceneObject.boundsFor] for those boxes). Call it again when
  /// the target size changes, or when the user turns the scene: it costs a
  /// handful of projections per pass, not a paint.
  ///
  /// ```dart
  /// final zoom = scene.fitCamera(
  ///   points, // terrain corners + the top of every prop
  ///   size,
  ///   yaw: 0.75,
  ///   pitch: 0.62,
  /// );
  /// // scene.camera (yaw, pitch, distance, target) and scene.zoom are set;
  /// // paint the scene at [size].
  /// ```
  double fitCamera(
    Iterable<SpriteStackPoint> points,
    Size size, {
    double yaw = 0.6,
    double pitch = 0.55,
    double margin = 10,
    double? distance,
  }) {
    if (size.isEmpty) return zoom;
    final list = points is List<SpriteStackPoint> ? points : points.toList();
    if (list.isEmpty) return zoom;
    final availableWidth = math.max(0.0, size.width - 2 * margin);
    final availableHeight = math.max(0.0, size.height - 2 * margin);
    // Centre and radius of the set: the first target and the distance that
    // makes the projection parallel (a diorama's worth of depth spread is
    // bounded by the radius).
    var minX = double.infinity;
    var maxX = double.negativeInfinity;
    var minY = double.infinity;
    var maxY = double.negativeInfinity;
    var minZ = double.infinity;
    var maxZ = double.negativeInfinity;
    for (final point in list) {
      if (point.x < minX) minX = point.x;
      if (point.x > maxX) maxX = point.x;
      if (point.y < minY) minY = point.y;
      if (point.y > maxY) maxY = point.y;
      if (point.z < minZ) minZ = point.z;
      if (point.z > maxZ) maxZ = point.z;
    }
    final centre = SpriteStackPoint(
      (minX + maxX) / 2,
      (minY + maxY) / 2,
      (minZ + maxZ) / 2,
    );
    var radius = 0.0;
    for (final point in list) {
      final dx = point.x - centre.x;
      final dy = point.y - centre.y;
      final dz = point.z - centre.z;
      final squared = dx * dx + dy * dy + dz * dz;
      if (squared > radius) radius = squared;
    }
    radius = math.sqrt(radius);
    camera
      ..yaw = yaw
      ..pitch = pitch
      ..distance = distance ?? math.max(radius * 400, camera.near * 10)
      ..target = centre;

    var fitted = 1.0;
    for (var pass = 0; pass < 4; pass++) {
      zoom = 1;
      var left = double.infinity;
      var right = double.negativeInfinity;
      var top = double.infinity;
      var bottom = double.negativeInfinity;
      for (final point in list) {
        final screen = projectPoint(point, size);
        if (screen == null) continue;
        if (screen.dx < left) left = screen.dx;
        if (screen.dx > right) right = screen.dx;
        if (screen.dy < top) top = screen.dy;
        if (screen.dy > bottom) bottom = screen.dy;
      }
      if (!left.isFinite || right <= left || bottom <= top) break;
      // Pan: the bounds' centre goes to the middle of the target. At zoom 1 a
      // world unit along the camera's right / up axes is one target pixel, and
      // moving target (with the eye) by `delta` moves the image by `-delta`.
      final basis = camera.basis;
      final alongRight = (left + right) / 2 - size.width / 2;
      final alongUp = size.height / 2 - (top + bottom) / 2;
      camera.target = SpriteStackPoint(
        camera.target.x + basis.right.x * alongRight + basis.up.x * alongUp,
        camera.target.y + basis.right.y * alongRight + basis.up.y * alongUp,
        camera.target.z + basis.right.z * alongRight + basis.up.z * alongUp,
      );
      final zoomX = availableWidth / (right - left);
      final zoomY = availableHeight / (bottom - top);
      fitted = math.min(zoomX, zoomY);
    }
    zoom = fitted > 0 ? fitted : 1;
    return zoom;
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

  /// The visible prop under [screen], or null for empty space.
  ///
  /// By default the source alpha is sampled at the projected slice coordinates,
  /// so transparent corners do not block props behind them. [hitSlop] allows
  /// a nearby visible pixel to be picked, in canvas pixels. An exact hit takes
  /// priority over a nearby one. Among overlapping hits the scene's depth order
  /// is used. Groups and stacks without readable pixels fall back to bounds.
  ///
  /// [where] filters props before hit testing, for example to exclude floors.
  /// Set [pixelPerfect] to false for the original rectangular picking.
  /// Explicit [padding] or [SpriteStackSceneObject.pickPadding] uses the
  /// padded rectangle for that prop, preserving the art-pixel padding API.
  SpriteStackSceneObject? objectAt(
    Offset screen,
    Size size, {
    double padding = 0,
    bool pixelPerfect = true,
    double hitSlop = 3,
    bool Function(SpriteStackSceneObject object)? where,
    SpriteStackSceneObject? ignore,
  }) {
    final hits = <({
      SpriteStackSceneObject object,
      SpriteStackSceneProjection projection,
      int index,
      double distance,
    })>[];
    final basis = camera.basis;
    final slop = math.max(0.0, hitSlop);
    for (var index = 0; index < objects.length; index++) {
      final object = objects[index];
      if (identical(object, ignore) || (where != null && !where(object))) {
        continue;
      }
      final projection = _projectObject(object, size, basis);
      if (projection == null) continue;
      final extra = (padding + object.pickPadding) * projection.scale;
      final bounds =
          extra == 0 ? projection.bounds : projection.bounds.inflate(extra);
      if (bounds.isEmpty) continue;
      final usePixels = pixelPerfect &&
          extra == 0 &&
          object.group == null &&
          object.stack.rgbaPixels != null;
      double distance = 0;
      if (usePixels) {
        if (object.shadow == SpriteStackShadowMode.only ||
            !bounds.inflate(slop + 2 * projection.scale).contains(screen)) {
          continue;
        }
        if (!_stackPixelAt(object, projection, screen)) {
          if (slop == 0) continue;
          // Test two rings in screen space. The radius remains usable at
          // different zoom levels and exact hits are always considered first.
          var found = false;
          for (final radius in [slop / 2, slop]) {
            for (var i = 0; i < 8; i++) {
              final angle = i * math.pi / 4;
              final sample = screen +
                  Offset(math.cos(angle) * radius, math.sin(angle) * radius);
              if (_stackPixelAt(object, projection, sample)) {
                distance = radius;
                found = true;
                break;
              }
            }
            if (found) break;
          }
          if (!found) continue;
        }
      } else if (!bounds.contains(screen)) {
        continue;
      }
      hits.add((
        object: object,
        projection: projection,
        index: index,
        distance: distance
      ));
    }
    if (hits.isEmpty) return null;
    final closest = hits.map((hit) => hit.distance).reduce(math.min);
    hits.removeWhere((hit) => hit.distance > closest);
    hits.sort((a, b) {
      final depth = b.projection.depth.compareTo(a.projection.depth);
      return depth != 0 ? depth : a.index.compareTo(b.index);
    });
    sortSpriteStackDepth(
      hits,
      eye: camera.eye,
      objectOf: (entry) => entry.object,
      projectionOf: (entry) => entry.projection,
      groundShadowOf: (_) => false,
    );
    return hits.last.object;
  }

  // Inverse of the core slice projection. Read the already decoded pixels;
  // no GPU readback or per-frame image allocation is required.
  bool _stackPixelAt(
    SpriteStackSceneObject object,
    SpriteStackSceneProjection projection,
    Offset screen,
  ) {
    final stack = object.stack;
    final pixels = stack.rgbaPixels;
    final scale = projection.scale;
    if (pixels == null || scale <= 0) return false;
    final frame = object.frame.clamp(0, stack.frameCount - 1);
    final position = projection.position +
        stack.anchorOffset(
          anchor: SpriteStackAnchor.footprintCentre,
          yaw: projection.yaw,
          pitch: projection.pitch,
          scale: scale,
          frame: frame,
        );
    if (object.roll != 0) {
      final pivot = Offset(
          position.dx,
          position.dy -
              stack.heightFor(
                      pitch: projection.pitch, spacing: object.spacing) *
                  scale *
                  object.rollPivot);
      final delta = screen - pivot;
      final c = math.cos(object.roll), s = math.sin(object.roll);
      screen = pivot +
          Offset(delta.dx * c + delta.dy * s, -delta.dx * s + delta.dy * c);
    }
    final squash = SpriteStack.squashFor(projection.pitch);
    final rawY = position.dy - stack.sliceHeight * squash * scale / 2;
    final ax = object.pixelSnap ? position.dx.roundToDouble() : position.dx;
    final ay = object.pixelSnap ? rawY.roundToDouble() : rawY;
    var x = (screen.dx - ax) / scale;
    var y = (screen.dy - ay) / scale;
    if (object.pixelSnap) {
      x = x.floorToDouble();
      y = y.floorToDouble();
    }
    final ca = math.cos(projection.yaw), sa = math.sin(projection.yaw);
    final w = stack.sliceWidth, h = stack.sliceHeight;
    final n = stack.sliceCount;
    final stride = w * n;
    final invSquash = 1 / math.max(squash, 0.1);
    final motion = object.motion;
    for (var z = n - 1; z >= 0; z--) {
      if ((object.cut?.visibilityAt(z) ?? 1) <= 0) continue;
      final shift = motion?.offsetAt(z, n, object.time) ?? Offset.zero;
      final dx = x - shift.dx.roundToDouble();
      final dy = (y + (z * object.spacing).round() - shift.dy.roundToDouble()) *
          invSquash;
      final sx = dx * ca + dy * sa + w / 2;
      final sy = -dx * sa + dy * ca + h / 2;
      if (sx < 0 || sy < 0 || sx >= w || sy >= h) continue;
      final at =
          (((frame * h + sy.toInt()) * stride + z * w + sx.toInt()) * 4) + 3;
      if (pixels[at] != 0) return true;
    }
    return false;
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
    int mask = kSpriteStackAllCollisionLayers,
  }) {
    final length = direction.distance;
    if (length < 1e-9 || maxDistance <= 0 || maxDistance.isNaN) return null;
    final unit = Offset(direction.dx / length, direction.dy / length);
    final origin = Offset(from.x, from.y);

    SpriteStackRayHit? nearest;
    for (final body in collisionBodies(
      ignore: ignore,
      stepHeight: stepHeight,
      mask: mask,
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
  /// * [mask] keeps only bodies whose layer shares a bit with it; with none,
  ///   every body is tested (see [SpriteStackCollider.layer]).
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
    int mask = kSpriteStackAllCollisionLayers,
  }) {
    final length = direction.length;
    if (length < 1e-9 || maxDistance <= 0 || maxDistance.isNaN) return null;
    final unit = direction * (1 / length);

    SpriteStackRayHit? nearest;
    for (final body in collisionBodies(
      ignore: ignore,
      ignoreAll: ignoreAll,
      stepHeight: stepHeight,
      mask: mask,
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
  /// break sight. [mask] tests only the bodies whose layer shares a bit with
  /// it — a guard looking for the player ignores walls on another layer, or
  /// sees only them.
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
    int mask = kSpriteStackAllCollisionLayers,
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
      mask: mask,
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
    final rx = object.position.x - basis.eye.x;
    final ry = object.position.y - basis.eye.y;
    final rz = object.position.z - basis.eye.z;
    final depth =
        rx * basis.forward.x + ry * basis.forward.y + rz * basis.forward.z;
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
      size.width / 2 +
          (rx * basis.right.x + ry * basis.right.y + rz * basis.right.z) *
              perspective,
      size.height / 2 -
          (rx * basis.up.x + ry * basis.up.y + rz * basis.up.z) * perspective,
    );
    final scale = perspective * object.scale;

    // The yaw comes from the camera's orientation, not from the ray to the
    // prop: a follow camera that only *travels* changes that ray continuously,
    // so a per-prop yaw rotated every prop as the subject drove past it — worst
    // when the prop slipped behind the subject, close to the eye.
    //
    // The pitch is the opposite case. It is what makes distance readable: a
    // prop far from the eye is seen almost edge-on, so its roof has to close up
    // as the camera pulls away. A single camera pitch drew the whole roof of a
    // house across the map. Every world-aligned prop therefore takes the
    // elevation to the eye at its own position; only the yaw stays shared.
    //
    // Billboards face the screen, so they keep the camera's pitch: tilting the
    // camera tilts them with the frame.
    final horizontal = math.sqrt(rx * rx + ry * ry);
    final pitch = object.billboard
        ? camera.pitch
        : (horizontal < 1e-9 ? math.pi / 2 : math.atan2(-rz, horizontal));
    final yaw =
        object.billboard ? object.yaw : camera.yaw - object.yaw + math.pi;

    final group = object.group;
    final bounds = group == null
        ? object.stack.boundsFor(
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
          )
        : group.boundsFor(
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

  /// Cross-sections a group draws before the slice LOD: the parent's plus every
  /// visible child's, like `SpriteStackGroup.render` merges them.
  static int _groupSliceCount(SpriteStackGroup group) {
    var total = group.stack.sliceCount;
    for (final child in group.children) {
      if (child.visible) total += child.stack.sliceCount;
    }
    return total;
  }

  /// Cross-sections a group draws with [step]: the stride applies to the
  /// parent only (a child is always drawn whole), as in the GPU group builder.
  static int _groupDrawnSliceCount(SpriteStackGroup group, int step) {
    var total = _drawnSliceCount(group.stack.sliceCount, step);
    for (final child in group.children) {
      if (child.visible) total += child.stack.sliceCount;
    }
    return total;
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
  ///
  /// The box is a pure function of the prop's collision inputs — stack,
  /// position, yaw, scale, spacing and collider — so the last body is cached on
  /// the object and reused while none of them changed. That is what keeps a
  /// frame with several queries (`move`, rays, line of sight) from redoing the
  /// yaw trigonometry and allocating a body per prop per query. The cache key
  /// holds the inputs themselves, never a hash, so editing any of those fields
  /// misses the cache on the next query: there is nothing to invalidate by
  /// hand and a body can never be stale.
  SpriteStackCollisionBody? collisionBodyOf(SpriteStackSceneObject object) {
    final collider = object.collider;
    if (collider == null) return null;
    final scale = object.scale;
    if (scale <= 0) return null;

    final key = (
      stack: object.stack,
      x: object.position.x,
      y: object.position.y,
      yaw: object.yaw,
      scale: scale,
      spacing: object.spacing,
      collider: collider,
    );
    if (object._collisionBodyKey == key) return object._collisionBody;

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
      if (bounds == null) {
        object
          .._collisionBodyKey = key
          .._collisionBody = null;
        return null;
      }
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

    final body = SpriteStackCollisionBody(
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
      layer: collider.layer,
    );
    object
      .._collisionBody = body
      .._collisionBodyKey = key;
    return body;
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
  /// cost nothing. Both the volume and the resolved body are cached per object
  /// (see [collisionBodyOf]), so repeated queries reuse the boxes of every prop
  /// that has not moved, turned or rescaled since the last one.
  ///
  /// Trigger bodies (see [SpriteStackCollider.trigger]) are left out unless
  /// [includeTriggers] is set, which is what keeps [move], [blocks] and the
  /// rays from stopping on a checkpoint. [collisionsAt] asks for them.
  ///
  /// [mask] keeps only the bodies whose [SpriteStackCollider.layer] shares a
  /// bit with it: `(mask & body.layer) != 0`. The default
  /// ([kSpriteStackAllCollisionLayers]) is every bit set, so a scene that does
  /// not use layers sees every body.
  List<SpriteStackCollisionBody> collisionBodies({
    SpriteStackSceneObject? ignore,
    Iterable<SpriteStackSceneObject> ignoreAll = const [],
    double stepHeight = 0,
    bool includeTriggers = false,
    int mask = kSpriteStackAllCollisionLayers,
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
      if ((mask & body.layer) == 0) continue;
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
  /// * [mask] keeps only the bodies whose layer shares a bit with it (see
  ///   [SpriteStackCollider.layer]).
  List<SpriteStackCollisionBody> collisionsAt(
    SpriteStackPoint position, {
    double radius = 0,
    SpriteStackSceneObject? ignore,
    double stepHeight = 0,
    int mask = kSpriteStackAllCollisionLayers,
  }) {
    final point = Offset(position.x, position.y);
    final hits = <SpriteStackCollisionBody>[];
    for (final body in collisionBodies(
      ignore: ignore,
      stepHeight: stepHeight,
      includeTriggers: true,
      mask: mask,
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

  /// Whether a circle — or a capsule, with [capsuleAxis] — at [position]
  /// overlaps a blocking prop.
  ///
  /// A cheap query for "can I stand here?"; [move] uses the same bodies and the
  /// same capsule.
  bool blocks(
    SpriteStackPoint position, {
    double radius = 0,
    Offset capsuleAxis = Offset.zero,
    SpriteStackSceneObject? ignore,
    double stepHeight = 0,
    int mask = kSpriteStackAllCollisionLayers,
  }) {
    final point = Offset(position.x, position.y);
    final half = capsuleAxis / 2;
    final capsule = capsuleAxis.distance > 1e-9;
    for (final body in collisionBodies(
      ignore: ignore,
      stepHeight: stepHeight,
      mask: mask,
    )) {
      if (capsule) {
        if (body.resolveCapsule(point - half, point + half, radius) != null) {
          return true;
        }
      } else if (body.overlaps(point, radius)) {
        return true;
      }
    }
    return false;
  }

  /// Moves a circle — or a capsule, with [capsuleAxis] — from [position] by
  /// [delta], sliding along blocking props.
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
  /// * [capsuleAxis] turns the circle into a **capsule**: the centre line runs
  ///   from `position - capsuleAxis / 2` to `position + capsuleAxis / 2`, with
  ///   [radius] rounding both ends. That is how a long body (a car, a desk, a
  ///   boss) collides with its real length instead of a circle that only
  ///   matches its middle: `forward * (length - 2 * radius)` makes the capsule
  ///   exactly `length` long and `2 * radius` wide along `forward`. The axis
  ///   is in world units and the caller keeps it pointing where the body
  ///   faces; `Offset.zero` (the default) is the plain circle.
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
  ///   where it ended up, including how far into the soft band it travelled. A
  ///   capsule is bounded by its bounding circle, `radius + capsuleAxis / 2`,
  ///   so its ends cannot poke out whichever way it faces.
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
  ///
  /// ```dart
  /// // A car: 72 long, 30 wide, so radius 15 and a 42-unit capsule axis.
  /// final moved = scene.move(
  ///   car.position,
  ///   delta: forward * speed * dt,
  ///   radius: 15,
  ///   capsuleAxis: forward * 42,
  ///   ignore: car,
  /// );
  /// ```
  SpriteStackMoveResult move(
    SpriteStackPoint position, {
    required Offset delta,
    double radius = 0,
    Offset capsuleAxis = Offset.zero,
    SpriteStackSceneObject? ignore,
    double stepHeight = 0,
    int maxSubsteps = 32,
    SpriteStackWorldBounds? bounds,
    int mask = kSpriteStackAllCollisionLayers,
  }) {
    final start = Offset(position.x, position.y);
    final end = start + delta;
    final bodies = collisionBodies(
      ignore: ignore,
      stepHeight: stepHeight,
      mask: mask,
    );

    // The capsule's cap centres sit `capsuleAxis / 2` either side of the point
    // being moved; with a zero axis every branch below is the circle path.
    final halfAxis = capsuleAxis / 2;
    final isCapsule = capsuleAxis.distance > 1e-9;
    final boundsRadius = isCapsule ? radius + halfAxis.distance : radius;
    final reach = radius + (isCapsule ? halfAxis.distance : 0.0);

    SpriteStackWorldBoundsResult? boundsResult;
    var boundsStopped = false;
    Offset settleInBounds(Offset point) {
      if (bounds == null) return point;
      final result = bounds.constrain(point, radius: boundsRadius);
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
    // the character's reach — radius, or the capsule's bounding radius) can be
    // touched, so open-space movement skips the substep loop entirely.
    final swept = Rect.fromLTRB(
      math.min(start.dx, end.dx) - reach,
      math.min(start.dy, end.dy) - reach,
      math.max(start.dx, end.dx) + reach,
      math.max(start.dy, end.dy) + reach,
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
      // Settle corners where one body pushes the body into another; more
      // passes than this tend to fight between two overlapping props.
      for (var pass = 0; pass < 4; pass++) {
        var pushed = false;
        for (final body in bodies) {
          if (isCapsule) {
            final shift =
                body.resolveCapsule(next - halfAxis, next + halfAxis, radius);
            if (shift == null) continue;
            next += shift;
            if (!hits.contains(body)) hits.add(body);
            pushed = true;
          } else {
            final resolved = body.resolve(next, radius);
            if (resolved == null) continue;
            next = resolved;
            if (!hits.contains(body)) hits.add(body);
            pushed = true;
          }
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
      boundsResult = bounds.constrain(current, radius: boundsRadius);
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
  ///   current frame into [SpriteStackSceneObject.frame] and, when the player
  ///   changed stacks, its stack into [SpriteStackSceneObject.stack].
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
    particles?.update(dt);
    for (final object in objects) {
      object.time += dt;
      final animation = object.animation;
      if (animation != null) {
        animation.update(dt);
        final stack = animation.stack;
        // A group owns its parent stack, so a grouped prop keeps `stack` and
        // only follows the player's frame.
        if (object.group == null && !identical(object.stack, stack)) {
          object.stack = stack;
        }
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
    var drawn = 0;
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
      final group = object.group;
      if (group == null) {
        final count = object.stack.sliceCount;
        slicesTotal += count;
        slicesDrawn += _drawnSliceCount(count, step);
      } else {
        slicesTotal += _groupSliceCount(group);
        slicesDrawn += _groupDrawnSliceCount(group, step);
      }
      drawables.add(_Drawable(index, object, projection, step));
      drawn++;
      // A ground shadow is its own depth-sort entry: sorted at the ground point
      // so a nearer prop still covers it, however high the body flies.
      if (_castsGroundShadow(object) && _wantsShadow(object, projection)) {
        final shadow = projectGroundShadow(object, size);
        if (shadow != null) {
          drawables.add(
            _Drawable(index, object, shadow, step, groundShadow: true),
          );
        }
      }
    }
    drawables.sort((a, b) {
      final byDepth = b.projection.depth.compareTo(a.projection.depth);
      if (byDepth != 0) return byDepth;
      if (a.index != b.index) return a.index.compareTo(b.index);
      // Same prop: the ground shadow is the farther of the two.
      if (a.groundShadow != b.groundShadow) return a.groundShadow ? -1 : 1;
      return 0;
    });
    sortSpriteStackDepth(
      drawables,
      eye: camera.eye,
      objectOf: (entry) => entry.object,
      projectionOf: (entry) => entry.projection,
      groundShadowOf: (entry) => entry.groundShadow,
    );

    // Particles join the same depth order as the props: the scene asks the
    // system to project and sort once, then flushes the ones behind each prop
    // just before it.
    final particles = this.particles;
    particles?.beginFrame(camera, zoom, size);

    final cutout = this.cutout;
    final window = cutout?.resolve(this, size);
    final layerPaint = Paint();
    var cutouts = 0;

    final outlineFloor = outlineMinimumPixels;
    for (final item in drawables) {
      final object = item.object;
      final projection = item.projection;
      particles?.paintFarTo(canvas, projection.depth);
      if (item.groundShadow) {
        _paintGroundShadow(canvas, object, projection);
        continue;
      }
      final projectedWidth = projection.bounds.width;
      final projectedHeight = projection.bounds.height;
      // Detail tiers: ink and shadow are each a full sweep of the rasterizer's
      // buffer, and below a few pixels they read as a blot rather than detail.
      final outline = drawOutlines &&
          object.outline &&
          !(outlineFloor > 0 &&
              projectedWidth < outlineFloor &&
              projectedHeight < outlineFloor);
      // A prop whose shadow stays on the ground draws it as its own entry,
      // so the body goes out without one.
      final shadow =
          !_castsGroundShadow(object) && _wantsShadow(object, projection)
              ? object.shadow
              : SpriteStackShadowMode.none;
      // The subject sits exactly at the window depth, so it is excluded by
      // identity rather than by a strict depth test. That also lets a fixed
      // centre aim at a point *inside* the prop it has to clear.
      final cut = window != null &&
          !identical(object, cutout!.subject) &&
          projection.depth <= window.depth + 1e-3 &&
          window.touches(projection.bounds);
      if (cut) {
        cutouts++;
        layerPaint.color = cutout.mode == SpriteStackCutoutMode.fade
            ? Color.fromRGBO(0, 0, 0, cutout.fadeOpacity)
            : const Color(0xFF000000);
        canvas.saveLayer(projection.bounds.inflate(4), layerPaint);
      }
      final group = object.group;
      if (group == null) {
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
          shadowOffset: object.shadowOffset ?? shadowOffset,
          roll: object.roll,
          rollPivot: object.rollPivot,
          sliceStep: item.step,
          anchor: SpriteStackAnchor.footprintCentre,
        );
      } else {
        group.render(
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
          shadowOffset: object.shadowOffset ?? shadowOffset,
          roll: object.roll,
          rollPivot: object.rollPivot,
          sliceStep: item.step,
          anchor: SpriteStackAnchor.footprintCentre,
        );
      }
      if (cut) {
        if (cutout.mode == SpriteStackCutoutMode.hole) {
          _punchCutout(canvas, cutout, window);
        }
        canvas.restore();
      }
    }

    final particleCount =
        particles?.paintFarTo(canvas, double.negativeInfinity) ?? 0;

    stats = SpriteStackSceneStats(
      drawn: drawn,
      culled: culled,
      behindCamera: behindCamera,
      tooSmall: tooSmall,
      cutouts: cutouts,
      slicesDrawn: slicesDrawn,
      slicesTotal: slicesTotal,
      particles: particleCount,
    );
  }

  /// Whether [object]'s shadow stays on the ground instead of travelling with
  /// its body.
  static bool _castsGroundShadow(SpriteStackSceneObject object) =>
      object.shadowAnchor == SpriteStackShadowAnchor.ground &&
      object.position.z != 0;

  /// Whether [object] gets a ground shadow at this size: the scene switch, the
  /// prop switch and the `shadowMinimumPixels` tier.
  bool _wantsShadow(
    SpriteStackSceneObject object,
    SpriteStackSceneProjection projection,
  ) {
    if (!drawShadows || object.shadow == SpriteStackShadowMode.none) {
      return false;
    }
    final floor = shadowMinimumPixels;
    if (floor <= 0) return true;
    return !(projection.bounds.width < floor &&
        projection.bounds.height < floor);
  }

  /// Draws only the ground shadow of [object] at [projection] (the ground
  /// point, with `shadowHeightSpread` already folded into the scale).
  void _paintGroundShadow(
    Canvas canvas,
    SpriteStackSceneObject object,
    SpriteStackSceneProjection projection,
  ) {
    final color = object.shadowColor;
    final alphaFactor = _shadowHeightAlpha(object);
    final shadowColor = alphaFactor >= 1
        ? color
        : color.withValues(alpha: (color.a * alphaFactor).clamp(0.0, 1.0));
    final offset = object.shadowOffset ?? shadowOffset;
    final group = object.group;
    if (group == null) {
      object.stack.render(
        canvas,
        position: projection.position,
        yaw: projection.yaw,
        pitch: projection.pitch,
        scale: projection.scale,
        spacing: object.spacing,
        frame: object.frame,
        time: object.time,
        outline: false,
        shadow: SpriteStackShadowMode.only,
        pixelSnap: object.pixelSnap,
        shadowColor: shadowColor,
        shadowOffset: offset,
        anchor: SpriteStackAnchor.footprintCentre,
      );
    } else {
      group.render(
        canvas,
        position: projection.position,
        yaw: projection.yaw,
        pitch: projection.pitch,
        scale: projection.scale,
        spacing: object.spacing,
        frame: object.frame,
        time: object.time,
        outline: false,
        shadow: SpriteStackShadowMode.only,
        pixelSnap: object.pixelSnap,
        shadowColor: shadowColor,
        shadowOffset: offset,
        anchor: SpriteStackAnchor.footprintCentre,
      );
    }
  }

  /// Clears [window] out of everything currently on [canvas].
  ///
  /// Runs between [Canvas.saveLayer] and [Canvas.restore], so it only removes
  /// pixels of the prop that was just drawn: `dstOut` multiplies the layer's
  /// alpha by `1 - source alpha`, which is why the mask is white in the middle
  /// and transparent at the rim.
  void _punchCutout(
    Canvas canvas,
    SpriteStackSceneCutout cutout,
    SpriteStackCutoutWindow window,
  ) {
    final paint = Paint()..blendMode = BlendMode.dstOut;
    if (cutout.style == SpriteStackCutoutStyle.pixel) {
      _punchPixelCutout(canvas, cutout, window, paint);
      return;
    }
    final feather = cutout.feather;
    if (feather <= 0) {
      canvas.drawCircle(window.center, window.radius, paint);
      return;
    }
    final inner = math.max(0.001, 1 - feather);
    paint.shader = Gradient.radial(
      window.center,
      window.radius,
      const [
        Color(0xFFFFFFFF),
        Color(0xFFFFFFFF),
        Color(0x00FFFFFF),
      ],
      [0.0, inner, 1.0],
    );
    canvas.drawCircle(window.center, window.radius, paint);
  }

  /// [SpriteStackCutoutStyle.pixel]: the same radial ramp, quantised on a grid
  /// of [SpriteStackSceneCutout.pixelSize] device-pixel cells with the 4×4
  /// Bayer matrix `SliceCut` uses, so every cell is either cut or kept.
  void _punchPixelCutout(
    Canvas canvas,
    SpriteStackSceneCutout cutout,
    SpriteStackCutoutWindow window,
    Paint paint,
  ) {
    // A dither cell has to land on the screen's pixel grid to stay crisp.
    final cell = math.max(1.0, cutout.pixelSize.roundToDouble());
    // Snap the centre to a cell centre. The cells the hole exposes are then
    // anchored to the screen and do not change while the subject walks inside
    // one cell — the pattern stays put on the prop instead of swimming.
    final cellsX = (window.center.dx / cell).round();
    final cellsY = (window.center.dy / cell).round();
    final mask = _cutoutPixelMask(
      radiusCells: window.radius / cell,
      feather: cutout.feather,
      cell: cell,
      phaseX: cellsX & 3,
      phaseY: cellsY & 3,
    );
    paint.isAntiAlias = false;
    canvas.save();
    canvas.translate(cellsX * cell, cellsY * cell);
    canvas.drawPath(mask, paint);
    canvas.restore();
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
      shadowOffset.dx,
      shadowOffset.dy,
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

    final cutout = this.cutout;
    if (cutout == null) {
      hash = Object.hash(hash, 0);
    } else {
      hash = Object.hash(
        hash,
        1,
        cutout.enabled,
        cutout.radius,
        cutout.feather,
        cutout.mode.index,
        cutout.fadeOpacity,
        cutout.style.index,
        cutout.pixelSize,
        cutout.screenOffset,
        cutout.subjectHeight,
        cutout.subject?.position.x,
        cutout.subject?.position.y,
        cutout.subject?.position.z,
        cutout.center?.x,
        cutout.center?.y,
        cutout.center?.z,
      );
    }

    final particles = this.particles;
    hash = particles == null
        ? Object.hash(hash, 0)
        : Object.hash(hash, 1, particles.revision);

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
        object.scale,
        object.spacing,
        object.frame,
        object.outline,
        // Folded: the hash call is already at its argument limit.
        Object.hash(
          object.shadow,
          object.shadowAnchor.index,
          object.shadowHeightSpread,
        ),
        object.pixelSnap,
        object.outlineColor,
        object.shadowColor,
        object.shadowOffset?.dx,
        object.shadowOffset?.dy,
        object.roll,
        object.rollPivot,
        object.sliceStep,
      );
      final group = object.group;
      if (group == null) {
        hash = Object.hash(hash, 0);
      } else {
        // Children are mutable and can be added or removed at runtime, so the
        // whole group has to be read, not just the parent stack.
        hash = Object.hash(hash, 1, identityHashCode(group));
        for (final child in group.children) {
          hash = Object.hash(
            hash,
            identityHashCode(child.stack),
            child.socket,
            child.visible,
            child.offset.dx,
            child.offset.dy,
            child.elevation,
            child.yaw,
            child.scale,
            child.frame,
          );
        }
      }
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
    if (ground == null || ground.extent <= 0) {
      _disposeGroundShader();
      return;
    }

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
        _disposeGroundShader();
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
    } else {
      _disposeGroundShader();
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

    // Flat colour under the texture: the clipped quad is exact and cheap.
    final fill = ground.fill;
    if (fill != null) {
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
        canvas.drawPath(path, Paint()..color = fill);
      }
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
    final halfWidth = size.width / 2;
    final halfHeight = size.height / 2;
    final cols = (size.width / cell).ceil();
    final rows = (size.height / cell).ceil();
    if (cols <= 0 || rows <= 0) return;

    // Ray-cast each grid vertex once instead of four times per shared corner.
    final gridCols = cols + 1;
    final gridRows = rows + 1;
    final gridCount = gridCols * gridRows;
    if (_perspGridTexels.length < gridCount * 2) {
      _perspGridTexels = Float32List(gridCount * 2);
      _perspGridValid = Uint8List(gridCount);
    }
    final gridTexels = _perspGridTexels;
    final gridValid = _perspGridValid;
    final texOffX = texture.offset.dx;
    final texOffY = texture.offset.dy;

    for (var r = 0; r <= rows; r++) {
      final sy = math.min(r * cell, size.height);
      final alongUp = (halfHeight - sy) / focal;
      final baseDx = forward.x + axisUp.x * alongUp;
      final baseDy = forward.y + axisUp.y * alongUp;
      final baseDz = forward.z + axisUp.z * alongUp;
      final rowBase = r * gridCols;
      for (var c = 0; c <= cols; c++) {
        final sx = math.min(c * cell, size.width);
        final alongRight = (sx - halfWidth) / focal;
        final dz = baseDz + axisRight.z * alongRight;
        final vIdx = rowBase + c;
        if (dz.abs() < 1e-9) {
          gridValid[vIdx] = 0;
          continue;
        }
        final distance = -eye.z / dz;
        if (distance <= 0) {
          gridValid[vIdx] = 0;
          continue;
        }
        final wx = eye.x + (baseDx + axisRight.x * alongRight) * distance;
        final wy = eye.y + (baseDy + axisRight.y * alongRight) * distance;
        gridValid[vIdx] = 1;
        gridTexels[vIdx * 2] = (wx - texOffX) * kx;
        gridTexels[vIdx * 2 + 1] = (wy - texOffY) * ky;
      }
    }

    final maxQuads = math.min(16383, cols * rows);
    final buffers = _acquireGroundBuffers();
    try {
      buffers.ensureVertexCapacity(maxQuads * 4, maxQuads * 6);
      final pos = buffers.positions;
      final tex = buffers.texels;
      final idxs = buffers.indices;

      final tileMode = texture.repeat ? TileMode.repeated : TileMode.decal;
      if (_groundShader == null ||
          !identical(_groundShaderImage, image) ||
          _groundShaderRepeat != texture.repeat ||
          _groundShaderQuality != texture.filterQuality) {
        final nextShader = ImageShader(
          image,
          tileMode,
          tileMode,
          _identityMatrix,
          filterQuality: texture.filterQuality,
        );
        _groundShader?.dispose();
        _groundShader = nextShader;
        _groundShaderImage = image;
        _groundShaderRepeat = texture.repeat;
        _groundShaderQuality = texture.filterQuality;
        _groundShaderPaint.shader = nextShader;
      }

      var quadCount = 0;
      void flush() {
        if (quadCount == 0) return;
        final vertices = Vertices.raw(
          VertexMode.triangles,
          Float32List.sublistView(pos, 0, quadCount * 8),
          textureCoordinates: Float32List.sublistView(tex, 0, quadCount * 8),
          indices: Uint16List.sublistView(idxs, 0, quadCount * 6),
        );
        canvas.drawVertices(vertices, BlendMode.srcOver, _groundShaderPaint);
        vertices.dispose();
        quadCount = 0;
      }

      for (var r = 0; r < rows; r++) {
        final y0 = r * cell;
        final y1 = math.min(y0 + cell, size.height);
        final row0 = r * gridCols;
        final row1 = row0 + gridCols;
        for (var c = 0; c < cols; c++) {
          final i00 = row0 + c;
          final i10 = i00 + 1;
          final i01 = row1 + c;
          final i11 = i01 + 1;
          if (gridValid[i00] == 0 ||
              gridValid[i10] == 0 ||
              gridValid[i11] == 0 ||
              gridValid[i01] == 0) {
            continue;
          }
          final x0 = c * cell;
          final x1 = math.min(x0 + cell, size.width);

          final p = quadCount * 8;
          pos[p] = x0;
          pos[p + 1] = y0;
          pos[p + 2] = x1;
          pos[p + 3] = y0;
          pos[p + 4] = x1;
          pos[p + 5] = y1;
          pos[p + 6] = x0;
          pos[p + 7] = y1;

          tex[p] = gridTexels[i00 * 2];
          tex[p + 1] = gridTexels[i00 * 2 + 1];
          tex[p + 2] = gridTexels[i10 * 2];
          tex[p + 3] = gridTexels[i10 * 2 + 1];
          tex[p + 4] = gridTexels[i11 * 2];
          tex[p + 5] = gridTexels[i11 * 2 + 1];
          tex[p + 6] = gridTexels[i01 * 2];
          tex[p + 7] = gridTexels[i01 * 2 + 1];

          final vBase = quadCount * 4;
          final idx = quadCount * 6;
          idxs[idx] = vBase;
          idxs[idx + 1] = vBase + 1;
          idxs[idx + 2] = vBase + 2;
          idxs[idx + 3] = vBase;
          idxs[idx + 4] = vBase + 2;
          idxs[idx + 5] = vBase + 3;

          quadCount++;
          if (quadCount == 16383) flush();
        }
      }
      flush();
    } finally {
      buffers.inUse = false;
    }
  }

  static final Paint _groundVertexPaint = Paint()
    ..color = const Color(0xFFFFFFFF)
    ..isAntiAlias = false;

  final Paint _groundShaderPaint = Paint();
  ImageShader? _groundShader;
  Image? _groundShaderImage;
  bool? _groundShaderRepeat;
  FilterQuality? _groundShaderQuality;

  void _disposeGroundShader() {
    _groundShader?.dispose();
    _groundShader = null;
    _groundShaderImage = null;
    _groundShaderRepeat = null;
    _groundShaderQuality = null;
    _groundShaderPaint.shader = null;
  }

  Float32List _perspGridTexels = Float32List(0);
  Uint8List _perspGridValid = Uint8List(0);

  final _GroundBatchBuffers _groundBuffers = _GroundBatchBuffers();

  _GroundBatchBuffers _acquireGroundBuffers() {
    if (!_groundBuffers.inUse) {
      _groundBuffers.inUse = true;
      return _groundBuffers;
    }
    return _GroundBatchBuffers()..inUse = true;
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
    if (count <= 0) return;
    final farX = originX + ground.extent * 2;
    final farY = originY + ground.extent * 2;

    final eye = basis.eye;
    final forward = basis.forward;
    final right = basis.right;
    final up = basis.up;
    final focal = zoom * camera.distance;
    final near = camera.near;
    final halfWidth = size.width / 2;
    final halfHeight = size.height / 2;
    final maxScreenX = size.width + 1;
    final maxScreenY = size.height + 1;
    final screenClipRect = Rect.fromLTRB(-1, -1, maxScreenX, maxScreenY);
    final rz = -eye.z;
    final rzFwd = rz * forward.z;
    final rzRight = rz * right.z;
    final rzUp = rz * up.z;

    final buffers = _acquireGroundBuffers();
    try {
      final rowFloats = (count + 1) * 3;
      buffers.ensureRowCapacity(rowFloats);
      var prevRow = buffers.rowA;
      var currRow = buffers.rowB;

      void projectRow(double wy, Float64List row) {
        final ry = wy - eye.y;
        final baseDepth = ry * forward.y + rzFwd;
        final baseRight = ry * right.y + rzRight;
        final baseUp = ry * up.y + rzUp;
        for (var ix = 0; ix <= count; ix++) {
          final wx = ix == count ? farX : originX + ix * cellSize;
          final rx = wx - eye.x;
          final depth = rx * forward.x + baseDepth;
          final at = ix * 3;
          row[at] = depth;
          if (depth >= near) {
            final s = focal / depth;
            row[at + 1] = halfWidth + (rx * right.x + baseRight) * s;
            row[at + 2] = halfHeight - (rx * up.x + baseUp) * s;
          }
        }
      }

      buffers.ensureVertexCapacity(4096, 6144);
      var vertexCount = 0;
      var indexCount = 0;

      void flush() {
        if (indexCount == 0) return;
        final vertices = Vertices.raw(
          VertexMode.triangles,
          Float32List.sublistView(buffers.positions, 0, vertexCount * 2),
          colors: Int32List.sublistView(buffers.colors, 0, vertexCount),
          indices: Uint16List.sublistView(buffers.indices, 0, indexCount),
        );
        canvas.drawVertices(vertices, BlendMode.modulate, _groundVertexPaint);
        vertices.dispose();
        vertexCount = 0;
        indexCount = 0;
      }

      void emitPolygon(List<Offset> poly, int argb) {
        final n = poly.length;
        if (n < 3) return;
        final addedIndices = (n - 2) * 3;
        if (vertexCount + n > 65535) flush();
        buffers.ensureVertexCapacity(
          vertexCount + n,
          indexCount + addedIndices,
          usedVertices: vertexCount,
          usedIndices: indexCount,
        );
        final pos = buffers.positions;
        final cols = buffers.colors;
        final idxs = buffers.indices;
        final base = vertexCount;
        for (var i = 0; i < n; i++) {
          final pt = poly[i];
          final p = (base + i) * 2;
          pos[p] = pt.dx;
          pos[p + 1] = pt.dy;
          cols[base + i] = argb;
        }
        for (var i = 1; i < n - 1; i++) {
          idxs[indexCount++] = base;
          idxs[indexCount++] = base + i;
          idxs[indexCount++] = base + i + 1;
        }
        vertexCount += n;
      }

      final checker = ground.checker;
      final checkerLen = checker.length;
      final colorAt = ground.colorAt;
      final texture = ground.texture;
      final fill = ground.fill;
      final fadeColor = ground.fadeColor;
      final fadeDistance = ground.fadeDistance;

      projectRow(originY, prevRow);

      for (var iy = 0; iy < count; iy++) {
        final y0 = originY + iy * cellSize;
        final y1 = math.min(y0 + cellSize, farY);
        projectRow(y1, currRow);

        for (var ix = 0; ix < count; ix++) {
          final a0 = ix * 3;
          final a1 = a0 + 3;
          final d00 = prevRow[a0];
          final d10 = prevRow[a1];
          final d01 = currRow[a0];
          final d11 = currRow[a1];

          // All four corners behind the near plane: cell is invisible.
          if (d00 < near && d10 < near && d01 < near && d11 < near) continue;

          final allInFront =
              d00 >= near && d10 >= near && d01 >= near && d11 >= near;
          if (allInFront) {
            final sx00 = prevRow[a0 + 1];
            final sy00 = prevRow[a0 + 2];
            final sx10 = prevRow[a1 + 1];
            final sy10 = prevRow[a1 + 2];
            final sx01 = currRow[a0 + 1];
            final sy01 = currRow[a0 + 2];
            final sx11 = currRow[a1 + 1];
            final sy11 = currRow[a1 + 2];

            // Screen-space AABB reject.
            if ((sx00 < -1 && sx10 < -1 && sx01 < -1 && sx11 < -1) ||
                (sx00 > maxScreenX &&
                    sx10 > maxScreenX &&
                    sx01 > maxScreenX &&
                    sx11 > maxScreenX) ||
                (sy00 < -1 && sy10 < -1 && sy01 < -1 && sy11 < -1) ||
                (sy00 > maxScreenY &&
                    sy10 > maxScreenY &&
                    sy01 > maxScreenY &&
                    sy11 > maxScreenY)) {
              continue;
            }

            final x0 = originX + ix * cellSize;
            final x1 = math.min(x0 + cellSize, farX);
            final centerX = (x0 + x1) * 0.5;
            final centerY = (y0 + y1) * 0.5;

            var color = colorAt?.call(centerX, centerY);
            color ??= texture?.colorAt(centerX, centerY);
            color ??= checkerLen > 0
                ? checker[(ix + cellX + iy + cellY) % checkerLen]
                : fill;
            if (color == null) continue;

            if (fadeColor != null && fadeDistance > 0) {
              final depth = (d00 + d10 + d01 + d11) * 0.25;
              final t = (depth / fadeDistance).clamp(0.0, 1.0).toDouble();
              if (t > 0) color = Color.lerp(color, fadeColor, t)!;
            }
            final argb = color.toARGB32();

            // Fast path: all four corners inside the screen clip rect.
            if (sx00 >= -1 &&
                sx00 <= maxScreenX &&
                sy00 >= -1 &&
                sy00 <= maxScreenY &&
                sx10 >= -1 &&
                sx10 <= maxScreenX &&
                sy10 >= -1 &&
                sy10 <= maxScreenY &&
                sx11 >= -1 &&
                sx11 <= maxScreenX &&
                sy11 >= -1 &&
                sy11 <= maxScreenY &&
                sx01 >= -1 &&
                sx01 <= maxScreenX &&
                sy01 >= -1 &&
                sy01 <= maxScreenY) {
              if (vertexCount + 4 > 65535) flush();
              buffers.ensureVertexCapacity(
                vertexCount + 4,
                indexCount + 6,
                usedVertices: vertexCount,
                usedIndices: indexCount,
              );
              final pos = buffers.positions;
              final cols = buffers.colors;
              final idxs = buffers.indices;
              final base = vertexCount;
              final p = base * 2;
              pos[p] = sx00;
              pos[p + 1] = sy00;
              pos[p + 2] = sx10;
              pos[p + 3] = sy10;
              pos[p + 4] = sx11;
              pos[p + 5] = sy11;
              pos[p + 6] = sx01;
              pos[p + 7] = sy01;
              cols[base] = argb;
              cols[base + 1] = argb;
              cols[base + 2] = argb;
              cols[base + 3] = argb;
              idxs[indexCount++] = base;
              idxs[indexCount++] = base + 1;
              idxs[indexCount++] = base + 2;
              idxs[indexCount++] = base;
              idxs[indexCount++] = base + 2;
              idxs[indexCount++] = base + 3;
              vertexCount += 4;
            } else {
              final visible = clipGroundPolygonToRect(
                <Offset>[
                  Offset(sx00, sy00),
                  Offset(sx10, sy10),
                  Offset(sx11, sy11),
                  Offset(sx01, sy01),
                ],
                screenClipRect,
              );
              emitPolygon(visible, argb);
            }
            continue;
          }

          // Straddles the near plane: clip in 3D, project, clip to screen rect.
          final x0 = originX + ix * cellSize;
          final x1 = math.min(x0 + cellSize, farX);
          final centerX = (x0 + x1) * 0.5;
          final centerY = (y0 + y1) * 0.5;

          var color = colorAt?.call(centerX, centerY);
          color ??= texture?.colorAt(centerX, centerY);
          color ??= checkerLen > 0
              ? checker[(ix + cellX + iy + cellY) % checkerLen]
              : fill;
          if (color == null) continue;

          if (fadeColor != null && fadeDistance > 0) {
            final depth = (d00 + d10 + d01 + d11) * 0.25;
            final t = (depth / fadeDistance).clamp(0.0, 1.0).toDouble();
            if (t > 0) color = Color.lerp(color, fadeColor, t)!;
          }

          final clipped = _clipGroundPolygon(
            <SpriteStackPoint>[
              SpriteStackPoint(x0, y0, 0),
              SpriteStackPoint(x1, y0, 0),
              SpriteStackPoint(x1, y1, 0),
              SpriteStackPoint(x0, y1, 0),
            ],
            basis,
          );
          if (clipped.length < 3) continue;
          final projected = <Offset>[
            for (final point in clipped) _toScreen(point, size, basis),
          ];
          final visible = clipGroundPolygonToRect(projected, screenClipRect);
          emitPolygon(visible, color.toARGB32());
        }

        final tmp = prevRow;
        prevRow = currRow;
        currRow = tmp;
      }

      flush();
    } finally {
      buffers.inUse = false;
    }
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
  const _Drawable(
    this.index,
    this.object,
    this.projection,
    this.step, {
    this.groundShadow = false,
  });

  final int index;
  final SpriteStackSceneObject object;
  final SpriteStackSceneProjection projection;
  final int step;

  /// The extra entry a `shadowAnchor: ground` prop adds for its shadow: drawn
  /// on its own, sorted at the ground point, with no slices.
  final bool groundShadow;
}

/// Reusable typed buffers for ground cell and perspective mesh batching,
/// guarded against re-entrant `paint` calls.
class _GroundBatchBuffers {
  Float64List rowA = Float64List(0);
  Float64List rowB = Float64List(0);
  Float32List positions = Float32List(0);
  Float32List texels = Float32List(0);
  Int32List colors = Int32List(0);
  Uint16List indices = Uint16List(0);
  bool inUse = false;

  void ensureRowCapacity(int floats) {
    if (rowA.length < floats) {
      rowA = Float64List(floats);
      rowB = Float64List(floats);
    }
  }

  void ensureVertexCapacity(
    int vertexCap,
    int indexCap, {
    int usedVertices = 0,
    int usedIndices = 0,
  }) {
    final currentVerts = colors.length;
    final targetVerts = math.min(65535, vertexCap);
    if (currentVerts < targetVerts) {
      var next = currentVerts == 0 ? 4096 : currentVerts;
      while (next < targetVerts) {
        next = math.min(65535, next * 2);
      }
      final nextPositions = Float32List(next * 2);
      final nextTexels = Float32List(next * 2);
      final nextColors = Int32List(next);
      if (usedVertices > 0) {
        nextPositions.setRange(0, usedVertices * 2, positions);
        nextTexels.setRange(0, usedVertices * 2, texels);
        nextColors.setRange(0, usedVertices, colors);
      }
      positions = nextPositions;
      texels = nextTexels;
      colors = nextColors;
    }
    final currentIndices = indices.length;
    if (currentIndices < indexCap) {
      var next = currentIndices == 0 ? 6144 : currentIndices;
      while (next < indexCap) {
        next *= 2;
      }
      final nextIndices = Uint16List(next);
      if (usedIndices > 0) {
        nextIndices.setRange(0, usedIndices, indices);
      }
      indices = nextIndices;
    }
  }
}

/// Dither masks for [SpriteStackCutoutStyle.pixel], keyed by the inputs that
/// shape them. The path is built in cells relative to the window centre, so
/// moving the subject only changes the translation (and, at most, the 4×4
/// Bayer phase) instead of rebuilding the mask.
final Map<String, Path> _cutoutPixelMasks = <String, Path>{};

/// Masks kept before the table is cleared; a slider drag mints a path per
/// frame, and keeping the last handful covers the common radii.
const int _kCutoutPixelMaskCacheLimit = 32;

/// Cached mask of the dithered hole, in *cells* relative to the window centre
/// (cell `i` covers `(i ± 0.5) * cell`).
///
/// The radial ramp is the one the soft gradient uses — `feather` of the radius
/// thins from fully cut to fully kept — but each cell is decided whole by
/// [bayerAllows], so no blended alpha is ever written. Cells are merged
/// horizontally into one rectangle per run, keeping the path small enough to
/// draw in a single `drawPath`.
Path _cutoutPixelMask({
  required double radiusCells,
  required double feather,
  required double cell,
  required int phaseX,
  required int phaseY,
}) {
  // Quantised so a dragged radius does not mint a path per frame; a step is a
  // sixteenth of a cell, far below what changes a cell's threshold.
  final quantisedRadius = (radiusCells * 16).round();
  final quantisedFeather = (feather * 64).round();
  final key = '$cell:$quantisedRadius:$quantisedFeather:$phaseX:$phaseY';
  final cached = _cutoutPixelMasks[key];
  if (cached != null) return cached;

  final radius = math.max(0.0625, quantisedRadius / 16);
  final edge = (quantisedFeather / 64).clamp(0.0, 1.0).toDouble();
  final limit = radius.ceil() + 1;
  final path = Path();

  for (var j = -limit; j <= limit; j++) {
    var runStart = 0;
    var inRun = false;
    for (var i = -limit; i <= limit + 1; i++) {
      var cut = false;
      if (i <= limit) {
        final dx = i.toDouble();
        final dy = j.toDouble();
        final t = math.sqrt(dx * dx + dy * dy) / radius;
        if (t < 1) {
          final coverage = edge <= 0 ? 1.0 : math.min(1.0, (1 - t) / edge);
          cut = bayerAllows(i + phaseX, j + phaseY, coverage);
        }
      }
      if (cut && !inRun) {
        runStart = i;
        inRun = true;
      } else if (!cut && inRun) {
        path.addRect(
          Rect.fromLTRB(
            (runStart - 0.5) * cell,
            (j - 0.5) * cell,
            (i - 0.5) * cell,
            (j + 0.5) * cell,
          ),
        );
        inRun = false;
      }
    }
  }

  if (_cutoutPixelMasks.length >= _kCutoutPixelMaskCacheLimit) {
    _cutoutPixelMasks.clear();
  }
  _cutoutPixelMasks[key] = path;
  return path;
}

/// Orders an already depth-sorted list from back to front using the props'
/// world-space bounds where those bounds establish an unambiguous order.
///
/// A long wall's centre can be behind a small prop even when its visible end
/// is in front of it. Centre depth alone cannot order that pair correctly.
/// This adds ordering constraints for overlapping screen bounds and separated
/// world-space boxes. Ambiguous/intersecting boxes retain the caller's depth
/// order where possible. Cycles are broken deterministically in that order.
///
/// Groups, billboards and rolled props retain the centre-depth fallback until
/// their world-space bounds can be established. This is a painter ordering
/// improvement; intersecting geometry still requires per-pixel depth.
void sortSpriteStackDepth<T>(
  List<T> entries, {
  required SpriteStackPoint eye,
  required SpriteStackSceneObject Function(T) objectOf,
  required SpriteStackSceneProjection Function(T) projectionOf,
  required bool Function(T) groundShadowOf,
}) {
  final n = entries.length;
  if (n < 2) return;
  final projections = [for (final entry in entries) projectionOf(entry)];
  final objects = [for (final entry in entries) objectOf(entry)];
  final shadows = [for (final entry in entries) groundShadowOf(entry)];
  final boxes = [
    for (var i = 0; i < n; i++) _DepthBox.forObject(objects[i], shadows[i]),
  ];
  final byLeft = List<int>.generate(n, (i) => i)
    ..sort((a, b) =>
        projections[a].bounds.left.compareTo(projections[b].bounds.left));
  final next = List<List<int>?>.filled(n, null);
  final incoming = Int32List(n);
  var constraints = 0;
  for (var a = 0; a < n; a++) {
    final i = byLeft[a];
    final bounds = projections[i].bounds;
    for (var b = a + 1; b < n; b++) {
      final j = byLeft[b];
      final other = projections[j].bounds;
      if (other.left >= bounds.right) break;
      if (!bounds.overlaps(other)) continue;
      int order;
      if (identical(objects[i], objects[j])) {
        if (shadows[i] == shadows[j]) continue;
        order = shadows[i] ? -1 : 1;
      } else {
        final first = boxes[i], second = boxes[j];
        if (first == null || second == null) continue;
        order = first.compareFrom(second, eye);
      }
      if (order == 0) continue;
      final far = order < 0 ? i : j;
      final near = order < 0 ? j : i;
      (next[far] ??= <int>[]).add(near);
      incoming[near]++;
      constraints++;
    }
  }
  if (constraints == 0) return;

  // Original indices are the centre-depth priority for unconstrained entries.
  final ready = SplayTreeSet<int>();
  // Negative counts mark emitted entries. On cycles, take the smallest
  // remaining index, advancing the cursor at most n times across the sort.
  var firstRemaining = 0;
  for (var i = 0; i < n; i++) {
    if (incoming[i] == 0) ready.add(i);
  }
  final result = List<T>.filled(n, entries.first);
  for (var k = 0; k < n; k++) {
    while (incoming[firstRemaining] < 0) {
      firstRemaining++;
    }
    final i = ready.isNotEmpty ? ready.first : firstRemaining;
    ready.remove(i);
    incoming[i] = -1;
    result[k] = entries[i];
    final edges = next[i];
    if (edges == null) continue;
    for (final j in edges) {
      if (incoming[j] < 0) continue;
      incoming[j]--;
      if (incoming[j] == 0) ready.add(j);
    }
  }
  entries.setAll(0, result);
}

class _DepthBox {
  const _DepthBox(
      this.center, this.xAxis, this.yAxis, this.halfX, this.halfY, this.halfZ);

  final SpriteStackPoint center, xAxis, yAxis;
  final double halfX, halfY, halfZ;
  static const zAxis = SpriteStackPoint(0, 0, 1);

  static _DepthBox? forObject(SpriteStackSceneObject object, bool shadow) {
    if (object.group != null || object.billboard || object.roll != 0) {
      return null;
    }
    final stack = object.stack;
    final footprint = stack.footprintFor(frame: object.frame);
    final scale = object.scale.abs();
    final width = (footprint?.width ?? stack.sliceWidth.toDouble()) * scale;
    final depth = (footprint?.height ?? stack.sliceHeight.toDouble()) * scale;
    final height =
        shadow ? 0.0 : stack.sliceCount * object.spacing.abs() * scale;
    final p = object.position;
    final baseZ = shadow ? 0.0 : p.z;
    final c = math.cos(object.yaw), s = math.sin(object.yaw);
    return _DepthBox(
      SpriteStackPoint(p.x, p.y, baseZ + height / 2),
      SpriteStackPoint(c, s, 0),
      SpriteStackPoint(-s, c, 0),
      width / 2,
      depth / 2,
      height / 2,
    );
  }

  double radiusOn(SpriteStackPoint axis) =>
      halfX * xAxis.dot(axis).abs() +
      halfY * yAxis.dot(axis).abs() +
      halfZ * zAxis.dot(axis).abs();

  /// Negative means this box is farther, positive means it is nearer.
  int compareFrom(_DepthBox other, SpriteStackPoint eye) {
    var order = 0;
    for (var i = 0; i < 5; i++) {
      final axis = switch (i) {
        0 => xAxis,
        1 => yAxis,
        2 => other.xAxis,
        3 => other.yAxis,
        _ => zAxis,
      };
      final a = center.dot(axis), b = other.center.dot(axis);
      final ra = radiusOn(axis), rb = other.radiusOn(axis);
      const epsilon = 1e-6;
      // Touching faces also establish an order (e.g. a cup resting on a
      // table). Treating them as overlapping loses the height constraint.
      if ((a - b).abs() <= epsilon || (a - b).abs() < ra + rb - epsilon) {
        continue;
      }
      final eyeOnAxis = eye.dot(axis);
      final int direction;
      if (eyeOnAxis > math.max(a + ra, b + rb) + epsilon) {
        direction = a > b ? 1 : -1;
      } else if (eyeOnAxis < math.min(a - ra, b - rb) - epsilon) {
        direction = a < b ? 1 : -1;
      } else {
        // The eye lies between or inside the separating slabs. A ray cannot
        // establish an order for both boxes on this axis.
        return 0;
      }
      if (order != 0 && order != direction) return 0;
      order = direction;
    }
    return order;
  }
}
