import 'dart:ui' show Offset, Rect, Size;

import 'sprite_stack_point.dart';
import 'sprite_stack_scene.dart';

/// How [SpriteStackSceneCutout] clears the props in front of its subject.
enum SpriteStackCutoutMode {
  /// Punches a soft-edged hole through the prop, the way a rooftop cutaway or
  /// an isometric game clears the building the character walked behind.
  ///
  /// Only the disc around the subject is cleared: the prop keeps its price of
  /// the frame, so the player still reads it as a building and not as a ghost.
  /// The hole is a *window*, so it also reveals everything drawn behind the
  /// prop — the subject, props between the two, and the floor.
  hole,

  /// Drops the whole prop to [SpriteStackSceneCutout.fadeOpacity] while it
  /// stands in front of the subject.
  ///
  /// Cheaper to look at on a busy street than a hard window, and it never
  /// hides the shape of the building. The trade-off is that the prop washes
  /// out as a whole instead of only where the subject is.
  fade,
}

/// How [SpriteStackSceneCutout] shapes the edge of its hole.
///
/// Both styles cut the same disc from the same radial ramp — the ramp only
/// decides *what* survives; the style decides *how* the edge is written.
enum SpriteStackCutoutStyle {
  /// Smooth radial gradient: alpha fades linearly across
  /// [SpriteStackSceneCutout.feather], the way a soft vignette does.
  ///
  /// The default, because it reads well over any artwork and at any camera
  /// distance.
  soft,

  /// Ordered-dither hole: the radial ramp is quantised on a square grid of
  /// [SpriteStackSceneCutout.pixelSize] device pixels with the same 4×4 Bayer
  /// matrix `SliceCut` dissolves its boundary slice with.
  ///
  /// Every cell is either fully cut or fully kept — no blended alpha — so the
  /// window reads as pixel art: a solid hole in the middle, then a checkerboard
  /// that thins out until the prop is whole again at the rim. The grid and the
  /// window centre snap to the cell, so the pattern stays put on the prop
  /// instead of swimming as the subject walks.
  pixel,
}

/// Where [SpriteStackSceneCutout.resolve] lands on the canvas.
///
/// The scene computes this internally; it is public so a game can draw its own
/// marker, hit test the window, or assert the cut in a test without rendering.
class SpriteStackCutoutWindow {
  const SpriteStackCutoutWindow({
    required this.center,
    required this.radius,
    required this.depth,
  });

  /// Centre of the window, in canvas coordinates.
  final Offset center;

  /// Window radius, in device pixels.
  final double radius;

  /// Camera-space depth of the ground point under the window: props with a
  /// smaller depth stand in front of the subject and can be cut.
  ///
  /// This is the same measure [SpriteStackSceneProjection.depth] reports, so
  /// the comparison is exact rather than a tolerance around an elevated aim
  /// point.
  final double depth;

  /// Whether [bounds] overlaps the window disc.
  ///
  /// Rect against circle, not rect against a square: a prop whose corner sits
  /// far from the subject is not cut just because the inflated box reached it.
  /// The rectangle is still an approximation of the sprite — a tall prop with
  /// transparent margins may be cut a few pixels outside its art.
  bool touches(Rect bounds) {
    final dx = center.dx - center.dx.clamp(bounds.left, bounds.right);
    final dy = center.dy - center.dy.clamp(bounds.top, bounds.bottom);
    return dx * dx + dy * dy <= radius * radius;
  }

  @override
  String toString() => 'SpriteStackCutoutWindow('
      'center: $center, radius: ${radius.toStringAsFixed(1)}, '
      'depth: ${depth.toStringAsFixed(1)})';
}

/// Clears the props that stand between the camera and a subject.
///
/// A chase camera at a 3/4 angle keeps the avatar on screen until a house, a
/// wall or a tree lands on the line of sight. Pulling the camera in is one
/// answer; the other — the one most isometric and open-world games use — is to
/// keep the camera where it is and cut a window through whatever covers the
/// avatar.
///
/// ```dart
/// scene.cutout = SpriteStackSceneCutout(
///   subject: player,   // the hole follows this prop every frame
///   radius: 88,
///   feather: 0.45,
/// );
/// ```
///
/// The scene resolves the window from [subject] on every paint, then, for each
/// prop **nearer than the subject** whose projected bounds touch the window,
/// wraps the prop in a layer and (mode [SpriteStackCutoutMode.hole]) punches a
/// soft disc out of it with [BlendMode.dstOut]. Props behind the subject are
/// never touched: they are the content the window is supposed to reveal.
///
/// Costs, in the order they matter:
///
/// * one `saveLayer` per cut prop per frame. One or two props is nothing; ten
///   is a measurable fill-rate hit, because each layer is composited again.
/// * the punch is a single gradient circle in [SpriteStackCutoutStyle.soft],
///   or a cached path of cell-sized rectangles in
///   [SpriteStackCutoutStyle.pixel] (built once per radius/feather/cell, then
///   one `drawPath` per cut prop per frame).
///
/// Set [enabled] to `false` to keep the object wired but pay nothing.
///
/// A note on tall cameras: at the package's default 49° pitch the eye sees
/// *over* a low house, so a prop only occludes when it is taller than roughly
/// `tan(pitch) × horizontal distance`. The cutout follows what the painter's
/// algorithm draws, not what a ray would hit, so it also fires for the shallow
/// cases where two props merely overlap on screen — which is exactly what the
/// player perceives.
class SpriteStackSceneCutout {
  SpriteStackSceneCutout({
    this.subject,
    this.center,
    this.radius = 84,
    this.feather = 0.45,
    this.mode = SpriteStackCutoutMode.hole,
    this.fadeOpacity = 0.25,
    this.style = SpriteStackCutoutStyle.soft,
    this.pixelSize = 1,
    this.screenOffset = Offset.zero,
    this.subjectHeight = 0,
    this.enabled = true,
  })  : assert(radius > 0, 'The window needs a positive radius.'),
        assert(pixelSize > 0, 'pixelSize is a cell side, so it must be > 0.'),
        assert(
          feather >= 0 && feather <= 1,
          'feather is a fraction of the radius, so it lives in 0..1.',
        ),
        assert(
          fadeOpacity >= 0 && fadeOpacity <= 1,
          'fadeOpacity is an alpha, so it lives in 0..1.',
        );

