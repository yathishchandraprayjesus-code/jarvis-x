import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_x_android/main.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_bridge.dart';

void main() {
  testWidgets('Home screen and Permissions & Authorization dashboard render cleanly', (tester) async {
    final bridge = FakeJarvisBridge();
    addTearDown(bridge.dispose);

    await tester.pumpWidget(JarvisXApp(bridgeOverride: bridge));
    await tester.pumpAndSettle();

    expect(find.text('JARVIS X'), findsOneWidget);
    expect(find.text('Vision'), findsOneWidget);
    expect(find.text('Tasks'), findsOneWidget);
    expect(find.text('Open Muse'), findsOneWidget);
    expect(find.byIcon(Icons.mic_rounded), findsOneWidget);

    await tester.tap(find.byIcon(Icons.tune_rounded));
    await tester.pumpAndSettle();

    expect(find.text('Settings & Permissions'), findsOneWidget);
    expect(find.text('1 Granted'), findsOneWidget);
    expect(find.text('0 Missing'), findsOneWidget);
    expect(find.text('2 Restricted'), findsOneWidget);
    expect(find.text('Partial'), findsOneWidget);
    expect(find.text('Re-toggle'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Authorization Policy'),
      200,
      scrollable: find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(Scrollable),
      ).first,
    );
    expect(find.text('Auto-run routine commands'), findsOneWidget);
  });
}
