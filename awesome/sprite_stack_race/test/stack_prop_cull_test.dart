import 'package:bonfire/bonfire.dart';
import 'package:flutter_sprite_stack/flutter_sprite_stack.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sprite_stack_race/race/render/cached_stack.dart';
import 'package:sprite_stack_race/race/render/stack_prop.dart';

void main() {
  testWidgets('the culling rect is the painted body, not the ground footprint',
      (tester) async {
    await tester.runAsync(() async {
      final stack = await SpriteStack.load(
        'sprites/tree/slices.png',
        sliceCount: 43,
      );
      final visual = CachedStack(stack, scale: 2, buckets: 8);
      final prop = StackProp(center: Vector2(400, 400), visual: visual);

      // Bonfire asks the component for this rect (GameComponent.cullingRect)
      // and skips its renderTree when nothing overlaps it.
      final body = prop.cullingRect;
      final footprint = Rect.fromLTWH(
        prop.position.x,
        prop.position.y,
        prop.size.x,
        prop.size.y,
      );

      expect(body.height, greaterThan(footprint.height),
          reason: 'a tree is much taller than its ground slice');
      expect(body.top, lessThan(footprint.top));

      // A viewport that only catches the crown: the footprint sits below it,
      // but the tree is still on screen and must not be culled.
      final crownOnly = Rect.fromLTWH(0, 0, 800, body.top + body.height / 2);
      expect(crownOnly.overlaps(footprint), isFalse,
          reason: 'the test would prove nothing if the footprint were inside');
      expect(crownOnly.overlaps(body), isTrue);

      // Straight to the side, nothing overlaps: the frame can skip it.
      expect(
        const Rect.fromLTWH(2000, 0, 100, 100).overlaps(body),
        isFalse,
      );

      visual.dispose();
      stack.dispose();
    });
  });
}
