import 'dart:math' as math;
import 'dart:ui';

import 'slice_cut.dart';
import 'sprite_stack.dart';
import 'sprite_stack_bounds.dart';
import 'sprite_stack_motion.dart';
import 'sprite_stack_socket.dart';

/// One stack drawn as part of a [SpriteStackGroup].
///
/// A child is a whole [SpriteStack] of its own (its own strip, slice size and
/// frame atlas), positioned in the parent's local space:
///
/// ```dart
/// final wheel = SpriteStackChild(
///   name: 'wheelFL',                 // optional, for [SpriteStackGroup.child]
///   stack: wheelStack,
///   offset: const Offset(-12, 18.5), // parent art px from the slice centre
///   yaw: 0.3,                        // steering, relative to the parent
/// );
/// ```
///
/// The fields are mutable on purpose: a game loop can steer one wheel by
/// writing `wheel.yaw` and leave the others alone. Nothing is rebuilt — the
/// group reads the fields when it draws.
class SpriteStackChild {
  SpriteStackChild({
    this.name,
    required this.stack,
    this.socket,
    this.offset = Offset.zero,
    this.elevation = 0,
    this.yaw = 0,
    this.scale = 1,
    this.frame = 0,
    this.visible = true,
  })  : assert(scale > 0, 'scale must be greater than 0'),
        assert(
          socket == null || (offset == Offset.zero && elevation == 0),
          'A child attached to a socket takes its offset and elevation from '
          'the socket; leave both at their defaults.',
        );

  /// Optional label, so a part can be found again with
  /// [SpriteStackGroup.child] instead of by list index.
  final String? name;

  /// The stack drawn for this child: its own strip, slice grid and frames.
  final SpriteStack stack;

  /// Name of a [SpriteStackSocket] on the group this child is attached to, or
  /// `null` to place it with [offset] and [elevation] directly.
  ///
  /// With a socket the child ignores its own [offset] and [elevation] and sits
  /// on the socket's point, so the numbers live in the group's `sockets` map
  /// instead of being repeated at every attachment:
  ///
  /// ```dart
  /// SpriteStackChild(name: 'wheelFL', stack: wheel, socket: 'wheelFL');
  /// ```
  ///
  /// The socket has to exist in the group's `sockets` map when the group
  /// draws; a name with no socket trips an assertion in debug builds and falls
  /// back to the child's own [offset]/[elevation] in release.
  final String? socket;

  /// Where the child's ground slice centre sits, in the parent's art pixels.
  ///
  /// Measured from the centre of the parent's ground slice, on the parent's
  /// ground plane: `dx` to the right in the strip image, `dy` towards the
  /// bottom of the strip (the side the camera looks from at yaw `0`).
  Offset offset;

