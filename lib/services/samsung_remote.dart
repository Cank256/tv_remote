import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models.dart';
import 'storage.dart';
import 'tv_scanner.dart';
import 'wake_on_lan.dart';

enum RemoteStatus {
  idle,
  connecting,
  waitingForApproval,
  connected,
  reconnecting,
  waking, // sending Wake-on-LAN and waiting for the TV to come up
  tvOff, // the user switched the TV off with the Power key
  error,
}

/// How one connection attempt on one port ended.
enum _Outcome { connected, refused, noAnswer, unreachable, cancelled }

/// Talks to a Samsung Tizen TV over its remote-control WebSocket.
///
/// Ports: 8001 is plain ws://. 8002 is wss:// with a self-signed
/// certificate, which we accept for the TV's IP only. 2018+ TVs that report
/// TokenAuthSupport pair on 8002, so that port is tried first for them.
///
/// Pairing: the TV either holds the socket open while its "Allow?" popup
/// shows and then sends ms.channel.connect, or answers
/// ms.channel.unauthorized and closes, and is then retried. Both are handled.
class SamsungRemote extends ChangeNotifier {
  static const appName = 'SmartRemote';
  static const _openTimeout = Duration(seconds: 8);
  static const _approvalWindow = Duration(seconds: 40);
  static const _tokenWindow = Duration(seconds: 8);
  /// After a drop the TV's remote service can stay silent for a minute or
  /// more while the TV itself still answers; 8 tries span about 1.5 minutes.
  static const _maxReconnects = 8;

  RemoteStatus status = RemoteStatus.idle;
  String message = '';
  String? errorMessage;
  String tvName = '';
  final List<String> log = [];

  WebSocket? _socket;
  int _session = 0; // bumped on every connect/disconnect to drop stale callbacks
  String _ip = '';
  String _token = '';
  int _port = 8002;
  String _mac = '';

  /// When the user last pressed Power while connected. A drop shortly after
  /// means the TV switched off, not a network problem.
  DateTime? _powerPressedAt;
  // TVs can keep their network up for a while after switching off.
  static const _powerOffWindow = Duration(seconds: 90);
  static const _wakeTimeout = Duration(seconds: 45);

  bool get isConnected => status == RemoteStatus.connected;

  /// Apps to show on the Apps tab: the TV's own list once it answers,
  /// otherwise a built-in list of common streaming apps.
  List<TvApp> apps = TvApp.fallback;
  bool appsFromTv = false;
  bool loadingApps = false;

  /// True while a text box on the TV is waiting for input (the TV sends
  /// ms.remote.imeStart / imeEnd).
  bool tvWantsText = false;

  void _log(String line) {
    final t = DateTime.now();
    final stamp =
        '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:${t.second.toString().padLeft(2, '0')}';
    log.add('$stamp  $line');
    if (log.length > 300) log.removeAt(0);
    debugPrint('[remote] $line');
    notifyListeners();
  }

  void _set(RemoteStatus s, [String msg = '']) {
    status = s;
    message = msg;
    if (s != RemoteStatus.error) errorMessage = null;
    notifyListeners();
  }

  void _fail(String error) {
    errorMessage = error;
    _set(RemoteStatus.error, error);
    _log('ERROR: $error');
  }

