import 'package:material_ui/material_ui.dart';

import '../services/app_settings.dart';
import '../models.dart';
import '../services/samsung_remote.dart';
import '../widgets/app_logos.dart';
import '../widgets/remote_controls.dart';

/// Brand colours for well-known apps; others get a colour from their name.
const _brand = {
  'netflix': Color(0xFFE50914),
  'youtube': Color(0xFFFF0000),
  'prime video': Color(0xFF00A8E1),
  'disney+': Color(0xFF113CCF),
  'spotify': Color(0xFF1DB954),
  'apple tv': Color(0xFF333333),
  'internet': Color(0xFF1428A0),
};

Color appColor(TvApp app) {
  final key = app.name.toLowerCase();
  for (final e in _brand.entries) {
    if (key.contains(e.key)) return e.value;
  }
  return HSLColor.fromAHSL(1, (app.name.hashCode % 360).toDouble(), 0.45, 0.35).toColor();
}

/// Grid of TV apps; tap to open one on the TV.
class AppsTab extends StatefulWidget {
  final SamsungRemote remote;

  const AppsTab({super.key, required this.remote});

  @override
  State<AppsTab> createState() => _AppsTabState();
}

class _AppsTabState extends State<AppsTab> {
  @override
  void initState() {
    super.initState();
    final r = widget.remote;
    if (!r.appsFromTv && !r.loadingApps) r.requestApps();
  }

  @override
  Widget build(BuildContext context) {
    final remote = widget.remote;
    return ListenableBuilder(
      listenable: remote,
      builder: (context, _) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 8, 4),
            child: Row(children: [
              Expanded(
                child: Text(
                  remote.appsFromTv
                      ? '${remote.apps.length} apps on your TV'
                      : remote.loadingApps
                          ? 'Asking the TV for its apps…'
                          : 'Common apps',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              if (remote.loadingApps)
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: SizedBox(
                      width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                )
              else
                IconButton(
                  tooltip: 'Refresh',
                  onPressed: remote.isConnected ? remote.requestApps : null,
                  icon: const Icon(Icons.refresh_rounded),
                ),
            ]),
          ),
          Expanded(
            child: GridView.builder(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 160,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                childAspectRatio: 1.25,
              ),
              itemCount: remote.apps.length,
              itemBuilder: (context, i) {
                final app = remote.apps[i];
                final logo = appLogo(app, size: 34);
                return Material(
                  color: logo != null ? RemoteColors.fill : appColor(app),
                  borderRadius: BorderRadius.circular(16),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: remote.isConnected
                        ? () {
                            Haptics.lightImpact();
                            remote.launchApp(app);
                            ScaffoldMessenger.of(context)
                              ..hideCurrentSnackBar()
                              ..showSnackBar(SnackBar(
                                content: Text('Opening ${app.name} on the TV'),
                                duration: const Duration(seconds: 2),
                              ));
                          }
                        : null,
                    child: Center(
                      child: logo != null
                          ? Column(mainAxisSize: MainAxisSize.min, children: [
                              logo,
                              const SizedBox(height: 8),
                              Text(app.name,
                                  style: const TextStyle(
                                      color: RemoteColors.icon, fontSize: 13)),
                            ])
                          : Padding(
                        padding: const EdgeInsets.all(10),
                        child: Text(
                          app.name,
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