  /// The parent slice the child starts on — its height above the ground plane.
  ///
  /// `0` puts the child's ground slice in the parent's own ground slice, `1`
  /// starts it one slice up, and so on: it is the parent slice index the
  /// child's first slice sits in. Use it for a small moving part on top of a
  /// prop — a turret on a roof, a hatch on a deck — and the child is lifted by
  /// the same [SpriteStackGroup] `spacing` the parent's own slices get.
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
///     SpriteStackChild(stack: wheel, offset: const Offset(-12, 18.5)),
///     SpriteStackChild(stack: wheel, offset: const Offset(12, 18.5)),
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
/// **One strip, not a stack of layers.** The group does not paint the children
/// as separate sprites on top of (or under) the parent. Every slice of every
/// child is placed in the parent's art space and sorted with the parent's own
/// slices by height, then rasterised together into one buffer
/// ([SpriteStack.renderComposite]). The children therefore take part in the
/// parent's z order: a tall wheel on the far side still shows above the body's
/// lower slices, the way it does when the wheels are painted into the strip,
/// instead of vanishing behind the whole body at some angles. The outline and
/// the ground shadow are drawn once, around the union of the group, exactly as
/// they would be for a single stack.
///
/// **Projection.** Every child is drawn with the same `pitch`, `spacing` and
/// `scale` as the parent, at the screen point the parent's own projection
/// gives its ground slice centre. A child inherits the parent's camera
/// exactly: same squash, same lift, same vertical axis (plus its local `yaw`)
/// and the same ground plane (plus its `elevation`). Nothing is re-projected or
/// baked per pose.
///
/// **Cost.** One buffer and one outline pass for the whole group — the same
/// fixed overhead as the parent alone, plus the pixel work of the children's
/// slices. Four wheels on a car therefore cost about a third more than the
/// chassis, not five times as much. A stack built with `SpriteStack.fromImage`
/// keeps no raw pixels, so a group containing one cannot merge: the parent and
/// the children are then drawn one after another, children on top
/// (documented limitation of that constructor).
///
/// **Limits.** A child rotates around the vertical axis and translates; there
/// is no rotation around a horizontal axis (a wheel rolling, a part tipping
/// over) except what the child's own frame atlas draws. The parent's
/// [StackMotion], [SliceCut] and `sliceStep` apply to the parent's slices
/// only; `roll` tilts the whole group in screen space. Outline and shadow
/// belong to the group, not to an individual child.
///
/// The group does not own any of the stacks: dispose them yourself, as with a
/// plain [SpriteStack].
class SpriteStackGroup {
  /// Creates a group around [stack]. [children] defaults to a fresh, growable
  /// list, so parts can be added after construction, and [sockets] to an empty
  /// map.
  SpriteStackGroup(
    this.stack, {
    List<SpriteStackChild>? children,
    Map<String, SpriteStackSocket>? sockets,
  })  : children = children ?? <SpriteStackChild>[],
        sockets = sockets ?? const <String, SpriteStackSocket>{};

  /// The stack every child is attached to. Drawn with the parameters given to
  /// [render], exactly as if it had been rendered alone.
  final SpriteStack stack;

  /// Named points on [stack] a child can attach to, or an effect can be placed
  /// at. Keys are the socket names; read-only by convention, like [children].
  final Map<String, SpriteStackSocket> sockets;

  /// The socket named [name], or `null` when there is none.
  ///
  /// ```dart
  /// car.socket('exhaust') // SpriteStackSocket(offset: ..., elevation: ...)
  /// ```
  SpriteStackSocket? socket(String name) => sockets[name];

  /// Parts drawn around [stack], bottom slice first in the shared z order.
  ///
  /// The list is read on every [render], so children can be added or removed
  /// at runtime; each [SpriteStackChild] is mutable, so a pose can change
  /// without touching the list at all.
  final List<SpriteStackChild> children;

  /// The first child named [name], or `null` when there is none.
  ///
  /// ```dart
  /// car.child('wheelFL')?.yaw = steer;
  /// ```
  SpriteStackChild? child(String name) {
    for (final child in children) {
      if (child.name == name) return child;
    }
    return null;
  }

  /// Draws the parent stack and every visible child as one strip.
  ///
  /// The parameters are the ones [SpriteStack.render] takes and apply to the
  /// parent: [position] is the parent's anchor point (see [anchor]), [yaw] the
  /// parent's rotation, [scale] the parent's scale. Children follow them and
  /// add their own `offset`, `elevation`, `yaw`, `scale` and `frame`.
  ///
  /// [roll] tilts the finished group in screen space around [rollPivot] of the
  /// parent's height, so the children tilt with it.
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
    Color shadowColor = const Color(0x55000000),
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

    final parts = <SpriteStackPart>[
      for (final child in children)
        if (child.visible) _partFor(child),
    ];