  /// Connect to a TV. [token] and [port] come from a saved pairing, if any.
  Future<void> connect({
    required String ip,
    String name = 'Samsung TV',
    String token = '',
    int? port,
    bool tokenAuth = true,
    String mac = '',
  }) async {
    _closeSocket();
    final session = ++_session;
    _ip = ip;
    _token = token;
    _mac = mac;
    _powerPressedAt = null;
    tvName = name;

    final List<int> ports;
    if (port != null) {
      ports = [port, port == 8002 ? 8001 : 8002];
    } else {
      ports = tokenAuth ? [8002, 8001] : [8001, 8002];
    }
    _log('Connecting to $name at $ip (ports ${ports.join(' then ')}'
        '${token.isNotEmpty ? ', saved token' : ''})');
    _set(RemoteStatus.connecting, 'Connecting to $name…');

    String? lastProblem;
    for (var i = 0; i < ports.length; i++) {
      final p = ports[i];
      final isLast = i == ports.length - 1;
      final outcome = await _pairOnPort(session, p, isLast: isLast);
      if (session != _session) return; // superseded
      switch (outcome) {
        case _Outcome.connected:
          return;
        case _Outcome.cancelled:
          return;
        case _Outcome.noAnswer:
          // The TV held the connection but nobody answered its popup.
          _fail('The TV did not answer. When the popup appears on the TV, '
              'press Allow, then tap Connect again.');
          return;
        case _Outcome.refused:
          lastProblem = 'refused';
          _log('Port $p refused the connection');
        case _Outcome.unreachable:
          lastProblem ??= 'unreachable';
          _log('Port $p unreachable');
      }
    }

    if (lastProblem == 'refused') {
      _fail('The TV refused this phone and showed no popup. On the TV open '
          'Settings → General → External Device Manager → Device Connection '
          'Manager: set Access Notification to Always and remove this phone '
          'from Device List. If that does not help, unplug the TV for a minute.');
    } else {
      _fail(WakeOnLan.isValidMac(_mac)
          ? 'Could not reach the TV at $ip. If it is off, tap Turn on TV.'
          : 'Could not reach the TV at $ip. Check it is on and on the same Wi-Fi.');
    }
  }

  /// Try to pair on one port. Retries the "unauthorized then close" pattern a
  /// few times (all the way to the approval window on the last port).
  Future<_Outcome> _pairOnPort(int session, int port, {required bool isLast}) async {
    final deadline = DateTime.now().add(_approvalWindow);
    var refusals = 0;
    while (true) {
      if (session != _session) return _Outcome.cancelled;
      final remaining = deadline.difference(DateTime.now());
      if (remaining <= Duration.zero) return refusals > 0 ? _Outcome.refused : _Outcome.noAnswer;

      final wait = _token.isNotEmpty && refusals == 0 ? _tokenWindow : remaining;
      final outcome = await _attempt(session, port, wait);
      if (outcome != _Outcome.refused) {
        // With a saved token, silence means the token wasn't accepted; let the
        // next attempt wait for the popup instead.
        if (outcome == _Outcome.noAnswer && _token.isNotEmpty && refusals == 0) {
          _log('Saved token got no answer; asking the TV to pair again');
          _token = '';
          continue;
        }
        return outcome;
      }
      refusals++;
      if (!isLast && refusals >= 3) return _Outcome.refused;
      await Future.delayed(const Duration(milliseconds: 1500));
    }
  }

  String _url(int port) {
    final scheme = port == 8002 ? 'wss' : 'ws';
    final name = base64.encode(utf8.encode(appName));
    final token = _token.isNotEmpty ? '&token=$_token' : '';
    return '$scheme://$_ip:$port/api/v2/channels/samsung.remote.control?name=$name$token';
  }

