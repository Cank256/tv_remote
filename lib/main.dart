import 'package:material_ui/material_ui.dart';

import 'screens/remote_screen.dart';
import 'services/app_settings.dart';
import 'services/samsung_remote.dart';
import 'widgets/remote_controls.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppSettings.instance.load(); // theme and accent before the first frame
  runApp(const TvRemoteApp());
}

class TvRemoteApp extends StatelessWidget {
  const TvRemoteApp({super.key});

  @override
  Widget build(BuildContext context) {
    // Rebuilt when the theme or accent colour changes in Tools.
    return ListenableBuilder(
      listenable: AppSettings.instance,
      builder: (context, _) => MaterialApp(
        title: 'TV Remote',
        debugShowCheckedModeBanner: false,
        themeMode: ThemeMode.dark,
        darkTheme: ThemeData(
          brightness: Brightness.dark,
          colorSchemeSeed: RemoteColors.accent,
          useMaterial3: true,
          scaffoldBackgroundColor: RemoteColors.background,
        ),
        home: const HomePage(),
      ),
    );
  }
}

/// The remote is always the home page; connecting happens in a sheet on top
/// of it (see RemoteScreen).
class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _remote = SamsungRemote();

  @override
  void dispose() {
    _remote.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RemoteScreen(remote: _remote);
}
