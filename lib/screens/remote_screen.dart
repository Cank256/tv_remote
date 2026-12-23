import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../services/app_settings.dart';
import '../models.dart';
import '../services/tv_remote.dart';
import '../services/storage.dart';
import '../widgets/app_logos.dart';
import '../widgets/dpad.dart';
import '../widgets/remote_controls.dart';
import 'about_screen.dart';
import 'apps_tab.dart';
import 'connect_screen.dart';
import 'tools_sheet.dart';
import 'keyboard_tab.dart';

/// The remote control on one screen: volume and channel pills with the main
/// keys between them, Back/Home, a D-pad or touchpad, media keys and app
/// shortcuts. Numbers, extra keys, all apps and typing open as sheets.
class RemoteScreen extends StatefulWidget {
  final TvRemote remote;

  const RemoteScreen({super.key, required this.remote});

  @override
  State<RemoteScreen> createState() => _RemoteScreenState();
}

class _RemoteScreenState extends State<RemoteScreen> {
  bool _touchpad = false;
  bool _tvWantedText = false;
  bool _keyboardOpen = false;
  bool _connectionOpen = false;
  RemoteStatus _lastStatus = RemoteStatus.idle;

  TvRemote get remote => widget.remote;

  bool get _busy => const {
        RemoteStatus.connecting,
        RemoteStatus.waitingForApproval,
        RemoteStatus.reconnecting,
        RemoteStatus.waking,
      }.contains(remote.status);

  @override
  void initState() {
    super.initState();
    remote.addListener(_onRemoteChanged);
    _startup();
  }

  /// On launch: connect to the saved TV in the background, or open the
  /// connection sheet when no TV has been set up yet.
  Future<void> _startup() async {
    final saved = await Storage.load();
    if (!mounted) return;
    if (saved != null) {
      if (remote.status == RemoteStatus.idle) {
        remote.connectOrWake(saved); // switches the TV on if it's asleep
      }
    } else {
      _openConnection();
    }
  }

  Future<void> _openConnection() async {
    if (_connectionOpen || !mounted) return;
    _connectionOpen = true;
    await ConnectionSheet.show(context, remote);
    _connectionOpen = false;
  }

  @override
  void dispose() {
    remote.removeListener(_onRemoteChanged);
    super.dispose();
  }

  /// Reacts to connection changes: loads the app list once connected, and
  /// opens the connection sheet when a connection fails or the TV goes off.
  /// Also opens the typing sheet when a text box on the TV asks for input.
  void _onRemoteChanged() {
    final status = remote.status;
    if (status != _lastStatus) {
      _lastStatus = status;
      if (status == RemoteStatus.connected && !remote.appsFromTv && !remote.loadingApps) {
        remote.requestApps(); // app shortcuts need the TV's app list
      }
      if (status == RemoteStatus.error || status == RemoteStatus.waitingForCode) {
        _openConnection();
      }
    }
    final wants = remote.tvWantsText;
    if (wants && !_tvWantedText && !_keyboardOpen && mounted) _openKeyboard();
    _tvWantedText = wants;
  }

  Future<void> _openKeyboard() async {
    _keyboardOpen = true;
    await KeyboardSheet.show(context, remote);
    _keyboardOpen = false;
  }

  /// Power: switches the TV off when connected; when the TV is off or not
  /// connected, switches it on and connects.
  Future<void> _power() async {
    if (remote.isConnected) return remote.sendKey(TvKey.power);
    if (_busy) return;
    final saved = await Storage.load();
    if (!mounted) return;
    if (saved == null) return _openConnection();
    remote.connectOrWake(saved);
  }

  VoidCallback? _key(String k) => remote.isConnected ? () => remote.sendKey(k) : null;