  /// One socket: open it and wait up to [wait] for the TV's verdict.
  Future<_Outcome> _attempt(int session, int port, Duration wait) async {
    final url = _url(port);
    _log('Opening ${url.replaceAll(RegExp(r'token=[^&]+'), 'token=***')}');

    final WebSocket ws;
    try {
      final client = HttpClient()
        // The TV's wss certificate is self-signed: trust it for the TV only.
        ..badCertificateCallback = (cert, host, p) => host == _ip;
      ws = await WebSocket.connect(url, customClient: client).timeout(_openTimeout);
    } catch (e) {
      _log('Could not open port $port: ${e.runtimeType}');
      return _Outcome.unreachable;
    }
    if (session != _session) {
      ws.close();
      return _Outcome.cancelled;
    }
    _log('Port $port open; waiting for the TV');
    _set(RemoteStatus.waitingForApproval,
        'Look at your TV: if a popup asks to allow "$appName", press Allow.');

    final done = Completer<_Outcome>();
    var sawUnauthorized = false;
    final timer = Timer(wait, () {
      if (!done.isCompleted) done.complete(_Outcome.noAnswer);
    });

    ws.listen(
      (data) {
        if (session != _session) return;
        Map<String, dynamic> msg;
        try {
          msg = jsonDecode(data as String) as Map<String, dynamic>;
        } catch (_) {
          return;
        }
        final event = msg['event'];
        _log('TV event: $event');
        if (event == 'ms.channel.connect' || event == 'ms.channel.ready') {
          final token = (msg['data'] as Map?)?['token'];
          if (token != null) _token = token.toString();
          if (!done.isCompleted) done.complete(_Outcome.connected);
        } else if (event == 'ms.channel.unauthorized') {
          sawUnauthorized = true;
        } else if (event == 'ms.channel.timeOut') {
          if (!done.isCompleted) done.complete(_Outcome.noAnswer);
        } else {
          _onTvEvent(event, msg['data']);
        }
      },
      onDone: () {
        if (!done.isCompleted) {
          done.complete(sawUnauthorized ? _Outcome.refused : _Outcome.unreachable);
        } else if (_socket == ws && session == _session) {
          _onDropped(session);
        }
      },
      onError: (_) {
        if (!done.isCompleted) done.complete(_Outcome.unreachable);
      },
      cancelOnError: true,
    );

    final outcome = await done.future;
    timer.cancel();
    if (session != _session) {
      ws.close();
      return _Outcome.cancelled;
    }
    if (outcome == _Outcome.connected) {
      _socket = ws;
      _port = port;
      _log('Connected on port $port${_token.isNotEmpty ? ' (token saved)' : ''}');
      if (_mac.isEmpty) {
        // Needed later to switch the TV back on; the TV reports it itself.
        _mac = (await TvScanner.probe(_ip))?.mac ?? '';
      }
      await Storage.save(
          SavedTv(ip: _ip, token: _token, port: _port, name: tvName, mac: _mac));
      _set(RemoteStatus.connected, 'Connected to $tvName');
    } else {
      ws.close();
    }
    return outcome;
  }

  /// An established connection closed: retry with the same port and token.
  Future<void> _onDropped(int session) async {
    _socket = null;
    final pressed = _powerPressedAt;
    if (pressed != null && DateTime.now().difference(pressed) < _powerOffWindow) {
      // The user pressed Power and the TV went away: it's off, not broken.
      _powerPressedAt = null;
      _log('TV switched off');
      _set(RemoteStatus.tvOff, '$tvName is off.');
      return;
    }
    _log('Connection dropped');
    for (var i = 1; i <= _maxReconnects; i++) {
      if (session != _session) return;
      _set(RemoteStatus.reconnecting, 'Reconnecting ($i/$_maxReconnects)…');
      await Future.delayed(Duration(seconds: i < 3 ? i * 2 : 6));
      if (session != _session) return;
      final outcome = await _attempt(session, _port, _tokenWindow);
      if (outcome == _Outcome.connected || outcome == _Outcome.cancelled) return;
    }
    if (session == _session) {
      // Usually the TV was switched off another way (its own remote, timer).
      _fail('Lost the connection to the TV. It may have been switched off: '
          'tap Turn on TV to switch it back on.');
    }
  }

