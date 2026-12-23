import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models.dart';
import 'brand_remote.dart';
import 'storage.dart';

/// Talks to an LG webOS TV over its SSAP WebSocket.
///
/// Ports: newer firmware only accepts wss://IP:3001 (self-signed certificate,
/// trusted for the TV's IP only); older sets use ws://IP:3000. Pairing sends a
/// "register" request; the TV shows a prompt and, once accepted, returns a
/// client key that later connections reuse without a prompt.
///
/// Buttons go over a second "pointer input" socket the TV hands out.
class LgRemote extends BrandRemote {
  LgRemote() {
    apps = _fallbackApps;
  }

  @override
  TvBrand get brand => TvBrand.lg;

  static const _openTimeout = Duration(seconds: 8);
  static const _promptWindow = Duration(seconds: 60);
  static const _maxReconnects = 6;

  WebSocket? _socket;
  WebSocket? _pointer;
  int _session = 0;
  int _nextId = 1;
  String _ip = '';
  int _port = 3001;
  String _clientKey = '';
  String _mac = '';
  final Map<String, Completer<Map<String, dynamic>>> _pending = {};

  @override
  String get ip => _ip;
  @override
  int get port => _port;

  static const _fallbackApps = [
    TvApp(id: 'netflix', name: 'Netflix'),
    TvApp(id: 'youtube.leanback.v4', name: 'YouTube'),
    TvApp(id: 'amazon', name: 'Prime Video'),
    TvApp(id: 'com.disney.disneyplus-prod', name: 'Disney+'),
    TvApp(id: 'spotify-beehive', name: 'Spotify'),
    TvApp(id: 'com.apple.appletv', name: 'Apple TV'),
    TvApp(id: 'com.webos.app.browser', name: 'Web Browser'),
  ];

  /// App key name → LG pointer-socket button name.
  static const _buttons = {
    'KEY_UP': 'UP',
    'KEY_DOWN': 'DOWN',
    'KEY_LEFT': 'LEFT',
    'KEY_RIGHT': 'RIGHT',
    'KEY_ENTER': 'ENTER',
    'KEY_RETURN': 'BACK',
    'KEY_HOME': 'HOME',
    'KEY_MENU': 'MENU',
    'KEY_EXIT': 'EXIT',
    'KEY_INFO': 'INFO',
    'KEY_GUIDE': 'GUIDE',
    'KEY_TOOLS': 'QMENU',
    'KEY_VOLUP': 'VOLUMEUP',
    'KEY_VOLDOWN': 'VOLUMEDOWN',
    'KEY_MUTE': 'MUTE',
    'KEY_CHUP': 'CHANNELUP',
    'KEY_CHDOWN': 'CHANNELDOWN',
    'KEY_PLAY': 'PLAY',
    'KEY_PAUSE': 'PAUSE',
    'KEY_STOP': 'STOP',
    'KEY_REWIND': 'REWIND',
    'KEY_FF': 'FASTFORWARD',
    'KEY_RED': 'RED',
    'KEY_GREEN': 'GREEN',
    'KEY_YELLOW': 'YELLOW',
    'KEY_CYAN': 'BLUE',
  };

  @override
  Future<void> connectSaved(SavedTv tv) => _connect(
      ip: tv.ip,
      name: tv.name,
      clientKey: tv.token,
      port: tv.port == 3000 || tv.port == 3001 ? tv.port : null,
      mac: tv.mac);

  @override
  Future<void> connectDevice(TvDevice tv) =>
      _connect(ip: tv.ip, name: tv.name, mac: tv.mac);

