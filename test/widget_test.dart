import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_x_android/main.dart';
import 'package:jarvis_x_android/ui/jarvis_theme.dart';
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
    expect(find.text('Start a campaign'), findsOneWidget);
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
    expect(find.text('Connected AI & Creative Apps'), findsOneWidget);
    expect(find.text('Muse • Ready'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Direct device mode (gemini-3.5-flash-lite)'),
      200,
      scrollable: find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(Scrollable),
      ).first,
    );
    expect(find.text('AI Service'), findsOneWidget);
    expect(find.text('Paste Gemini API key to update'), findsNothing);
    expect(find.text('Save Key'), findsNothing);

    await tester.scrollUntilVisible(
      find.text('Windows PC Companion'),
      200,
      scrollable: find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(Scrollable),
      ).first,
    );
    expect(find.text('Save PC'), findsOneWidget);
    expect(find.text('Test PC'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Evolution & Self-Diagnosis'),
      200,
      scrollable: find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(Scrollable),
      ).first,
    );
    expect(find.text('Diagnose'), findsOneWidget);
    expect(find.text('Checkpoint'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Save Preferences'),
      200,
      scrollable: find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(Scrollable),
      ).first,
    );
    expect(find.text('Operator & Learned Preferences'), findsOneWidget);

    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Appearance & Theme'));
    expect(find.text('Appearance & Theme'), findsOneWidget);
    expect(find.text('Midnight Teal'), findsOneWidget);
    expect(find.text('Clean Light'), findsOneWidget);

    await tester.ensureVisible(find.text('Media Library'));
    expect(find.text('Media Library'), findsOneWidget);
    expect(find.text('Add Photo / Video'), findsOneWidget);

    await tester.ensureVisible(find.text('Tool Status & Error Diagnostics'));
    expect(find.text('Copy Diagnostics'), findsOneWidget);
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Save Memory'),
      120,
      scrollable: find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(Scrollable),
      ).first,
    );
    expect(find.text('Memory Controls'), findsOneWidget);
    expect(find.text('Save Memory'), findsOneWidget);

    Navigator.of(tester.element(find.byType(BottomSheet))).pop();
    await tester.pumpAndSettle();

    // Open GRACE OF LORD Business workspace sheet.
    await tester.tap(find.byIcon(Icons.storefront_outlined));
    await tester.pumpAndSettle();
    expect(find.text('GRACE OF LORD'), findsNWidgets(2));
    expect(find.text('Add project name...'), findsOneWidget);
    expect(find.text('Save & Audit'), findsOneWidget);
    expect(find.text('Start Campaign'), findsOneWidget);
    expect(find.text('Check Orders'), findsOneWidget);
    expect(find.text('Find Customers'), findsOneWidget);
  });

  testWidgets('TasksSheet renders persisted delegated workflows and recoverable Retry action', (tester) async {
    final bridge = FakeJarvisBridge();
    addTearDown(bridge.dispose);
    bridge.storedOvernightQueues.add({
      'id': 'wf_1',
      'title': 'GRACE OF LORD Marketing',
      'objective': 'Organic US/UK campaign',
      'status': 'WORKING',
      'checkpoint_json':
          '{"stage":"working","review_summary":"2 verified, 1 awaiting","steps":[{"id":"audit","title":"Inspect storefront","target_tool":"audit","status":"VERIFIED","output_summary":"HTTP 200","verified":true}]}',
    });
    bridge.storedAutomations.add({
      'id': 'auto_1',
      'name': 'Daily storefront check',
      'trigger_type': 'on_resume',
      'command': 'audit storefront',
      'is_active': true,
    });

    await tester.pumpWidget(JarvisXApp(bridgeOverride: bridge));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.layers_outlined));
    await tester.pumpAndSettle();

    expect(find.text('All (1)'), findsOneWidget);
    expect(find.text('History (0)'), findsOneWidget);
    expect(find.text('Errors (0)'), findsOneWidget);
    expect(find.text('Workflows'), findsOneWidget);
    expect(find.text('GRACE OF LORD Marketing'), findsOneWidget);
    expect(find.text('Working'), findsOneWidget);
    expect(find.text('Continue'), findsOneWidget);
    expect(find.text('Improve'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('Automations'), findsOneWidget);
  });

  testWidgets('Switching to Clean Light applies dark textPrimary on light surface via JarvisPalette', (tester) async {
    final bridge = FakeJarvisBridge();
    await bridge.putSetting('ui_theme_preset', 'cleanLight');
    addTearDown(bridge.dispose);

    await tester.pumpWidget(JarvisXApp(bridgeOverride: bridge));
    await tester.pumpAndSettle();

    final titleEl = tester.element(find.text('JARVIS X'));
    final pal = JarvisTheme.palette(titleEl);
    expect(pal.surface, const Color(0xFFFFFFFF));
    expect(pal.textPrimary, const Color(0xFF141820));
    expect(Theme.of(titleEl).brightness, Brightness.light);
    final titleWidget = tester.widget<Text>(find.text('JARVIS X'));
    expect(titleWidget.style?.color, const Color(0xFF141820));
  });
}
