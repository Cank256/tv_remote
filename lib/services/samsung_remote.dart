import 'dart:async';
import 'dart:convert';
import 'dart:io';


import '../models.dart';
import 'brand_remote.dart';
import 'storage.dart';
import 'tv_scanner.dart';
import 'wake_on_lan.dart';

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
class SamsungRemote extends BrandRemote {
  SamsungRemote() {
    apps = TvApp.fallback;
  }

  @override
  TvBrand get brand => TvBrand.samsung;

  static const appName = 'SmartRemote';
  static const _openTimeout = Duration(seconds: 8);
  static const _approvalWindow = Duration(seconds: 40);
  static const _tokenWindow = Duration(seconds: 8);
  /// After a drop the TV's remote service can stay silent for a minute or
  /// more while the TV itself still answers; 8 tries span about 1.5 minutes.
  static const _maxReconnects = 8;

  WebSocket? _socket;
  int _session = 0; // bumped on every connect/disconnect to drop stale callbacks
  String _ip = '';
  String _token = '';
  int _port = 8002;
  String _mac = '';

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
    powerPressedAt = null;
    tvName = name;

    final List<int> ports;
    if (port != null) {
      ports = [port, port == 8002 ? 8001 : 8002];
    } else {
      ports = tokenAuth ? [8002, 8001] : [8001, 8002];
    }
    logLine('Connecting to $name at $ip (ports ${ports.join(' then ')}'
        '${token.isNotEmpty ? ', saved token' : ''})');
    setStatus(RemoteStatus.connecting, 'Connecting to $name…');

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
          fail('The TV did not answer. When the popup appears on the TV, '
              'press Allow, then tap Connect again.');
          return;
        case _Outcome.refused:
          lastProblem = 'refused';
          logLine('Port $p refused the connection');
        case _Outcome.unreachable:
          lastProblem ??= 'unreachable';
          logLine('Port $p unreachable');
      }
    }

    if (lastProblem == 'refused') {
      fail('The TV refused this phone and showed no popup. On the TV open '
          'Settings → General → External Device Manager → Device Connection '
          'Manager: set Access Notification to Always and remove this phone '
          'from Device List. If that does not help, unplug the TV for a minute.');
    } else {
      fail(WakeOnLan.isValidMac(_mac)
          ? 'Could not reach the TV at $ip. Check it is plugged in and on the same Wi-Fi.'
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
          logLine('Saved token got no answer; asking the TV to pair again');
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
    logLine('Opening ${url.replaceAll(RegExp(r'token=[^&]+'), 'token=***')}');

    final WebSocket ws;
    try {
      final client = HttpClient()
        // The TV's wss certificate is self-signed: trust it for the TV only.
        ..badCertificateCallback = (cert, host, p) => host == _ip;
      ws = await WebSocket.connect(url, customClient: client).timeout(_openTimeout);
    } catch (e) {
      logLine('Could not open port $port: ${e.runtimeType}');
      return _Outcome.unreachable;
    }
    if (session != _session) {
      ws.close();
      return _Outcome.cancelled;
    }
    logLine('Port $port open; waiting for the TV');
    setStatus(RemoteStatus.waitingForApproval,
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
        logLine('TV event: $event');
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
      logLine('Connected on port $port${_token.isNotEmpty ? ' (token saved)' : ''}');
      if (_mac.isEmpty) {
        // Needed later to switch the TV back on; the TV reports it itself.
        _mac = (await TvScanner.probe(_ip))?.mac ?? '';
      }
      await Storage.save(SavedTv(
          ip: _ip,
          brand: TvBrand.samsung,
          token: _token,
          port: _port,
          name: tvName,
          mac: _mac));
      setStatus(RemoteStatus.connected, 'Connected to $tvName');
    } else {
      ws.close();
    }
    return outcome;
  }

  /// An established connection closed: retry with the same port and token.
  Future<void> _onDropped(int session) async {
    _socket = null;
    // The user pressed Power and the TV went away: it's off, not broken.
    if (droppedBecausePowerOff()) return;
    logLine('Connection dropped');
    for (var i = 1; i <= _maxReconnects; i++) {
      if (session != _session) return;
      setStatus(RemoteStatus.reconnecting, 'Reconnecting ($i/$_maxReconnects)…');
      await Future.delayed(Duration(seconds: i < 3 ? i * 2 : 6));
      if (session != _session) return;
      final outcome = await _attempt(session, _port, _tokenWindow);
      if (outcome == _Outcome.connected || outcome == _Outcome.cancelled) return;
    }
    if (session == _session) {
      // Usually the TV was switched off another way (its own remote, timer).
      fail('Lost the connection to the TV. It may have been switched off: '
          'tap Reconnect to switch it back on.');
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
          logLine('TV listed ${parsed.length} installed apps');
        }
        loadingApps = false;
        notifyListeners();
      case 'ed.apps.launch':
        final reply = _launchReply;
        if (reply != null && !reply.isCompleted) reply.complete(data);
      case 'ms.remote.imeStart':
        tvWantsText = true;
        logLine('TV text box is waiting for input');
        notifyListeners();
      case 'ms.remote.imeEnd':
        tvWantsText = false;
        notifyListeners();
    }
  }

  bool _send(Map<String, dynamic> message, String description) {
    final ws = _socket;
    if (ws == null || !isConnected) {
      logLine('Not connected; $description not sent');
      return false;
    }
    ws.add(jsonEncode(message));
    logLine('Sent $description');
    return true;
  }

  @override
  void sendKey(String key) {
    if (key == 'KEY_POWER' && isConnected) powerPressedAt = DateTime.now();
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
  @override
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
      logLine('TV did not list its apps; checking known apps one by one');
      final found = await _installedAppsViaRest();
      if (found.isNotEmpty) {
        apps = found;
        appsFromTv = true;
        logLine('Found ${found.length} installed apps');
      } else {
        logLine('No known apps confirmed; showing common apps');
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
  @override
  Future<void> launchApp(TvApp app) async {
    if (!_channelLaunchWorks) {
      logLine('Opening ${app.name} via the TV web API');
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
      logLine('TV opened ${app.name}');
      return;
    }
    logLine('No launch confirmation (${result ?? 'none'}); using the TV web API from now on');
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
      logLine('Web API launch of ${app.name}: HTTP ${res.statusCode}');
    } catch (e) {
      logLine('Web API launch failed: ${e.runtimeType}');
    } finally {
      client.close(force: true);
    }
  }

  /// Type [text] into the text box that is focused on the TV.
  @override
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

  @override
  String get ip => _ip;
  @override
  int get port => _port;
  @override
  bool get supportsYouTubeSearch => true;

  @override
  Future<void> connectSaved(SavedTv tv) => connect(
      ip: tv.ip,
      name: tv.name,
      token: tv.token,
      port: tv.port == 8001 || tv.port == 8002 ? tv.port : null,
      mac: tv.mac);

  @override
  Future<void> connectDevice(TvDevice tv) =>
      connect(ip: tv.ip, name: tv.name, tokenAuth: tv.tokenAuth, mac: tv.mac);

  @override
  Future<bool> isReachable(String ip) async => await TvScanner.probe(ip) != null;

  @override
  String get wakeHelp => 'The TV did not turn on. On the TV, enable Settings → General → '
      'Network → Expert Settings → Power On with Mobile, then try again. '
      'A TV on Wi-Fi only listens for the wake signal with that setting on.';

  /// Open YouTube on the TV with [query] already searched. YouTube draws its
  /// own on-screen keyboard, which phone typing can't reach, so the search
  /// goes in the launch request instead ("launch=search" plus the query).
  ///
  /// YouTube only reads the launch text when it starts fresh, so it is closed
  /// first. The launch goes over the paired remote connection (a deep link);
  /// if that isn't confirmed, over DIAL (the casting service on port 8080),
  /// which wants an Origin header.
  @override
  Future<bool> searchYouTube(String query) async {
    final q = query.trim();
    if (q.isEmpty || _ip.isEmpty) return false;
    // launch=search opens YouTube's search screen. The query's name differs
    // between YouTube versions, so it is sent under each name in use; the
    // app ignores the ones it doesn't know.
    final e = Uri.encodeQueryComponent(q);
    final params = 'launch=search&q=$e&search_query=$e&query=$e&vq=$e';
    final appId = apps
            .where((a) => a.name.toLowerCase() == 'youtube')
            .map((a) => a.id)
            .firstOrNull ??
        '111299001912';
    logLine('YouTube search (${q.length} chars)');

    await _closeYouTube(appId);

    if (isConnected) {
      final reply = _launchReply = Completer<dynamic>();
      final sent = _send({
        'method': 'ms.channel.emit',
        'params': {
          'event': 'ed.apps.launch',
          'to': 'host',
          'data': {'appId': appId, 'action_type': 'DEEP_LINK', 'metaTag': params},
        },
      }, 'YouTube deep link');
      if (sent) {
        final result =
            await reply.future.timeout(const Duration(seconds: 3), onTimeout: () => null);
        if ('$result' == '200') {
          logLine('TV opened YouTube with the search');
          return true;
        }
        logLine('Deep link not confirmed (${result ?? 'no answer'}); trying DIAL');
      }
    }
    return _dialYouTube('POST', params);
  }

  /// Close YouTube if it's running, so the next launch starts it fresh.
  Future<void> _closeYouTube(String appId) async {
    final state = await _dialState();
    if (state == 'stopped') return; // already closed; hidden still counts as open
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    try {
      final req = await client
          .deleteUrl(Uri.parse('http://$_ip:8001/api/v2/applications/$appId'))
          .timeout(const Duration(seconds: 3));
      final res = await req.close().timeout(const Duration(seconds: 4));
      await res.drain<void>();
      logLine('Closed YouTube: HTTP ${res.statusCode}');
      if (res.statusCode != 200) await _dialYouTube('DELETE', '', path: '/run');
    } catch (e) {
      logLine('Could not close YouTube: ${e.runtimeType}');
    } finally {
      client.close(force: true);
    }
    await Future.delayed(const Duration(milliseconds: 1500)); // let it shut down
  }

  /// YouTube's DIAL state: "running", "stopped", "hidden", or null if unknown.
  Future<String?> _dialState() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    try {
      final req = await client
          .getUrl(Uri.parse('http://$_ip:8080/ws/apps/YouTube'))
          .timeout(const Duration(seconds: 3));
      req.headers.set('Origin', 'https://www.youtube.com');
      final res = await req.close().timeout(const Duration(seconds: 4));
      final body = await res.transform(utf8.decoder).join();
      return RegExp(r'<state>([^<]+)</state>').firstMatch(body)?.group(1);
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  Future<bool> _dialYouTube(String method, String body, {String path = ''}) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    try {
      final req = await client
          .openUrl(method, Uri.parse('http://$_ip:8080/ws/apps/YouTube$path'))
          .timeout(const Duration(seconds: 3));
      req.headers.set('Origin', 'https://www.youtube.com');
      if (body.isNotEmpty) {
        req.headers.contentType = ContentType('text', 'plain', charset: 'utf-8');
        req.write(body);
      }
      final res = await req.close().timeout(const Duration(seconds: 8));
      await res.drain<void>();
      logLine('YouTube DIAL $method: HTTP ${res.statusCode}');
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (e) {
      logLine('YouTube DIAL $method failed: ${e.runtimeType}');
      return false;
    } finally {
      client.close(force: true);
    }
  }


  /// Tell the TV we're done typing (closes its on-screen keyboard).
  @override
  void endText() {
    _send({
      'method': 'ms.remote.control',
      'params': {'TypeOfRemote': 'SendInputEnd'},
    }, 'end of text input');
  }

  void _closeSocket() {
    final ws = _socket;
    _socket = null;
    ws?.close();
  }

  /// Stop connecting or disconnect. Nothing is reported as an error.
  @override
  void disconnect() {
    _session++;
    _closeSocket();
    logLine('Disconnected');
    setStatus(RemoteStatus.idle);
  }

  @override
  void dispose() {
    _session++;
    _closeSocket();
    super.dispose();
  }
}
