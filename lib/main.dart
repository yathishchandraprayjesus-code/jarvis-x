import 'package:material_ui/material_ui.dart';

import 'core/native_bridge.dart';
import 'core/orchestrator.dart';
import 'ui/home_screen.dart';
import 'ui/jarvis_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const JarvisXApp());
}

class JarvisXApp extends StatefulWidget {
  const JarvisXApp({super.key, this.bridgeOverride});

  final JarvisBridge? bridgeOverride;

  @override
  State<JarvisXApp> createState() => _JarvisXAppState();
}

class _JarvisXAppState extends State<JarvisXApp> {
  late final AssistantOrchestrator _orchestrator;

  @override
  void initState() {
    super.initState();
    _orchestrator = AssistantOrchestrator(
      bridge: widget.bridgeOverride ?? MethodChannelJarvisBridge(),
    );
    _orchestrator.initialize();
  }

  @override
  void dispose() {
    _orchestrator.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _orchestrator,
      builder: (context, _) => MaterialApp(
        title: 'JARVIS X',
        debugShowCheckedModeBanner: false,
        theme: JarvisTheme.forPreset(_orchestrator.themePreset),
        home: HomeScreen(orchestrator: _orchestrator),
      ),
    );
  }
}