  /// Prop the window follows.
  ///
  /// Its [SpriteStackSceneObject.position] is read every paint, so moving the
  /// avatar moves the hole. It does not need to be in
  /// [SpriteStackScene.objects] — an entity that draws itself works too. Set it
  /// after an async load; until then [resolve] returns `null` and the scene
  /// paints normally.
  SpriteStackSceneObject? subject;

  /// Fixed world point to aim at when there is no [subject], or `null`.
  ///
  /// Use it for a cutaway of a place rather than a character: a room, a
  /// staircase, the point a cinematic camera is interested in.
  SpriteStackPoint? center;

  /// Radius of the window, in **device pixels**.
  ///
  /// Screen space keeps the window the same size on a phone and on a desktop
  /// regardless of the camera distance; scale it with the device pixel ratio
  /// if the demo should look identical at every density.
  double radius;

  /// How much of the radius fades out, as a fraction in `0..1`.
  ///
  /// `0` cuts a hard circle. `0.45` keeps the centre fully clear and feathers
  /// the outer 45%, which reads as a soft vignette instead of a stencil.
  double feather;

  /// What happens to a prop that covers the subject.
  SpriteStackCutoutMode mode;

  /// Alpha kept by the prop in [SpriteStackCutoutMode.fade].
  double fadeOpacity;

  /// How the edge of the hole is written: a smooth gradient
  /// ([SpriteStackCutoutStyle.soft], the default) or an ordered dither
  /// ([SpriteStackCutoutStyle.pixel]).
  ///
  /// Only [SpriteStackCutoutMode.hole] uses it; [SpriteStackCutoutMode.fade]
  /// dims the whole prop and ignores the style.
  SpriteStackCutoutStyle style;

  /// Side of one dither cell, in **device pixels**, for
  /// [SpriteStackCutoutStyle.pixel].
  ///
  /// Rounded to a whole number of device pixels: a dither cell has to land on
  /// the screen's pixel grid to stay crisp, so `1` is one device pixel and
  /// `3`–`4` matches an art pixel on a high-density phone. Ignored by
  /// [SpriteStackCutoutStyle.soft].
  double pixelSize;

  /// Nudge applied to the resolved window, in device pixels.
  ///
  /// The window is centred on the subject's feet plus [subjectHeight]; use a
  /// small negative `dy` to frame the torso or the head instead.
  Offset screenOffset;

  /// Height above the subject's ground point aimed at, in world units.
  ///
  /// `0` aims at the feet. A character 24 units tall reads better with
  /// `subjectHeight: 12`.
  double subjectHeight;

  /// When `false`, [resolve] returns `null` and the scene paints normally.
  bool enabled;

  /// Projects the window for [size], or returns `null` when it cannot be drawn.
  ///
  /// Returns `null` when [enabled] is `false`, when there is nothing to aim at,
  /// or when the aiming point is behind the camera's near plane.
  SpriteStackCutoutWindow? resolve(SpriteStackScene scene, Size size) {
    if (!enabled) return null;
    // A cutout may be constructed before its subject exists (the usual
    // `initState` then async load pattern); until one is set, resolve is a
    // no-op rather than an error.
    final subject = this.subject;
    final aim = subject != null
        ? SpriteStackPoint(
            subject.position.x,
            subject.position.y,
            subject.position.z + subjectHeight,
          )
        : center;
    if (aim == null) return null;

    final basis = scene.camera.basis;
    // Depth comes from the *ground* point under the aim point, not from the
    // aim point itself: props are depth-sorted by their footprint centre, and
    // lifting the window to the torso would otherwise make a prop standing on
    // the same spot look like it is behind the subject.
    final depth =
        (SpriteStackPoint(aim.x, aim.y, 0) - basis.eye).dot(basis.forward);
    if (depth < scene.camera.near) return null;

    final projected = scene.projectPoint(aim, size);
    if (projected == null) return null;

    return SpriteStackCutoutWindow(
      center: projected + screenOffset,
      radius: radius,
      depth: depth,
    );
  }
}