  Future<void> _connect({
    required String ip,
    required String name,
    String clientKey = '',
    int? port,
    String mac = '',
  }) async {
    _close();
    final session = ++_session;
    _ip = ip;
    _clientKey = clientKey;
    _mac = mac;
    tvName = name;
    powerPressedAt = null;
    final ports = port == null ? [3001, 3000] : [port, port == 3001 ? 3000 : 3001];
    logLine('Connecting to $name at $ip (ports ${ports.join(' then ')}'
        '${clientKey.isNotEmpty ? ', saved key' : ''})');
    setStatus(RemoteStatus.connecting, 'Connecting to $name…');

    for (final p in ports) {
      if (session != _session) return;
      final result = await _attempt(session, p);
      if (session != _session) return;
      if (result == null) return; // connected
      if (result == 'denied') {
        fail('The TV did not allow this phone. Try again and choose Accept/Yes '
            'on the TV.');
        return;
      }
      logLine('Port $p: $result');
    }
    fail('Could not reach the LG TV at $ip. Check it is on and on the same Wi-Fi. '
        'If it is off, tap Reconnect to switch it on.');
  }

  /// One connection on one port. Returns null when connected, otherwise why
  /// it failed ('denied', 'unreachable', 'no answer').
  Future<String?> _attempt(int session, int port) async {
    final scheme = port == 3001 ? 'wss' : 'ws';
    final WebSocket ws;
    try {
      final client = HttpClient()..badCertificateCallback = (c, host, p) => host == _ip;
      ws = await WebSocket.connect('$scheme://$_ip:$port/', customClient: client)
          .timeout(_openTimeout);
    } catch (e) {
      return 'unreachable (${e.runtimeType})';
    }
    if (session != _session) {
      ws.close();
      return null;
    }
    _socket = ws;
    _port = port;
    final registered = Completer<String?>();

    ws.listen(
      (data) => _onMessage(session, data, registered),
      onDone: () {
        if (!registered.isCompleted) {
          registered.complete('closed by the TV');
        } else if (_socket == ws && session == _session) {
          _onDropped(session);
        }
      },
      onError: (_) {
        if (!registered.isCompleted) registered.complete('connection error');
      },
      cancelOnError: true,
    );

    final payload = jsonDecode(jsonEncode(_registerPayload)) as Map<String, dynamic>;
    if (_clientKey.isNotEmpty) payload['client-key'] = _clientKey;
    ws.add(jsonEncode({'type': 'register', 'id': 'register_0', 'payload': payload}));

    final result = await registered.future
        .timeout(_promptWindow, onTimeout: () => 'no answer to the prompt');
    if (session != _session) return null;
    if (result != null) {
      _socket = null;
      ws.close();
      return result;
    }
    logLine('Connected on port $port');
    await _openPointerSocket(session);
    if (_mac.isEmpty) _mac = await _readMac();
    await Storage.save(SavedTv(
        ip: _ip,
        brand: TvBrand.lg,
        token: _clientKey,
        port: _port,
        name: tvName,
        mac: _mac));
    setStatus(RemoteStatus.connected, 'Connected to $tvName');
    _subscribeKeyboard();
    return null;
  }