    // Merged path: every slice of the group, sorted by height, into one
    // buffer. This is the normal case and it is the only one that occludes
    // like a single strip.
    final merged = stack.renderComposite(
      canvas,
      position: drawPosition,
      parts: parts,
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

    if (!merged) {
      // A stack built with `fromImage` has no pixels to merge, so the parts
      // are drawn one at a time, children after the parent.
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
      final ground = Offset(
        drawPosition.dx,
        drawPosition.dy - stack.sliceHeight * squash * scale / 2,
      );
      for (final part in parts) {
        part.stack.render(
          canvas,
          position: _partPosition(
            part,
            ground: ground,
            yaw: yaw,
            squash: squash,
            scale: scale,
            spacing: spacing,
          ),
          yaw: yaw + part.yaw,
          pitch: pitch,
          scale: scale * part.scale,
          spacing: spacing,
          frame: part.frame,
          outline: outline,
          shadow: shadow,
          pixelSnap: pixelSnap,
          outlineColor: outlineColor,
          shadowColor: shadowColor,
        );
      }
    }

    if (pivot != null) canvas.restore();
  }

  /// Draws the parent and every visible child as textured quads the canvas
  /// samples on the GPU (experimental — see [SpriteStack.renderQuads]).
  ///
  /// Same parameters and semantics as [render]: the parts share the parent's
  /// height order, outline and shadow. Falls back to [render] when a strip is
  /// wider than [SpriteStack.maxGpuTextureWidth].
  ///
  /// With [stepped] the quads go through a 1x art-pixel tile before being
  /// scaled up, keeping the pixel-art silhouette (see
  /// [SpriteStack.renderQuads]).
  void renderQuads(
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
    Color shadowColor = const Color(0x55000000),
    double roll = 0,
    double rollPivot = 0,
    int sliceStep = 1,
    SpriteStackAnchor anchor = SpriteStackAnchor.bottomCentre,
    bool stepped = false,
  }) {
    var fits = stack.fitsGpuTexture;
    if (fits) {
      for (final child in children) {
        if (child.visible && !child.stack.fitsGpuTexture) {
          fits = false;
          break;
        }
      }
    }
    if (!fits) {
      render(
        canvas,
        position: position,
        yaw: yaw,
        pitch: pitch,
        scale: scale,
        spacing: spacing,
        frame: frame,
        motion: motion,
        time: time,
        cut: cut,
        outline: outline,
        shadow: shadow,
        pixelSnap: pixelSnap,
        outlineColor: outlineColor,
        shadowColor: shadowColor,
        roll: roll,
        rollPivot: rollPivot,
        sliceStep: sliceStep,
        anchor: anchor,
      );
      return;
    }

    final frameIndex =
        stack.frameCount == 1 ? 0 : frame.clamp(0, stack.frameCount - 1);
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

    final parts = <SpriteStackPart>[
      for (final child in children)
        if (child.visible) _partFor(child),
    ];

    stack.renderCompositeQuads(
      canvas,
      position: drawPosition,
      parts: parts,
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
      stepped: stepped,
    );

    if (pivot != null) canvas.restore();
  }

  /// The part a child draws as: its own stack plus the pose, taken from the
  /// socket it is attached to when it has one.
  SpriteStackPart _partFor(SpriteStackChild child) {
    final socket = child.socket == null ? null : sockets[child.socket!];
    assert(
      child.socket == null || socket != null,
      'SpriteStackGroup has no socket named "${child.socket}"',
    );
    return SpriteStackPart(
      stack: child.stack,
      offset: socket?.offset ?? child.offset,
      elevation: socket?.elevation ?? child.elevation,
      yaw: child.yaw,
      scale: child.scale,
      frame: child.frame,
    );
  }

  /// The `position` to hand [SpriteStack.render] for [part]: the bottom-centre
  /// of the part's ground slice, placed by the parent's projection.
  Offset _partPosition(
    SpriteStackPart part, {
    required Offset ground,
    required double yaw,
    required double squash,
    required double scale,
    required double spacing,
  }) {
    final ca = math.cos(yaw);
    final sa = math.sin(yaw);
    final partScale = scale * part.scale;
    final dx = (part.offset.dx * ca - part.offset.dy * sa) * scale;
    final dy = ((part.offset.dx * sa + part.offset.dy * ca) * squash -
            part.elevation * spacing) *
        scale;
    return Offset(
      ground.dx + dx,
      ground.dy + dy + part.stack.sliceHeight * squash * partScale / 2,
    );
  }

