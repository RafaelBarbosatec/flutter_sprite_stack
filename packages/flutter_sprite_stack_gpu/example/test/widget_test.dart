import 'package:flutter_sprite_stack_gpu_example/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('Demo shows loading state before GPU initialization',
      (tester) async {
    await tester.pumpWidget(const GpuExampleApp());
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byTooltip('Reset view'), findsOneWidget);
  });
}
