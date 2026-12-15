import 'dart:math' as math;
import 'dart:ui';

import 'slice_cut.dart';
import 'sprite_stack.dart';
import 'sprite_stack_bounds.dart';
import 'sprite_stack_motion.dart';

/// Where a [SpriteStackChild] is drawn relative to its parent's stack.
enum SpriteStackChildLayer {
  /// Drawn before the parent, so the parent paints over it.
  ///
  /// Use it for a part that should be hidden whenever the body covers it.
  behind,

  /// Drawn after the parent, on top of it.
  inFront,

  /// Picks [behind] or [inFront] per frame from the child's ground position.
  ///
  /// The projection puts the camera at the bottom of the screen, so a child
  /// standing on the near side of the parent's ground centre is in front of it
  /// and one on the far side is behind it. A wheel that orbits the body as the
  /// turntable turns therefore swaps sides on its own instead of being stuck
  /// on the wrong one half of the time.
  auto,
}

/// One stack drawn as part of a [SpriteStackGroup].
///
/// A child is a whole [SpriteStack] of its own (its own strip, slice size,
/// frame atlas and outline), positioned in the parent's local space:
///
/// ```dart
/// final wheel = SpriteStackChild(
///   stack: wheelStack,
///   offset: const Offset(-14.5, -20), // parent art px from the slice centre
///   yaw: 0.3,                        // steering, relative to the parent
/// );
/// ```
///
/// The fields are mutable on purpose: a game loop can steer one wheel by
/// writing `wheel.yaw` and leave the others alone. Nothing is rebuilt — the
/// group reads the fields when it draws.
class SpriteStackChild {
  SpriteStackChild({
    required this.stack,
    this.offset = Offset.zero,
    this.elevation = 0,
    this.yaw = 0,
    this.scale = 1,
    this.frame = 0,
    this.layer = SpriteStackChildLayer.inFront,
    this.outline = true,
    this.shadow = false,
    this.visible = true,
  }) : assert(scale > 0, 'scale must be greater than 0');

  /// The stack drawn for this child: its own strip, slice grid and frames.
  final SpriteStack stack;

  /// Where the child's ground slice centre sits, in the parent's art pixels.
  ///
  /// Measured from the centre of the parent's ground slice, on the parent's
  /// ground plane: `dx` to the right in the strip image, `dy` towards the
  /// bottom of the strip (the side the camera looks from at yaw `0`).
  Offset offset;

  /// Height above the parent's ground plane, in parent slices.
  ///
  /// `0` puts the child's ground slice in the parent's own ground slice, `1`
  /// lifts it by one [SpriteStackGroup] `spacing`, and so on — the same lift
  /// the parent's own slices get.
  double elevation;

  /// Local rotation around the vertical axis, in radians, added to the
  /// parent's [SpriteStackGroup] `yaw`.
  ///
  /// A steered wheel sets this; a child that stays aligned with its parent
  /// leaves it at `0`.
  double yaw;

  /// Scale relative to the parent's `scale`, so the child shrinks and grows
  /// with the parent and can still be tweaked on its own.
  double scale;

  /// Row of the child's frame atlas to draw (clamped like [SpriteStack.render]).
  int frame;

  /// Which side of the parent the child is drawn on. See
  /// [SpriteStackChildLayer].
  SpriteStackChildLayer layer;

  /// Whether the child's own 1 px outline is drawn. Its own [SpriteStack]
  /// outline, independent of the parent's.
  bool outline;

  /// Whether the child draws its own projected ground shadow.
  ///
  /// Off by default: a child usually sits on the parent's own shadow, and a
  /// second shadow under a wheel reads as dirt. Turn it on for a child that
  /// really touches the ground on its own.
  bool shadow;

  /// Whether the child is drawn at all — a cheaper way to hide a part than
  /// rebuilding the child list.
  bool visible;
}