  void _onMessage(int session, dynamic data, Completer<String?> registered) {
    if (session != _session || data is! String) return;
    final Map<String, dynamic> msg;
    try {
      msg = jsonDecode(data) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    final type = msg['type'];
    final id = msg['id']?.toString();
    final payload = (msg['payload'] as Map?)?.cast<String, dynamic>() ?? {};

    if (id == 'register_0') {
      if (type == 'registered') {
        final key = payload['client-key'];
        if (key != null) _clientKey = key.toString();
        if (!registered.isCompleted) registered.complete(null);
      } else if (type == 'response' && payload['pairingType'] == 'PROMPT') {
        logLine('TV is showing the pairing prompt');
        setStatus(RemoteStatus.waitingForApproval,
            'Look at your TV and accept the request from this phone.');
      } else if (type == 'error') {
        logLine('TV error: ${msg['error']}');
        if (!registered.isCompleted) registered.complete('denied');
      }
      return;
    }

    // Keyboard subscription: the TV reports when a text box takes focus.
    if (id == 'keyboard') {
      final focus = (payload['currentWidget'] as Map?)?['focus'];
      if (focus is bool && focus != tvWantsText) {
        tvWantsText = focus;
        if (focus) logLine('TV text box is waiting for input');
        notifyListeners();
      }
      return;
    }

    final pending = id == null ? null : _pending.remove(id);
    if (pending != null && !pending.isCompleted) {
      pending.complete(type == 'error' ? {'error': msg['error']} : payload);
    }
  }

  /// Send an SSAP request and wait for its answer (null on timeout).
  Future<Map<String, dynamic>?> _request(String uri,
      [Map<String, dynamic>? payload, Duration timeout = const Duration(seconds: 5)]) async {
    final ws = _socket;
    if (ws == null) return null;
    final id = 'req_${_nextId++}';
    final done = _pending[id] = Completer<Map<String, dynamic>>();
    ws.add(jsonEncode({
      'type': 'request',
      'id': id,
      'uri': uri,
      'payload': ?payload,
    }));
    try {
      return await done.future.timeout(timeout);
    } catch (_) {
      _pending.remove(id);
      return null;
    }
  }

  void _subscribeKeyboard() {
    _socket?.add(jsonEncode({
      'type': 'subscribe',
      'id': 'keyboard',
      'uri': 'ssap://com.webos.service.ime/registerRemoteKeyboard',
    }));
  }

  Future<void> _openPointerSocket(int session) async {
    final res = await _request('ssap://com.webos.service.networkinput/getPointerInputSocket');
    final path = res?['socketPath']?.toString();
    if (path == null || session != _session) {
      logLine('TV gave no button socket; using direct commands only');
      return;
    }
    try {
      final client = HttpClient()..badCertificateCallback = (c, host, p) => host == _ip;
      _pointer = await WebSocket.connect(path, customClient: client).timeout(_openTimeout);
      _pointer!.listen((_) {}, onDone: () => _pointer = null, cancelOnError: true);
    } catch (e) {
      logLine('Could not open the button socket: ${e.runtimeType}');
    }
  }

  Future<String> _readMac() async {
    final res = await _request('ssap://com.webos.service.connectionmanager/getinfo');
    final wired = (res?['wiredInfo'] as Map?)?['macAddress'];
    final wifi = (res?['wifiInfo'] as Map?)?['macAddress'];
    return (wifi ?? wired ?? '').toString();
  }

  Future<void> _onDropped(int session) async {
    _socket = null;
    _pointer?.close();
    _pointer = null;
    if (droppedBecausePowerOff()) return;
    logLine('Connection dropped');
    for (var i = 1; i <= _maxReconnects; i++) {
      if (session != _session) return;
      setStatus(RemoteStatus.reconnecting, 'Reconnecting ($i/$_maxReconnects)…');
      await Future.delayed(Duration(seconds: i < 3 ? i * 2 : 6));
      if (session != _session) return;
      if (await _attempt(session, _port) == null) return;
    }
    if (session == _session) {
      fail('Lost the connection to the TV. It may have been switched off: '
          'tap Reconnect to switch it back on.');
    }
  }

  @override
  void sendKey(String key) {
    if (!isConnected) return;
    if (key == TvKey.power) {
      powerPressedAt = DateTime.now();
      _request('ssap://system/turnOff');
      logLine('Sent power off');
      return;
    }
    if (key == TvKey.source) {
      _request('ssap://system.launcher/launch', {'id': 'com.webos.app.inputpicker'});
      logLine('Opened inputs');
      return;
    }
    final digit = RegExp(r'^KEY_(\d)$').firstMatch(key)?.group(1);
    final button = digit ?? _buttons[key];
    if (button == null) {
      logLine('$key has no LG equivalent');
      return;
    }
    final pointer = _pointer;
    if (pointer != null) {
      pointer.add('type:button\nname:$button\n\n');
      logLine('Sent $button');
    } else if (key == TvKey.volUp || key == TvKey.volDown) {
      _request(key == TvKey.volUp ? 'ssap://audio/volumeUp' : 'ssap://audio/volumeDown');
      logLine('Sent $button');
    } else {
      logLine('Button socket not open; $button not sent');
    }
  }

  @override
  void requestApps() {
    if (!isConnected) return;
    loadingApps = true;
    notifyListeners();
    _request('ssap://com.webos.applicationManager/listApps').then((res) {
      final list = res?['apps'];
      if (list is List && list.isNotEmpty) {
        apps = [
          for (final a in list.whereType<Map>())
            if (a['id'] != null && a['visible'] != false)
              TvApp(id: a['id'].toString(), name: (a['title'] ?? a['id']).toString()),
        ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
        appsFromTv = true;
        logLine('TV listed ${apps.length} apps');
      } else {
        logLine('TV did not list its apps; showing common apps');
      }
      loadingApps = false;
      notifyListeners();
    });
  }

  @override
  Future<void> launchApp(TvApp app) async {
    final res = await _request('ssap://system.launcher/launch', {'id': app.id});
    logLine(res == null || res.containsKey('error')
        ? 'Could not open ${app.name}'
        : 'Opened ${app.name}');
  }

  @override
  void sendText(String text) {
    if (text.isEmpty) return;
    _request('ssap://com.webos.service.ime/insertText', {'text': text, 'replace': 0});
    logLine('Sent text (${text.length} chars)');
  }

  @override
  void endText() {
    _request('ssap://com.webos.service.ime/sendEnterKey');
  }

  @override
  Future<bool> isReachable(String ip) async {
    for (final p in [3001, 3000]) {
      try {
        final s = await Socket.connect(ip, p, timeout: const Duration(milliseconds: 1500));
        s.destroy();
        return true;
      } catch (_) {}
    }
    return false;
  }

  @override
  String get wakeHelp => 'The TV did not turn on. On the TV, turn on '
      'Settings → General → Devices → TV Management → Turn on via Wi-Fi '
      '(on some models: Mobile TV On), then try again.';

  void _close() {
    for (final c in _pending.values) {
      if (!c.isCompleted) c.complete({'error': 'closed'});
    }
    _pending.clear();
    final ws = _socket;
    _socket = null;
    ws?.close();
    _pointer?.close();
    _pointer = null;
    tvWantsText = false;
  }

  @override
  void disconnect() {
    _session++;
    _close();
    logLine('Disconnected');
    setStatus(RemoteStatus.idle);
  }

  @override
  void dispose() {
    _session++;
    _close();
    super.dispose();
  }

  /// The pairing manifest LG's own Connect SDK sends (signed by LG). The TV
  /// grants the permissions listed here once the user accepts the prompt.
  static const _registerPayload = {
    'forcePairing': false,
    'pairingType': 'PROMPT',
    'manifest': {
      'manifestVersion': 1,
      'appVersion': '1.1',
      'signed': {
        'created': '20140509',
        'appId': 'com.lge.test',
        'vendorId': 'com.lge',
        'localizedAppNames': {
          '': 'LG Remote App',
          'ko-KR': '리모컨 앱',
          'zxx-XX': 'ЛГ Rэмotэ AПП',
        },
        'localizedVendorNames': {'': 'LG Electronics'},
        'permissions': [
          'TEST_SECURE',
          'CONTROL_INPUT_TEXT',
          'CONTROL_MOUSE_AND_KEYBOARD',
          'READ_INSTALLED_APPS',
          'READ_LGE_SDX',
          'READ_NOTIFICATIONS',
          'SEARCH',
          'WRITE_SETTINGS',
          'WRITE_NOTIFICATION_ALERT',
          'CONTROL_POWER',
          'READ_CURRENT_CHANNEL',
          'READ_RUNNING_APPS',
          'READ_UPDATE_INFO',
          'UPDATE_FROM_REMOTE_APP',
          'READ_LGE_TV_INPUT_EVENTS',
          'READ_TV_CURRENT_TIME',
        ],
        'serial': '2f930e2d2cfe083771f68e4fe7bb07',
      },
      'permissions': [
        'LAUNCH',
        'LAUNCH_WEBAPP',
        'APP_TO_APP',
        'CLOSE',
        'TEST_OPEN',
        'TEST_PROTECTED',
        'CONTROL_AUDIO',
        'CONTROL_DISPLAY',
        'CONTROL_INPUT_JOYSTICK',
        'CONTROL_INPUT_MEDIA_RECORDING',
        'CONTROL_INPUT_MEDIA_PLAYBACK',
        'CONTROL_INPUT_TV',
        'CONTROL_POWER',
        'READ_APP_STATUS',
        'READ_CURRENT_CHANNEL',
        'READ_INPUT_DEVICE_LIST',
        'READ_NETWORK_STATE',
        'READ_RUNNING_APPS',
        'READ_TV_CHANNEL_LIST',
        'WRITE_NOTIFICATION_TOAST',
        'READ_POWER_STATE',
        'READ_COUNTRY_INFO',
        'READ_SETTINGS',
        'CONTROL_TV_SCREEN',
        'CONTROL_TV_STANBY',
        'CONTROL_FAVORITE_GROUP',
        'CONTROL_USER_INFO',
        'CHECK_BLUETOOTH_DEVICE',
        'CONTROL_BLUETOOTH',
        'CONTROL_TIMER_INFO',
        'STB_INTERNAL_CONNECTION',
        'CONTROL_RECORDING',
        'READ_RECORDING_STATE',
        'WRITE_RECORDING_LIST',
        'READ_RECORDING_LIST',
        'READ_RECORDING_SCHEDULE',
        'WRITE_RECORDING_SCHEDULE',
        'READ_STORAGE_DEVICE_LIST',
        'READ_TV_PROGRAM_INFO',
        'CONTROL_BOX_CHANNEL',
        'READ_TV_ACR_AUTH_TOKEN',
        'READ_TV_CONTENT_STATE',
        'READ_TV_CURRENT_TIME',
        'ADD_LAUNCHER_CHANNEL',
        'SET_CHANNEL_SKIP',
        'RELEASE_CHANNEL_SKIP',
        'CONTROL_CHANNEL_BLOCK',
        'DELETE_SELECT_CHANNEL',
        'CONTROL_CHANNEL_GROUP',
        'SCAN_TV_CHANNELS',
        'CONTROL_TV_POWER',
        'CONTROL_WOL',
      ],
      'signatures': [
        {
          'signatureVersion': 1,
          'signature':
              'eyJhbGdvcml0aG0iOiJSU0EtU0hBMjU2Iiwia2V5SWQiOiJ0ZXN0LXNpZ25pbmctY2VydCIsInNpZ25hdHVyZVZlcnNpb24iOjF9.hrVRgjCwXVvE2OOSpDZ58hR+59aFNwYDyjQgKk3auukd7pcegmE2CzPCa0bJ0ZsRAcKkCTJrWo5iDzNhMBWRyaMOv5zWSrthlf7G128qvIlpMT0YNY+n/FaOHE73uLrS/g7swl3/qH/BGFG2Hu4RlL48eb3lLKqTt2xKHdCs6Cd4RMfJPYnzgvI4BNrFUKsjkcu+WD4OO2A27Pq1n50cMchmcaXadJhGrOqH5YmHdOCj5NSHzJYrsW0HPlpuAx/ECMeIZYDh6RMqaFM2DXzdKX9NmmyqzJ3o/0lkk/N97gfVRLW5hA29yeAwaCViZNCP8iC9aO0q9fQojoa7NQnAtw==',
        },
      ],
    },
  };
}