  Future<void> _sheet(Widget Function(BuildContext) builder, {bool tall = false}) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: tall,
      showDragHandle: true,
      backgroundColor: RemoteColors.sheet,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: builder,
    );
  }

  void _launch(TvApp app) {
    Haptics.lightImpact();
    remote.launchApp(app);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text('Opening ${app.name} on the TV'),
        duration: const Duration(seconds: 2),
      ));
  }

  void _openApps() => _sheet(
        (ctx) => SizedBox(
          height: MediaQuery.sizeOf(ctx).height * 0.7,
          child: AppsTab(remote: remote),
        ),
        tall: true,
      );

  void _openNumbers() => _sheet((ctx) => _NumberPad(onKey: (k) => _key(k)?.call()));

  void _openMore() => _sheet((ctx) => _MoreKeys(
        enabled: remote.isConnected,
        onKey: (k) => _key(k)?.call(),
        onKeyboard: () {
          Navigator.pop(ctx);
          _openKeyboard();
        },
        onApps: () {
          Navigator.pop(ctx);
          _openApps();
        },
        onTools: () {
          Navigator.pop(ctx);
          _sheet((c) => ToolsSheet(onTvTools: _key(TvKey.tools)), tall: true);
        },
        onInfo: () {
          Navigator.pop(ctx);
          Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => AboutScreen(remote: remote)));
        },
      ));

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([remote, AppSettings.instance]),
      builder: (context, _) {
        final on = remote.isConnected;
        return Scaffold(
          backgroundColor: RemoteColors.background,
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 22),
              child: Column(children: [
                _header(on),
                const SizedBox(height: 10),
                _topCluster(),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    RoundKey(
                      size: 60,
                      tooltip: 'Back',
                      onPressed: _key(TvKey.back),
                      child: const Icon(Icons.undo_rounded, size: 30),
                    ),
                    ModeToggle(
                      touchpad: _touchpad,
                      onChanged: (v) => setState(() => _touchpad = v),
                    ),
                    RoundKey(
                      size: 60,
                      tooltip: 'Home',
                      onPressed: _key(TvKey.home),
                      child: const Icon(Icons.home_rounded, size: 30),
                    ),
                  ],
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    child: LayoutBuilder(builder: (context, box) {
                      final onKey = on ? remote.sendKey : null;
                      if (_touchpad) return TouchPad(onKey: onKey);
                      final size = math.min(box.maxWidth * 0.86, box.maxHeight);
                      return Center(child: Dpad(size: size, onKey: onKey));
                    }),
                  ),
                ),
                _mediaRow(),
                const SizedBox(height: 10),
                _appShortcuts(on),
                const SizedBox(height: 10),
              ]),
            ),
          ),
        );
      },
    );
  }

  /// Top left: the TV's name and connection status. Tap for connection
  /// options.
  Widget _header(bool on) {
    final status = remote.status;
    final Color dot = on
        ? Colors.greenAccent
        : status == RemoteStatus.error || status == RemoteStatus.tvOff
            ? Colors.redAccent
            : status == RemoteStatus.idle
                ? const Color(0xFF6B7380)
                : Colors.orangeAccent;
    final name = remote.tvName.isEmpty ? 'No TV connected' : remote.tvName;
    final String detail = switch (status) {
      RemoteStatus.connected => 'Connected',
      RemoteStatus.idle => remote.tvName.isEmpty ? 'Tap to connect' : 'Not connected · tap to connect',
      RemoteStatus.error => 'Connection failed · tap for options',
      RemoteStatus.tvOff => 'TV is off · press Power to turn on',
      _ => remote.message,
    };
    return Align(
      alignment: Alignment.centerLeft,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: _openConnection,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 10, 8),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(
              width: 14,
              height: 14,
              child: _busy
                  ? const CircularProgressIndicator(strokeWidth: 2, color: Colors.orangeAccent)
                  : Center(child: Icon(Icons.circle, size: 10, color: dot)),
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    Flexible(
                      child: Text(name,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.w600)),
                    ),
                    const Icon(Icons.keyboard_arrow_down_rounded,
                        color: Color(0xFF8A919C), size: 20),
                  ]),
                  Text(detail,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: on ? Colors.greenAccent : const Color(0xFF8A919C),
                          fontSize: 12)),
                ],
              ),
            ),
          ]),
        ),
      ),
    );
  }

  /// Volume pill | Power, Source, Mute, 123, More | Channel pill.
  Widget _topCluster() {
    const keySize = 56.0, gap = 10.0;
    const pillHeight = keySize * 3 + gap * 2;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PillRocker(
          height: pillHeight,
          onUp: _key(TvKey.volUp),
          onDown: _key(TvKey.volDown),
          upIcon: const Icon(Icons.add_rounded, size: 34),
          middle: const Icon(Icons.volume_up_rounded, color: RemoteColors.icon, size: 26),
          downIcon: const Icon(Icons.remove_rounded, size: 34),
        ),
        Expanded(
          child: Column(children: [
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              RoundKey(
                size: keySize,
                tooltip: 'Power',
                onPressed: _power,
                child: const Icon(Icons.power_settings_new_rounded,
                    color: RemoteColors.power, size: 28),
              ),
              const SizedBox(width: 14),
              RoundKey(
                size: keySize,
                tooltip: 'Source',
                onPressed: _key(TvKey.source),
                child: const Icon(Icons.input_rounded),
              ),
            ]),
            const SizedBox(height: gap),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              RoundKey(
                size: keySize,
                tooltip: 'Mute',
                onPressed: _key(TvKey.mute),
                child: const Icon(Icons.volume_off_rounded),
              ),
              const SizedBox(width: 14),
              RoundKey(
                size: keySize,
                tooltip: 'Numbers and colour keys',
                onPressed: remote.isConnected ? _openNumbers : null,
                child: const _NumbersGlyph(),
              ),
            ]),
            const SizedBox(height: gap),
            RoundKey(
              size: keySize,
              tooltip: 'More keys',
              onPressed: _openMore,
              child: const Row(mainAxisSize: MainAxisSize.min, children: [
                _Dot(Color(0xFF2AA7F0)),
                _Dot(Color(0xFF3D8BFF)),
                _Dot(Color(0xFF3D5BFF)),
              ]),
            ),
          ]),
        ),
        PillRocker(
          height: pillHeight,
          onUp: _key(TvKey.chUp),
          onDown: _key(TvKey.chDown),
          upIcon: const Icon(Icons.keyboard_arrow_up_rounded, size: 38),
          middle: const Text('CH'),
          downIcon: const Icon(Icons.keyboard_arrow_down_rounded, size: 38),
        ),
      ],
    );
  }

  /// Media keys: work in Netflix, YouTube and most video apps.
  Widget _mediaRow() {
    Widget media(IconData icon, String key, String tip) => IconButton(
          tooltip: tip,
          iconSize: 38,
          color: const Color(0xFFB3BAC5),
          onPressed: _key(key) == null
              ? null
              : () {
                  Haptics.lightImpact();
                  remote.sendKey(key);
                },
          icon: Icon(icon),
        );
    return Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
      media(Icons.fast_rewind_rounded, TvKey.rewind, 'Rewind'),
      media(Icons.play_arrow_rounded, TvKey.play, 'Play'),
      media(Icons.pause_rounded, TvKey.pause, 'Pause'),
      media(Icons.fast_forward_rounded, TvKey.fastForward, 'Fast forward'),
    ]);
  }

  /// Three favourite apps and a tile that opens the full app list.
  Widget _appShortcuts(bool on) {
    const preferred = ['netflix', 'youtube', 'prime video', 'disney+', 'spotify'];
    int rank(TvApp a) {
      final i = preferred.indexWhere((p) => a.name.toLowerCase().contains(p));
      return i < 0 ? preferred.length : i;
    }

    final apps = [...remote.apps]..sort((a, b) => rank(a).compareTo(rank(b)));
    final shortcuts = apps.take(3).toList();

    Widget tile({required Widget child, VoidCallback? onTap, String? tip}) => Expanded(
          child: Tooltip(
            message: tip ?? '',
            child: AspectRatio(
              aspectRatio: 1,
              child: Material(
                color: RemoteColors.fill,
                borderRadius: BorderRadius.circular(20),
                clipBehavior: Clip.antiAlias,
                child: InkWell(onTap: onTap, child: Center(child: child)),
              ),
            ),
          ),
        );

    return Row(children: [
      for (final app in shortcuts) ...[
        tile(
          tip: app.name,
          onTap: on ? () => _launch(app) : null,
          child: appLogo(app, size: 36) ??
              Padding(
                padding: const EdgeInsets.all(6),
                child: Text(
                  app.name,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: _readable(appColor(app)),
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                  ),
                ),
              ),
        ),
        const SizedBox(width: 14),
      ],
      tile(
        tip: 'All apps',
        onTap: _openApps,
        child: const _AppsGlyph(),
      ),
    ]);
  }

  /// Lightens dark brand colours so they show on the dark tiles.
  static Color _readable(Color c) {
    final hsl = HSLColor.fromColor(c);
    return hsl.lightness < 0.45 ? hsl.withLightness(0.62).toColor() : c;
  }
}