/// A [SpriteStack] plus other stacks attached to it — parts that move on their
/// own.
///
/// A stack is a single art strip, so every slice turns with the same `yaw`:
/// wheels cannot steer, a turret cannot aim, a rotor cannot spin separately
/// from the body. A group keeps the parent stack as it is and draws any number
/// of [SpriteStackChild] stacks around it, each with its own offset, height,
/// local `yaw`, `scale` and `frame`:
///
/// ```dart
/// final car = SpriteStackGroup(
///   chassis,
///   children: [
///     SpriteStackChild(stack: wheel, offset: const Offset(-14.5, -20)),
///     SpriteStackChild(stack: wheel, offset: const Offset(14.5, -20)),
///     // ...
///   ],
/// );
///
/// // Per frame — all stacks share one projection:
/// car.children[0].yaw = steer;
/// car.children[1].yaw = steer;
/// car.render(canvas, position: groundPoint, yaw: heading, scale: 4);
/// ```
///
/// **Projection.** Every child is drawn by [SpriteStack.render] with the same
/// `pitch`, `spacing` and `scale` as the parent, at the screen point the
/// parent's own projection gives its ground slice centre. The child therefore
/// inherits the parent's camera exactly: it squashes with the same `pitch`,
/// lifts with the same `spacing`, turns around the same vertical axis (plus
/// its local `yaw`) and lands on the parent's ground plane (plus its
/// `elevation`). Nothing is re-projected or baked per pose.
///
/// **Cost.** A child is one more stack render: one texture draw per slice (or
/// the fallback `drawImageRect` path). Four wheels on a car cost the same as
/// four extra cars' worth of draws for that car — fine for a handful of parts,
/// but keep it in mind for a crowd of 200 props, and bake a child's stack with
/// `SpriteStack.bakeImage`/`SpriteStackImageTurntable` if it is drawn hundreds
/// of times (its local yaw then has to come from a bucket of its own).
///
/// **Limits.** A child rotates around the vertical axis and translates; there
/// is no rotation around a horizontal axis (a wheel rolling, a part tipping
/// over) except what the child's own frame atlas draws. Children do not
/// receive the parent's [StackMotion], [SliceCut] or `roll` — roll is applied
/// to the whole group in screen space, motion and cut apply to the parent's
/// slices only. Occlusion is per child, not per slice: a child is drawn
/// entirely before or entirely after the parent (see
/// [SpriteStackChildLayer.auto]).
///
/// The group does not own any of the stacks: dispose them yourself, as with a
/// plain [SpriteStack].
class SpriteStackGroup {
  SpriteStackGroup(this.stack, {List<SpriteStackChild> children = const []})
      : children = children;

  /// The stack every child is attached to. Drawn with the parameters given to
  /// [render], exactly as if it had been rendered alone.
  final SpriteStack stack;

  /// Parts drawn around [stack], in drawing order within each layer.
  ///
  /// The list is read on every [render], so children can be added or removed
  /// at runtime; each [SpriteStackChild] is mutable, so a pose can change
  /// without touching the list at all.
  final List<SpriteStackChild> children;

