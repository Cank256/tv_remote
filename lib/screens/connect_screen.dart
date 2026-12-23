import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../services/app_settings.dart';
import '../services/samsung_remote.dart';
import '../services/storage.dart';
import '../services/tv_scanner.dart';
import '../widgets/remote_controls.dart';

/// Connection options in a half-height sheet that slides up over the remote:
/// the current status, Reconnect / Turn on TV for the saved TV, New connection
/// (scans the Wi-Fi and lists the TVs found) and Reset TV connections.
/// Closes itself once connected.
class ConnectionSheet extends StatefulWidget {
  final SamsungRemote remote;

  const ConnectionSheet({super.key, required this.remote});

  /// Opens the sheet; completes when it closes.
  static Future<void> show(BuildContext context, SamsungRemote remote) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      backgroundColor: RemoteColors.sheet,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (_) => ConnectionSheet(remote: remote),
    );
  }

  @override
  State<ConnectionSheet> createState() => _ConnectionSheetState();
}

class _ConnectionSheetState extends State<ConnectionSheet> {
  static const _muted = Color(0xFF8A919C);

  final _scanner = TvScanner();
  final List<TvDevice> _found = [];
  SavedTv? _saved;
  bool _scanning = false;
  bool _scanned = false; // a scan has run (show the list section)
  double _progress = 0;
  bool _closing = false;

  SamsungRemote get remote => widget.remote;

  bool get _busy => const {
        RemoteStatus.connecting,
        RemoteStatus.waitingForApproval,
        RemoteStatus.reconnecting,
        RemoteStatus.waking,
      }.contains(remote.status);

  bool get _canWake => _saved != null && _saved!.mac.isNotEmpty;

  @override
  void initState() {
    super.initState();
    remote.addListener(_onRemoteChanged);
    _init();
  }

  Future<void> _init() async {
    final saved = await Storage.load();
    if (!mounted) return;
    setState(() => _saved = saved);
    // First setup: look for TVs straight away.
    if (saved == null && !_busy) _newConnection();
  }

  /// Close once a connection is made (e.g. after picking a TV).
  void _onRemoteChanged() {
    if (remote.status == RemoteStatus.connected && !_closing && mounted) {
      _closing = true;
      Navigator.of(context).maybePop();
    }
  }

  @override
  void dispose() {
    remote.removeListener(_onRemoteChanged);
    _scanner.cancel();
    super.dispose();
  }

  /// Scan the Wi-Fi for TVs: the usual addresses first, then the whole
  /// network if nothing turned up.
  Future<void> _newConnection() async {
    setState(() {
      _scanning = true;
      _scanned = true;
      _progress = 0;
      _found.clear();
    });
    for (final quick in [true, false]) {
      final results = await _scanner.scan(
        hosts: quick ? TvScanner.commonHosts : null,
        onFound: (tv) {
          if (!mounted) return;
          setState(() {
            if (!_found.any((t) => t.ip == tv.ip)) _found.add(tv);
          });
        },
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
        log: (m) => debugPrint('[scan] $m'),
      );
      if (!mounted) return;
      if (results.isNotEmpty) break;
    }
    if (mounted) setState(() => _scanning = false);
  }

  void _connectSaved(SavedTv s) {
    remote.connect(ip: s.ip, name: s.name, token: s.token, port: s.port, mac: s.mac);
  }

  void _connectTv(TvDevice tv) {
    final s = _saved;
    if (s != null && s.ip == tv.ip) {
      _connectSaved(s); // reuse the pairing, no popup on the TV
    } else {
      remote.connect(ip: tv.ip, name: tv.name, tokenAuth: tv.tokenAuth, mac: tv.mac);
    }
  }

