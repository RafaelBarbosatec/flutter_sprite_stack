import 'package:bonfire/bonfire.dart';
import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';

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

  final SpriteStackImageTurntable visual;
  final double yaw;

  /// When set, a small solid circle at the ground point blocks vehicles.
  final double? trunkRadius;

  /// World-space rect of everything this prop paints, used by Bonfire's
  /// automatic render culling (`GameComponent.cullingRect`).
  ///
  /// The footprint is only the ground slice: a tree reaches well above it and
  /// a grandstand far to the sides, so this — not `size` — is what decides
  /// whether the prop can be off screen. With the default `toAbsoluteRect()`
  /// a tree would be culled while its crown is still on screen.
  @override
  Rect get cullingRect {
    // `paintBounds` is relative to the stack's anchor — the bottom-centre of
    // the footprint — while `position` is the top-left corner of the box.
    final b = visual.paintBounds(yaw);
    return Rect.fromLTWH(
      position.x + size.x / 2 + b.left,
      position.y + size.y + b.top,
      b.width,
      b.height,
    );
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
    super.render(canvas);
    canvas.save();
    canvas.translate(size.x / 2, size.y / 2);
    visual.draw(canvas, Offset(0, size.y / 2), yaw);
    canvas.restore();
  }
}