  /// Draws the parent stack and every visible child.
  ///
  /// The parameters are the ones [SpriteStack.render] takes and apply to the
  /// parent: [position] is the parent's anchor point (see [anchor]), [yaw] the
  /// parent's rotation, [scale] the parent's scale. Children follow them and
  /// add their own `offset`, `elevation`, `yaw`, `scale` and `frame`.
  ///
  /// [roll] tilts the finished group in screen space around [rollPivot] of the
  /// parent's height, so the children tilt with it.
  ///
  /// Draw order is: children with a [SpriteStackChildLayer.behind] layer (in
  /// list order), then the parent, then the children in front (in list order).
  void render(
    Canvas canvas, {
    required Offset position,
    double yaw = 0,
    double pitch = SpriteStack.defaultPitch,
    double scale = 1,
    double spacing = 1,
    int frame = 0,
    StackMotion? motion,
    double time = 0,
    SliceCut? cut,
    bool outline = true,
    bool shadow = true,
    bool pixelSnap = true,
    Color outlineColor = const Color(0xFF181C24),
    Color shadowColor = const Color(0xFFBAC6D4),
    double roll = 0,
    double rollPivot = 0,
    int sliceStep = 1,
    SpriteStackAnchor anchor = SpriteStackAnchor.bottomCentre,
  }) {
    final squash = SpriteStack.squashFor(pitch);
    final frameIndex =
        stack.frameCount == 1 ? 0 : frame.clamp(0, stack.frameCount - 1);
    // Where the parent is actually drawn. `position` names the anchor point;
    // the renderer works from the bottom-centre of the ground slice.
    final drawPosition = anchor == SpriteStackAnchor.bottomCentre
        ? position
        : position +
            stack.anchorOffset(
              anchor: anchor,
              yaw: yaw,
              pitch: pitch,
              scale: scale,
              frame: frameIndex,
            );

    // Roll is a screen-space rotation of the finished group, around a pivot
    // `rollPivot` of the way up the parent's body. Wrapping every draw in the
    // same transform tilts the children with the parent.
    final pivot = roll == 0
        ? null
        : Offset(
            drawPosition.dx,
            drawPosition.dy -
                stack.heightFor(pitch: pitch, spacing: spacing) *
                    scale *
                    rollPivot,
          );
    if (pivot != null) {
      canvas.save();
      canvas.translate(pivot.dx, pivot.dy);
      canvas.rotate(roll);
      canvas.translate(-pivot.dx, -pivot.dy);
    }

    // Centre of the parent's ground slice: the origin child offsets are
    // measured from, and the point the parent's own projection places there.
    final ground = Offset(
      drawPosition.dx,
      drawPosition.dy - stack.sliceHeight * squash * scale / 2,
    );

    _drawChildren(
      canvas,
      inFront: false,
      ground: ground,
      yaw: yaw,
      pitch: pitch,
      squash: squash,
      scale: scale,
      spacing: spacing,
      outlineColor: outlineColor,
      shadowColor: shadowColor,
      pixelSnap: pixelSnap,
    );

    stack.render(
      canvas,
      position: drawPosition,
      yaw: yaw,
      pitch: pitch,
      scale: scale,
      spacing: spacing,
      frame: frameIndex,
      motion: motion,
      time: time,
      cut: cut,
      outline: outline,
      shadow: shadow,
      pixelSnap: pixelSnap,
      outlineColor: outlineColor,
      shadowColor: shadowColor,
      sliceStep: sliceStep,
    );

    _drawChildren(
      canvas,
      inFront: true,
      ground: ground,
      yaw: yaw,
      pitch: pitch,
      squash: squash,
      scale: scale,
      spacing: spacing,
      outlineColor: outlineColor,
      shadowColor: shadowColor,
      pixelSnap: pixelSnap,
    );

    if (pivot != null) canvas.restore();
  }

  void _drawChildren(
    Canvas canvas, {
    required bool inFront,
    required Offset ground,
    required double yaw,
    required double pitch,
    required double squash,
    required double scale,
    required double spacing,
    required Color outlineColor,
    required Color shadowColor,
    required bool pixelSnap,
  }) {
    for (final child in children) {
      if (!child.visible) continue;
      if (_drawsInFront(child, yaw) != inFront) continue;
      child.stack.render(
        canvas,
        position: _childPosition(
          child,
          ground: ground,
          yaw: yaw,
          squash: squash,
          scale: scale,
          spacing: spacing,
        ),
        yaw: yaw + child.yaw,
        pitch: pitch,
        scale: scale * child.scale,
        spacing: spacing,
        frame: child.frame,
        outline: child.outline,
        shadow: child.shadow,
        pixelSnap: pixelSnap,
        outlineColor: outlineColor,
        shadowColor: shadowColor,
      );
    }
  }

  /// Resolves [SpriteStackChildLayer.auto]: the ground-plane depth of the
  /// child's anchor along the camera direction is the same term the projection
  /// uses for screen `y`, so a positive value is on the near side.
  bool _drawsInFront(SpriteStackChild child, double yaw) {
    switch (child.layer) {
      case SpriteStackChildLayer.behind:
        return false;
      case SpriteStackChildLayer.inFront:
        return true;
      case SpriteStackChildLayer.auto:
        return child.offset.dx * math.sin(yaw) +
                child.offset.dy * math.cos(yaw) >=
            0;
    }
  }

