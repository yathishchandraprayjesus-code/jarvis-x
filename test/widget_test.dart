import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_x_android/main.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_bridge.dart';

void main() {
  testWidgets('Single conversational home screen renders Muse-inspired controls cleanly', (tester) async {
    final bridge = FakeJarvisBridge();
    addTearDown(bridge.dispose);

    await tester.pumpWidget(JarvisXApp(bridgeOverride: bridge));
    await tester.pumpAndSettle();

    expect(find.text('JARVIS X'), findsOneWidget);
    expect(find.text('Vision'), findsOneWidget);
    expect(find.text('Tasks'), findsOneWidget);
    expect(find.byIcon(Icons.mic_rounded), findsOneWidget);
    expect(find.byIcon(Icons.tune_rounded), findsOneWidget);

    // Open compact Settings & Permissions sheet and confirm Android 14 states render without exposing API keys.
    await tester.tap(find.byIcon(Icons.tune_rounded));
    await tester.pumpAndSettle();

    expect(find.text('Settings & Permissions'), findsOneWidget);
    expect(find.text('Not configured — offline direct tools only'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Partial'),
      200,
      scrollable: find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(Scrollable),
      ).first,
    );
    expect(find.text('Partial'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Re-toggle'),
      200,
      scrollable: find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(Scrollable),
      ).first,
    );
    expect(find.text('Re-toggle'), findsOneWidget);
  });
}