class _Dot extends StatelessWidget {
  final Color color;
  const _Dot(this.color);

  @override
  Widget build(BuildContext context) => Container(
        width: 7,
        height: 7,
        margin: const EdgeInsets.symmetric(horizontal: 2.5),
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      );
}

/// "1 2 3" over four colour dots.
class _NumbersGlyph extends StatelessWidget {
  const _NumbersGlyph();

  @override
  Widget build(BuildContext context) {
    return const Column(mainAxisSize: MainAxisSize.min, children: [
      Text('1 2 3', style: TextStyle(fontSize: 13, letterSpacing: 0.5)),
      SizedBox(height: 4),
      Row(mainAxisSize: MainAxisSize.min, children: [
        _Dot(Color(0xFFE5534B)),
        _Dot(Color(0xFF3DBB6E)),
        _Dot(Color(0xFFE0CF3C)),
        _Dot(Color(0xFF5B7FFF)),
      ]),
    ]);
  }
}

/// A 3×3 grid of coloured squares for "all apps".
class _AppsGlyph extends StatelessWidget {
  const _AppsGlyph();

  static const _colors = [
    Color(0xFF5BD46A), Color(0xFFF2C744), Color(0xFFF0923A),
    Color(0xFFE5534B), Color(0xFFB9BEC6), Color(0xFFF05A7E),
    Color(0xFFA35BE0), Color(0xFF3DA0F5), Color(0xFF52D6B0),
  ];

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 34,
      height: 34,
      child: GridView.count(
        crossAxisCount: 3,
        mainAxisSpacing: 3,
        crossAxisSpacing: 3,
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.zero,
        children: [
          for (final c in _colors)
            DecoratedBox(
              decoration:
                  BoxDecoration(color: c, borderRadius: BorderRadius.circular(2.5)),
            ),
        ],
      ),
    );
  }
}