  /// The `position` to hand [SpriteStack.render] for [child]: the bottom-centre
  /// of the child's ground slice, placed by the parent's projection.
  Offset _childPosition(
    SpriteStackChild child, {
    required Offset ground,
    required double yaw,
    required double squash,
    required double scale,
    required double spacing,
  }) {
    final ca = math.cos(yaw);
    final sa = math.sin(yaw);
    final childScale = scale * child.scale;
    final dx = (child.offset.dx * ca - child.offset.dy * sa) * scale;
    final dy = ((child.offset.dx * sa + child.offset.dy * ca) * squash -
            child.elevation * spacing) *
        scale;
    return Offset(
      ground.dx + dx,
      ground.dy + dy + child.stack.sliceHeight * squash * childScale / 2,
    );
  }

  /// Projected bounds of the whole group for a given camera and scale.
  ///
  /// The union of the parent's bounds and every visible child's own bounds,
  /// placed where [render] puts them, so culling a group never clips a wheel
  /// that sticks out past the body. Like [SpriteStack.boundsFor], `shadow`
  /// widens the box of the stacks that draw one.
  SpriteStackBounds boundsFor({
    double yaw = 0,
    double pitch = SpriteStack.defaultPitch,
    double scale = 1,
    double spacing = 1,
    int frame = 0,
    SliceCut? cut,
    bool outline = true,
    bool shadow = true,
    double roll = 0,
    double rollPivot = 0,
    SpriteStackAnchor anchor = SpriteStackAnchor.bottomCentre,
  }) {
    final squash = SpriteStack.squashFor(pitch);
    final frameIndex =
        stack.frameCount == 1 ? 0 : frame.clamp(0, stack.frameCount - 1);
    final drawPosition = anchor == SpriteStackAnchor.bottomCentre
        ? Offset.zero
        : stack.anchorOffset(
            anchor: anchor,
            yaw: yaw,
            pitch: pitch,
            scale: scale,
            frame: frameIndex,
          );

    var box = stack
        .boundsFor(
          yaw: yaw,
          pitch: pitch,
          scale: scale,
          spacing: spacing,
          cut: cut,
          outline: outline,
          shadow: shadow,
          anchor: anchor,
          frame: frameIndex,
        )
        .rectAt(Offset.zero);

    final ground = Offset(
      drawPosition.dx,
      drawPosition.dy - stack.sliceHeight * squash * scale / 2,
    );
    for (final child in children) {
      if (!child.visible) continue;
      final childBounds = child.stack.boundsFor(
        yaw: yaw + child.yaw,
        pitch: pitch,
        scale: scale * child.scale,
        spacing: spacing,
        outline: child.outline,
        shadow: child.shadow,
        frame: child.frame,
      );
      box = box.expandToInclude(
        childBounds.rectAt(
          _childPosition(
            child,
            ground: ground,
            yaw: yaw,
            squash: squash,
            scale: scale,
            spacing: spacing,
          ),
        ),
      );
    }

    final size = Size(box.width, box.height);
    final groundPoint = -box.topLeft;
    if (roll == 0) {
      return SpriteStackBounds(size: size, ground: groundPoint);
    }

    // Rotate the box around the same pivot `render` uses (the parent's height
    // above the anchor) and return its envelope plus where the anchor lands.
    final pivotY =
        -stack.heightFor(pitch: pitch, spacing: spacing) * scale * rollPivot;
    final c = math.cos(roll);
    final s = math.sin(roll);
    var minX = double.infinity;
    var minY = double.infinity;
    var maxX = double.negativeInfinity;
    var maxY = double.negativeInfinity;
    for (final corner in <Offset>[
      box.topLeft,
      box.topRight,
      box.bottomRight,
      box.bottomLeft,
    ]) {
      final dy = corner.dy - pivotY;
      final x = corner.dx * c - dy * s;
      final y = pivotY + corner.dx * s + dy * c;
      minX = math.min(minX, x);
      minY = math.min(minY, y);
      maxX = math.max(maxX, x);
      maxY = math.max(maxY, y);
    }
    return SpriteStackBounds(
      size: Size(maxX - minX, maxY - minY),
      ground: Offset(pivotY * s - minX, pivotY * (1 - c) - minY),
    );
  }
}