  /// Projected bounds of the whole group for a given camera and scale.
  ///
  /// The union of the parent's bounds and every visible child's own bounds,
  /// placed where [render] puts them, so culling a group never clips a wheel
  /// that sticks out past the body. Because the group draws one outline around
  /// the union, the box grows by one art pixel when [outline] is `true` and
  /// by the shadow margin when [shadow] is `true`.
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
          outline: false,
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
      final part = _partFor(child);
      box = box.expandToInclude(
        child.stack
            .boundsFor(
              yaw: yaw + child.yaw,
              pitch: pitch,
              scale: scale * child.scale,
              spacing: spacing,
              outline: false,
              shadow: shadow,
              frame: child.frame,
            )
            .rectAt(
              _partPosition(
                part,
                ground: ground,
                yaw: yaw,
                squash: squash,
                scale: scale,
                spacing: spacing,
              ),
            ),
      );
    }

    // One ink ring around the union, in destination pixels: one art pixel
    // times the scale.
    if (outline) box = box.inflate(scale);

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

  /// Where the socket named [name] lands on screen, relative to the
  /// `position` passed to [render].
  ///
  /// Measured through the same projection [render] uses — `yaw`, `pitch`,
  /// `scale`, `spacing`, `anchor` and `roll` — so adding the result to the
  /// render position puts an effect on the exact pixel of the part it belongs
  /// to: a puff of exhaust, a muzzle flash, a dust ring under a wheel, a damage
  /// number over the turret.
  ///
  /// ```dart
  /// group.render(canvas, position: ground, yaw: heading, scale: 4);
  /// final smoke = ground +
  ///     group.socketPosition('exhaust', yaw: heading, scale: 4);
  /// ```
  ///
  /// A socket names a point on the parent, so the children of the group do not
  /// move it. A name that is not in [sockets] trips an assertion in debug
  /// builds and falls back to the parent's ground-slice centre in release.
  Offset socketPosition(
    String name, {
    double yaw = 0,
    double pitch = SpriteStack.defaultPitch,
    double scale = 1,
    double spacing = 1,
    double roll = 0,
    double rollPivot = 0,
    SpriteStackAnchor anchor = SpriteStackAnchor.bottomCentre,
  }) {
    final socket = sockets[name];
    assert(socket != null, 'SpriteStackGroup has no socket named "$name"');
    final point = socket ?? const SpriteStackSocket();
    final squash = SpriteStack.squashFor(pitch);
    final ca = math.cos(yaw);
    final sa = math.sin(yaw);
    final dx = (point.offset.dx * ca - point.offset.dy * sa) * scale;
    final dy = ((point.offset.dx * sa + point.offset.dy * ca) * squash -
            point.elevation * spacing) *
        scale;

    // `render` draws from the bottom-centre of the parent's ground slice,
    // while `position` names the anchor point: mirror that shift, then the
    // socket offset on the (squashed) ground plane.
    final drawShift = anchor == SpriteStackAnchor.bottomCentre
        ? Offset.zero
        : stack.anchorOffset(
            anchor: anchor,
            yaw: yaw,
            pitch: pitch,
            scale: scale,
          );
    var screen = drawShift +
        Offset(
          dx,
          dy - stack.sliceHeight * squash * scale / 2,
        );

    if (roll != 0) {
      final pivot = Offset(
        drawShift.dx,
        drawShift.dy -
            stack.heightFor(pitch: pitch, spacing: spacing) * scale * rollPivot,
      );
      final rel = screen - pivot;
      final c = math.cos(roll);
      final s = math.sin(roll);
      screen = pivot + Offset(rel.dx * c - rel.dy * s, rel.dx * s + rel.dy * c);
    }
    return screen;
  }
}