/// Digits 0–9 and the four colour keys.
class _NumberPad extends StatelessWidget {
  final void Function(String key) onKey;

  const _NumberPad({required this.onKey});

  @override
  Widget build(BuildContext context) {
    Widget cell(Widget? child, {String? key, Color? color}) => Expanded(
          child: Padding(
            padding: const EdgeInsets.all(7),
            child: key == null
                ? const SizedBox(height: 60)
                : SizedBox(
                    height: 60,
                    child: Material(
                      color: color ?? RemoteColors.fill,
                      borderRadius: BorderRadius.circular(22),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(22),
                        onTap: () {
                          Haptics.lightImpact();
                          onKey(key);
                        },
                        child: Center(child: child),
                      ),
                    ),
                  ),
          ),
        );

    Widget digit(int n) => cell(
          Text('$n', style: const TextStyle(color: Colors.white, fontSize: 24)),
          key: TvKey.digit(n),
        );

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            digit(1), digit(2), digit(3),
            cell(null, key: TvKey.red, color: const Color(0xFFE85A57)),
          ]),
          Row(children: [
            digit(4), digit(5), digit(6),
            cell(null, key: TvKey.green, color: const Color(0xFF3DBB75)),
          ]),
          Row(children: [
            digit(7), digit(8), digit(9),
            cell(null, key: TvKey.yellow, color: const Color(0xFFE0CF3C)),
          ]),
          Row(children: [
            cell(null), digit(0), cell(null),
            cell(null, key: TvKey.blue, color: const Color(0xFF5B7FEF)),
          ]),
        ]),
      ),
    );
  }
}

/// Less-used keys: Keyboard, Apps, Menu, Guide, Info (about the app) and
/// Tools (theme and other settings).
class _MoreKeys extends StatelessWidget {
  final bool enabled;
  final void Function(String key) onKey;
  final VoidCallback onKeyboard;
  final VoidCallback onApps;
  final VoidCallback onInfo;
  final VoidCallback onTools;

  const _MoreKeys({
    required this.onTools,
    required this.enabled,
    required this.onKey,
    required this.onKeyboard,
    required this.onApps,
    required this.onInfo,
  });

  @override
  Widget build(BuildContext context) {
    Widget item(String label, Widget glyph, VoidCallback? onTap) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            RoundKey(size: 62, onPressed: onTap, child: glyph),
            const SizedBox(height: 6),
            Text(label, style: const TextStyle(color: Color(0xFF8A919C), fontSize: 12)),
          ],
        );
    VoidCallback? send(String k) => enabled ? () => onKey(k) : null;

    final items = [
      item('Keyboard', const Icon(Icons.keyboard_rounded), enabled ? onKeyboard : null),
      item('Apps', const Icon(Icons.apps_rounded), onApps),
      item('Menu', const Text('MENU'), send(TvKey.menu)),
      item('Guide', const Text('GUIDE'), send(TvKey.guide)),
      item('Info', const Icon(Icons.info_outline_rounded), onInfo),
      item('Tools', const Icon(Icons.tune_rounded), onTools),
    ];

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
        child: GridView.count(
          crossAxisCount: 3,
          shrinkWrap: true,
          mainAxisSpacing: 14,
          childAspectRatio: 0.85,
          physics: const NeverScrollableScrollPhysics(),
          children: items,
        ),
      ),
    );
  }
}