  /// Events that arrive after pairing: app list, keyboard state, etc.
  void _onTvEvent(dynamic event, dynamic data) {
    switch (event) {
      case 'ed.installedApp.get':
        final list = (data is Map ? data['data'] : null);
        if (list is List && list.isNotEmpty) {
          final parsed = <TvApp>[
            for (final a in list.whereType<Map>())
              if (a['appId'] != null)
                TvApp(
                  id: a['appId'].toString(),
                  name: (a['name'] ?? a['appId']).toString(),
                  type: int.tryParse('${a['app_type']}') ?? 2,
                ),
          ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
          apps = parsed;
          appsFromTv = true;
          _log('TV listed ${parsed.length} installed apps');
        }
        loadingApps = false;
        notifyListeners();
      case 'ed.apps.launch':
        final reply = _launchReply;
        if (reply != null && !reply.isCompleted) reply.complete(data);
      case 'ms.remote.imeStart':
        tvWantsText = true;
        _log('TV text box is waiting for input');
        notifyListeners();
      case 'ms.remote.imeEnd':
        tvWantsText = false;
        notifyListeners();
    }
  }

  bool _send(Map<String, dynamic> message, String description) {
    final ws = _socket;
    if (ws == null || !isConnected) {
      _log('Not connected; $description not sent');
      return false;
    }
    ws.add(jsonEncode(message));
    _log('Sent $description');
    return true;
  }

  void sendKey(String key) {
    if (key == 'KEY_POWER' && isConnected) _powerPressedAt = DateTime.now();
    _send({
      'method': 'ms.remote.control',
      'params': {
        'Cmd': 'Click',
        'DataOfCmd': key,
        'Option': 'false',
        'TypeOfRemote': 'SendRemoteKey',
      },
    }, key);
  }

  /// Ask the TV for its installed apps. Falls back to the built-in list if it
  /// doesn't answer within a few seconds.
  void requestApps() {
    loadingApps = true;
    notifyListeners();
    final sent = _send({
      'method': 'ms.channel.emit',
      'params': {'event': 'ed.installedApp.get', 'to': 'host'},
    }, 'installed-apps request');
    if (!sent) {
      loadingApps = false;
      return;
    }
    Future.delayed(const Duration(seconds: 5), () async {
      if (!loadingApps || appsFromTv) return;
      _log('TV did not list its apps; checking known apps one by one');
      final found = await _installedAppsViaRest();
      if (found.isNotEmpty) {
        apps = found;
        appsFromTv = true;
        _log('Found ${found.length} installed apps');
      } else {
        _log('No known apps confirmed; showing common apps');
      }
      loadingApps = false;
      notifyListeners();
    });
  }

  /// Ask GET http://TV:8001/api/v2/applications/{id} for each known app ID.
  /// Installed apps answer 200 with their real name; others answer 404.
  Future<List<TvApp>> _installedAppsViaRest() async {
    final ip = _ip;
    final results = await Future.wait(TvApp.candidates.map((id) async {
      final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
      try {
        final req = await client
            .getUrl(Uri.parse('http://$ip:8001/api/v2/applications/$id'))
            .timeout(const Duration(seconds: 3));
        final res = await req.close().timeout(const Duration(seconds: 3));
        if (res.statusCode != 200) return null;
        final body = jsonDecode(await res.transform(utf8.decoder).join()) as Map;
        final name = (body['name'] ?? '').toString();
        return name.isEmpty ? null : TvApp(id: id, name: name);
      } catch (_) {
        return null;
      } finally {
        client.close(force: true);
      }
    }));
    final seen = <String>{};
    return results
        .whereType<TvApp>()
        .where((a) => seen.add(a.name)) // e.g. two Netflix IDs → keep one
        .toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  Completer<dynamic>? _launchReply;

  /// False once the TV has failed to confirm a launch over the remote
  /// channel; from then on apps open straight through the web API.
  bool _channelLaunchWorks = true;

  /// Open an app on the TV. Uses the remote-control channel first; if the TV
  /// doesn't confirm, falls back to POST http://TV:8001/api/v2/applications/{id}.
  Future<void> launchApp(TvApp app) async {
    if (!_channelLaunchWorks) {
      _log('Opening ${app.name} via the TV web API');
      return _launchViaWebApi(app);
    }
    final reply = _launchReply = Completer<dynamic>();
    final sent = _send({
      'method': 'ms.channel.emit',
      'params': {
        'event': 'ed.apps.launch',
        'to': 'host',
        'data': {'appId': app.id, 'action_type': app.actionType},
      },
    }, 'launch ${app.name} (${app.id}, ${app.actionType})');
    if (!sent) return;

    final result =
        await reply.future.timeout(const Duration(seconds: 2), onTimeout: () => null);
    if (result != null && '$result' == '200') {
      _log('TV opened ${app.name}');
      return;
    }
    _log('No launch confirmation (${result ?? 'none'}); using the TV web API from now on');
    _channelLaunchWorks = false;
    await _launchViaWebApi(app);
  }

  Future<void> _launchViaWebApi(TvApp app) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    try {
      final req = await client
          .postUrl(Uri.parse('http://$_ip:8001/api/v2/applications/${app.id}'))
          .timeout(const Duration(seconds: 3));
      final res = await req.close().timeout(const Duration(seconds: 5));
      _log('Web API launch of ${app.name}: HTTP ${res.statusCode}');
    } catch (e) {
      _log('Web API launch failed: ${e.runtimeType}');
    } finally {
      client.close(force: true);
    }
  }

  /// Type [text] into the text box that is focused on the TV.
  void sendText(String text) {
    if (text.isEmpty) return;
    _send({
      'method': 'ms.remote.control',
      'params': {
        'Cmd': base64.encode(utf8.encode(text)),
        'DataOfCmd': 'base64',
        'TypeOfRemote': 'SendInputString',
      },
    }, 'text (${text.length} chars)');
  }

  String get ip => _ip;
  int get port => _port;

  /// Open YouTube on the TV with a search for [query]. YouTube draws its own
  /// on-screen keyboard, which phone typing can't reach, so this goes through
  /// the TV's DIAL service (the one casting uses) on port 8080 instead.
  Future<bool> searchYouTube(String query) async {
    final q = query.trim();
    if (q.isEmpty || _ip.isEmpty) return false;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    try {
      final req = await client
          .postUrl(Uri.parse('http://$_ip:8080/ws/apps/YouTube'))
          .timeout(const Duration(seconds: 3));
      req.headers.contentType = ContentType('text', 'plain', charset: 'utf-8');
      req.write('search_query=${Uri.encodeQueryComponent(q)}');
      final res = await req.close().timeout(const Duration(seconds: 5));
      _log('YouTube search (${q.length} chars): HTTP ${res.statusCode}');
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (e) {
      _log('YouTube search failed: ${e.runtimeType}');
      return false;
    } finally {
      client.close(force: true);
    }
  }

  /// Tell the TV we're done typing (closes its on-screen keyboard).
  void endText() {
    _send({
      'method': 'ms.remote.control',
      'params': {'TypeOfRemote': 'SendInputEnd'},
    }, 'end of text input');
  }

  /// Switch the TV on with Wake-on-LAN, wait for it to come up, then connect
  /// with the saved token. Keeps re-sending the packet while waiting, since a
  /// sleeping Wi-Fi radio can miss one.
  Future<void> powerOn(SavedTv tv) async {
    _closeSocket();
    final session = ++_session;
    tvName = tv.name;
    if (!WakeOnLan.isValidMac(tv.mac)) {
      _fail('The TV\'s network address (MAC) isn\'t known yet. Connect to the TV '
          'once while it\'s on, then Turn on TV will work.');
      return;
    }

    _log('Waking ${tv.name}: magic packet to ${tv.mac}');
    _set(RemoteStatus.waking, 'Turning on ${tv.name}…');
    final deadline = DateTime.now().add(_wakeTimeout);
    var lastSent = DateTime.fromMillisecondsSinceEpoch(0);

    while (DateTime.now().isBefore(deadline)) {
      if (session != _session) return; // cancelled
      if (DateTime.now().difference(lastSent) >= const Duration(seconds: 3)) {
        try {
          final n = await WakeOnLan.send(tv.mac, tvIp: tv.ip);
          _log('Sent $n wake packets');
        } catch (e) {
          _log('Could not send wake packet: $e');
        }
        lastSent = DateTime.now();
      }
      if (await TvScanner.probe(tv.ip) != null) {
        if (session != _session) return;
        _log('TV is up; connecting');
        await connect(
            ip: tv.ip, name: tv.name, token: tv.token, port: tv.port, mac: tv.mac);
        return;
      }
      await Future.delayed(const Duration(milliseconds: 1500));
    }

    if (session == _session) {
      _fail('The TV did not turn on. On the TV, enable Settings → General → '
          'Network → Expert Settings → Power On with Mobile, then try again. '
          'A TV on Wi-Fi only listens for the wake signal with that setting on.');
    }
  }

  void _closeSocket() {
    final ws = _socket;
    _socket = null;
    ws?.close();
  }

  /// Stop connecting or disconnect. Nothing is reported as an error.
  void disconnect() {
    _session++;
    _closeSocket();
    _log('Disconnected');
    _set(RemoteStatus.idle);
  }

  @override
  void dispose() {
    _session++;
    _closeSocket();
    super.dispose();
  }
}
