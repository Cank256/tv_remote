import 'package:material_ui/material_ui.dart';

import '../services/tv_remote.dart';
import '../widgets/remote_controls.dart';
import '../services/app_share.dart';
import 'tools_sheet.dart' show shareApp;

/// What the app is, what it can do, and which TV it is talking to.
class AboutScreen extends StatelessWidget {
  final TvRemote remote;

  const AboutScreen({super.key, required this.remote});

  static const version = AppShare.version;

  @override
  Widget build(BuildContext context) {
    const muted = Color(0xFF8A919C);
    Widget section(String title, List<Widget> children) => Padding(
          padding: const EdgeInsets.only(top: 22),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title.toUpperCase(),
                style: TextStyle(
                    color: RemoteColors.accent,
                    fontSize: 12,
                    letterSpacing: 1.2,
                    fontWeight: FontWeight.w700)),
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: RemoteColors.fill,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start, children: children),
            ),
          ]),
        );

    Widget feature(IconData icon, String title, String text) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 7),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, color: RemoteColors.icon, size: 22),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title,
                    style: const TextStyle(
                        color: Colors.white, fontWeight: FontWeight.w600, fontSize: 15)),
                const SizedBox(height: 2),
                Text(text, style: const TextStyle(color: muted, fontSize: 13, height: 1.35)),
              ]),
            ),
          ]),
        );

    Widget row(String label, String value) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(children: [
            Text(label, style: const TextStyle(color: muted)),
            const SizedBox(width: 16),
            Expanded(
              child: Text(value,
                  textAlign: TextAlign.right,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white)),
            ),
          ]),
        );

    return Scaffold(
      backgroundColor: RemoteColors.background,
      appBar: AppBar(
        backgroundColor: RemoteColors.background,
        title: const Text('About'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          Center(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(28),
              child: Image.asset('assets/app_icon.png', width: 112, height: 112),
            ),
          ),
          const SizedBox(height: 16),
          const Center(
            child: Text('TV Remote',
                style: TextStyle(
                    color: Colors.white, fontSize: 26, fontWeight: FontWeight.w700)),
          ),
          const SizedBox(height: 4),
          const Center(
            child: Text('Version $version', style: TextStyle(color: muted)),
          ),
          const SizedBox(height: 16),
          const Text(
            'Control your Smart TV (Samsung, LG, Google TV / Android TV or VIDAA) from '
            'your phone over Wi-Fi. No extra '
            'hardware, no account and no internet needed: the app talks straight '
            'to the TV on your home network.',
            textAlign: TextAlign.center,
            style: TextStyle(color: RemoteColors.icon, fontSize: 15, height: 1.45),
          ),
          section('What it can do', [
            feature(Icons.control_camera_rounded, 'Remote control',
                'D-pad or touchpad, volume, channels, mute, power, source, Back and Home.'),
            feature(Icons.apps_rounded, 'Apps',
                'Open Netflix, YouTube, Prime Video and every other app on your TV.'),
            feature(Icons.play_circle_outline_rounded, 'Media keys',
                'Play, pause, rewind and fast-forward in video apps.'),
            feature(Icons.keyboard_rounded, 'Keyboard',
                'Type into TV text boxes from your phone, and search YouTube directly.'),
            feature(Icons.dialpad_rounded, 'Numbers and colour keys',
                'Change channels by number and use the red, green, yellow and blue keys.'),
            feature(Icons.power_settings_new_rounded, 'Switches the TV on',
                'If the TV is asleep when you open the app, tap Reconnect or press '
                'Power, the app wakes it over the network and connects (Samsung: '
                'needs "Power On with Mobile" on the TV).'),
          ]),
          section('Connected TV', [
            row('Name', remote.tvName.isEmpty ? '—' : remote.tvName),
            row('Address', remote.ip.isEmpty ? '—' : remote.ip),
            row('Connection',
                remote.port == 8002 ? 'Secure (port 8002)' : 'Port ${remote.port}'),
            row('Status', remote.isConnected ? 'Connected' : remote.message),
          ]),
          section('Privacy', [
            const Text(
              'Everything stays on your home network. The app stores only the TV\'s '
              'address and the pairing key the TV gave it, on this phone.',
              style: TextStyle(color: muted, fontSize: 13, height: 1.4),
            ),
          ]),
          Center(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Builder(
                builder: (context) => FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: RemoteColors.accent,
                    foregroundColor: Colors.white,
                    shape: const StadiumBorder(),
                    minimumSize: const Size(0, 48),
                  ),
                  onPressed: () => shareApp(context),
                  icon: const Icon(Icons.share_rounded),
                  label: const Text('Share this app'),
                ),
              ),
            ),
          ),
          section('Open source', [
            const Text(
              'Free and open source under the MIT License. Source code, bug reports '
              'and contributions: github.com/Cank256/tv_remote',
              style: TextStyle(color: muted, fontSize: 13, height: 1.4),
            ),
          ]),
        ],
      ),
    );
  }
}
