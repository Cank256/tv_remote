import 'package:material_ui/material_ui.dart';

import '../services/app_settings.dart';
import '../services/app_share.dart';
import '../widgets/remote_controls.dart';

/// A few handy settings: colour theme, accent colour, vibration on tap, a
/// shortcut to the TV's own Tools menu, and sharing the app.
class ToolsSheet extends StatelessWidget {
  /// Opens the TV's Tools menu (sends KEY_TOOLS); null when not connected.
  final VoidCallback? onTvTools;

  const ToolsSheet({super.key, required this.onTvTools});

  static const _muted = Color(0xFF8A919C);

  @override
  Widget build(BuildContext context) {
    final settings = AppSettings.instance;
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Tools',
                  style: Theme.of(context)
                      .textTheme
                      .headlineSmall
                      ?.copyWith(fontWeight: FontWeight.w600)),
              const SizedBox(height: 18),
              _label('Theme'),
              Row(children: [
                for (final name in AppSettings.themes) ...[
                  Expanded(child: _themeChoice(name, settings)),
                  if (name != AppSettings.themes.last) const SizedBox(width: 10),
                ],
              ]),
              const SizedBox(height: 20),
              _label('Accent colour'),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  for (final c in AppSettings.accents) _accentChoice(c, settings),
                ],
              ),
              const SizedBox(height: 14),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Vibrate on tap'),
                subtitle: const Text('A short buzz when you press a button',
                    style: TextStyle(color: _muted)),
                value: settings.haptics,
                activeThumbColor: RemoteColors.accent,
                onChanged: settings.setHaptics,
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.tune_rounded, color: RemoteColors.icon),
                title: const Text('TV Tools menu'),
                subtitle: const Text('Opens the Tools menu on the TV',
                    style: TextStyle(color: _muted)),
                trailing: const Icon(Icons.chevron_right_rounded),
                enabled: onTvTools != null,
                onTap: onTvTools == null
                    ? null
                    : () {
                        Haptics.lightImpact();
                        Navigator.pop(context);
                        onTvTools!();
                      },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.share_rounded, color: RemoteColors.icon),
                title: const Text('Share this app'),
                subtitle: const Text('Send TV Remote to someone else\'s phone',
                    style: TextStyle(color: _muted)),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => shareApp(context),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _label(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Text(text.toUpperCase(),
            style: const TextStyle(
                color: _muted, fontSize: 12, letterSpacing: 1.2, fontWeight: FontWeight.w700)),
      );

  /// A small preview card of the theme's background and button colours.
  Widget _themeChoice(String name, AppSettings settings) {
    final p = RemoteColors.palettes[name]!;
    final selected = settings.theme == name;
    return GestureDetector(
      onTap: () {
        Haptics.selectionClick();
        settings.setTheme(name);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: p.background,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
              color: selected ? RemoteColors.accent : p.line, width: selected ? 2.5 : 1.5),
        ),
        child: Column(children: [
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            for (var i = 0; i < 3; i++)
              Container(
                width: 14,
                height: 14,
                margin: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: p.line, width: 1.5),
                  color: i == 1 ? RemoteColors.accent : p.fill,
                ),
              ),
          ]),
          const SizedBox(height: 8),
          Text(p.label, style: const TextStyle(color: Colors.white, fontSize: 13)),
        ]),
      ),
    );
  }

  Widget _accentChoice(int color, AppSettings settings) {
    final selected = settings.accent == color;
    return GestureDetector(
      onTap: () {
        Haptics.selectionClick();
        settings.setAccent(color);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Color(color),
          border: Border.all(color: selected ? Colors.white : Colors.transparent, width: 3),
        ),
        child: selected ? const Icon(Icons.check_rounded, color: Colors.white, size: 22) : null,
      ),
    );
  }
}

/// Opens the share sheet with the app, and explains if it fell back to a link.
Future<void> shareApp(BuildContext context) async {
  Haptics.lightImpact();
  final messenger = ScaffoldMessenger.of(context);
  final box = context.findRenderObject() as RenderBox?;
  final origin = box == null ? null : box.localToGlobal(Offset.zero) & box.size;
  final note = await AppShare.share(origin: origin);
  if (note != null) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(note)));
  }
}
