import 'package:bonfire/bonfire.dart';

import 'cached_stack.dart';

/// Static scenery (tree, house...) drawn from a pre-rendered sprite stack.
///
/// Bonfire Y-sorts [GameComponent]s by the bottom of their rect, so props and
/// the car overlap correctly.
class StackProp extends GameComponent {
  StackProp({
    required Vector2 center,
    required this.visual,
    this.yaw = 0,
    this.trunkRadius,
  }) {
    final fp = visual.footprint;
    size = Vector2(fp.width, fp.height);
    position = center - size / 2;
  }

  final CachedStack visual;
  final double yaw;

  /// When set, a small solid circle at the ground point blocks vehicles.
  final double? trunkRadius;

  /// World-space rect of everything this prop paints.
  ///
  /// The footprint is only the ground slice: a tree reaches well above it and
  /// a grandstand far to the sides, so this — not `size` — is what decides
  /// whether the prop can be off screen.
  Rect get visualRect {
    final b = visual.paintBounds(yaw);
    return Rect.fromLTWH(
      position.x + size.x / 2 + b.left,
      position.y + size.y / 2 + b.top,
      b.width,
      b.height,
    );
  }

  /// Whether none of the prop falls inside [viewport] (a world-space rect such
  /// as `camera.visibleWorldRect`), so the frame can skip it.
  bool isOutside(Rect viewport) => !viewport.overlaps(visualRect);

  /// Camera test over [visualRect] — not [toAbsoluteRect], which is only the
  /// footprint and would cull a tree while its crown is still on screen.
  bool get _inCamera {
    if (!hasGameRef) return false;
    final game = gameRef;
    if (!game.hasLayout) return true;
    return !isOutside(game.camera.cameraRectWithSpacing);
  }

  @override
  Future<void> onLoad() async {
    await super.onLoad();
    final radius = trunkRadius;
    if (radius != null) {
      add(
        CircleHitbox(
          radius: radius,
          position: size / 2,
          anchor: Anchor.center,
          collisionType: CollisionType.passive,
        ),
      );
    }
  }

  @override
  void render(Canvas canvas) {
    // Flame and Bonfire walk every component on every frame, in the camera or
    // not: without this check a full map of trees would still pay a
    // `drawImageRect` each, every frame, only for the canvas to clip it.
    if (!_inCamera) return;
    super.render(canvas);
    canvas.save();
    canvas.translate(size.x / 2, size.y / 2);
    visual.paint(canvas, yaw);
    canvas.restore();
  }
}