  /// Forget the saved TV and its pairing; the next connection starts fresh.
  Future<void> _reset() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reset TV connections?'),
        content: const Text('The app forgets the saved TV and its pairing. '
            'Next time you connect, accept the request on the TV again.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Reset')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    remote.disconnect();
    await Storage.clear();
    if (!mounted) return;
    setState(() => _saved = null);
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('TV connections reset')));
    _newConnection();
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.5,
      minChildSize: 0.3,
      maxChildSize: 0.9,
      builder: (context, scroll) => ListenableBuilder(
        listenable: remote,
        builder: (context, _) => ListView(
          controller: scroll,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
          children: _content(context),
        ),
      ),
    );
  }

  List<Widget> _content(BuildContext context) {
    final connected = remote.isConnected;
    return [
      Text('Connection',
          style: Theme.of(context)
              .textTheme
              .headlineSmall
              ?.copyWith(fontWeight: FontWeight.w600)),
      const SizedBox(height: 14),
      _statusCard(context),

      if (connected)
        _wideButton(
          icon: Icons.link_off_rounded,
          label: 'Disconnect',
          onPressed: () {
            remote.disconnect();
            Navigator.of(context).maybePop();
          },
        ),

      // Saved TV, not connected: reconnect or switch it on.
      if (_saved != null && !_busy && !connected) ...[
        _wideButton(
          icon: Icons.tv_rounded,
          label: 'Reconnect to ${_saved!.name}',
          primary: true,
          onPressed: () => _connectSaved(_saved!),
        ),
        if (_canWake) ...[
          const SizedBox(height: 10),
          _wideButton(
            icon: Icons.power_settings_new_rounded,
            label: 'Turn on TV',
            color: remote.status == RemoteStatus.tvOff ? Colors.green.shade700 : null,
            onPressed: () => remote.powerOn(_saved!),
          ),
        ],
      ],

      const SizedBox(height: 10),
      _wideButton(
        icon: Icons.add_rounded,
        label: 'New connection',
        primary: _saved == null && !connected,
        onPressed: _busy || _scanning ? null : _newConnection,
      ),

      if (_scanned) ...[
        const SizedBox(height: 22),
        Row(children: [
          Text('Available TVs', style: Theme.of(context).textTheme.titleMedium),
          const Spacer(),
          if (_scanning)
            const SizedBox(
                width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
        ]),
        const SizedBox(height: 8),
        if (_scanning && _found.isEmpty) ...[
          LinearProgressIndicator(value: _progress == 0 ? null : _progress),
          const SizedBox(height: 8),
          const Text('Looking for TVs on your Wi-Fi…', style: TextStyle(color: _muted)),
        ],
        for (final tv in _found)
          Card(
            color: RemoteColors.fill,
            child: ListTile(
              leading: const Icon(Icons.tv_rounded, size: 30),
              title: Text(tv.name),
              subtitle: Text('${tv.model} · ${tv.ip}'),
              trailing: remote.isConnected && remote.ip == tv.ip
                  ? const Icon(Icons.check_circle_rounded, color: Colors.greenAccent)
                  : const Icon(Icons.chevron_right_rounded),
              enabled: !_busy,
              onTap: () {
                Haptics.lightImpact();
                _connectTv(tv);
              },
            ),
          ),
        if (!_scanning && _found.isEmpty)
          const Text(
              'No TVs found. Make sure the TV is on and on the same Wi-Fi as this '
              'phone, then tap New connection again.',
              style: TextStyle(color: _muted)),
      ],

      if (_saved != null) ...[
        const SizedBox(height: 18),
        Center(
          child: TextButton.icon(
            onPressed: _busy ? null : _reset,
            icon: const Icon(Icons.restart_alt_rounded, size: 20),
            label: const Text('Reset TV connections'),
            style: TextButton.styleFrom(foregroundColor: Colors.redAccent),
          ),
        ),
      ],
    ];
  }

  Widget _wideButton({
    required IconData icon,
    required String label,
    VoidCallback? onPressed,
    bool primary = false,
    Color? color,
  }) {
    return SizedBox(
      height: 52,
      child: FilledButton.icon(
        style: FilledButton.styleFrom(
          backgroundColor: color ?? (primary ? RemoteColors.accent : RemoteColors.fill),
          foregroundColor: Colors.white,
          shape: const StadiumBorder(),
        ),
        onPressed: onPressed == null
            ? null
            : () {
                Haptics.lightImpact();
                onPressed();
              },
        icon: Icon(icon),
        label: Text(label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
      ),
    );
  }

  Widget _statusCard(BuildContext context) {
    final status = remote.status;
    final isError = status == RemoteStatus.error;
    final connected = remote.isConnected;
    final color = isError
        ? Theme.of(context).colorScheme.error
        : connected
            ? Colors.greenAccent
            : status == RemoteStatus.idle
                ? _muted
                : RemoteColors.accent;
    final text = status == RemoteStatus.idle
        ? (_saved == null ? 'No TV set up yet. Pick your TV below.' : 'Not connected')
        : remote.message;
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(children: [
        if (_busy)
          const SizedBox(
              width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5))
        else
          Icon(
              isError
                  ? Icons.error_outline_rounded
                  : status == RemoteStatus.tvOff
                      ? Icons.power_settings_new_rounded
                      : connected
                          ? Icons.check_circle_outline_rounded
                          : Icons.tv_off_rounded,
              color: color),
        const SizedBox(width: 12),
        Expanded(
          child: Text(text, style: TextStyle(color: color, fontWeight: FontWeight.w600)),
        ),
        if (_busy) TextButton(onPressed: remote.disconnect, child: const Text('Cancel')),
      ]),
    );
  }
}
