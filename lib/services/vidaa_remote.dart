import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart' as hash;
import 'package:mqtt_client/mqtt_client.dart';
import 'package:mqtt_client/mqtt_server_client.dart';

import '../models.dart';
import 'brand_remote.dart';
import 'storage.dart';

/// Talks to a Hisense / VIDAA TV over MQTT (TLS, port 36669).
///
/// Newer VIDAA TVs only accept clients that present a client certificate
/// (the one Hisense's app uses). The app doesn't ship one: the user imports
/// it ([Storage.saveVidaaCertificate]). Older TVs accept a fixed login.
///
/// Login (per the community's analysis of the VIDAA app): the client id is
/// built from a per-phone id; the username and password from the current
/// time. The first time, the TV shows a 4-digit code; after that it issues
/// an access token, which then replaces the password.
class VidaaRemote extends BrandRemote {
  VidaaRemote() {
    apps = _fallbackApps;
  }

  @override
  TvBrand get brand => TvBrand.vidaa;

  static const _port = 36669;
  static const _maxReconnects = 5;

  static const _pattern = '38D65DC30F45109A369A86FCE866A85B';
  static const _xorMask = 0x569814772B03A968;
  static const _suffixModern = r'h!i@s#$v%i^d&a*a';
  static const _suffixLegacy = r'h*i&s%e!r^v0i1c9';

  /// Login generations, newest first.
  static const _auths = ['modern', 'legacy', 'static'];

  MqttServerClient? _client;
  StreamSubscription? _updates;
  int _session = 0;
  String _ip = '';
  String _mac = '';
  Map<String, String> _extra = {};
  Completer<String>? _pairingStep;

  /// True when the last attempt failed because the TV wants a client
  /// certificate and none is imported.
  bool needsCertificate = false;

  @override
  String get ip => _ip;
  @override
  int get port => _port;

  static final _fallbackApps = [
    _app('Netflix', 'netflix'),
    _app('YouTube', 'youtube'),
    _app('Prime Video', 'amazon'),
  ];

  /// VIDAA launches apps by a small JSON description, kept in [TvApp.id].
  static TvApp _app(String name, String url, {int urlType = 37, int storeType = 0}) =>
      TvApp(
          id: jsonEncode({'name': name, 'urlType': urlType, 'storeType': storeType, 'url': url}),
          name: name);

  /// App key name → VIDAA key name.
  static const _keys = {
    'KEY_ENTER': 'KEY_OK',
    'KEY_RETURN': 'KEY_RETURNS',
    'KEY_VOLUP': 'KEY_VOLUMEUP',
    'KEY_VOLDOWN': 'KEY_VOLUMEDOWN',
    'KEY_CHUP': 'KEY_CHANNELUP',
    'KEY_CHDOWN': 'KEY_CHANNELDOWN',
    'KEY_FF': 'KEY_FORWARDS',
    'KEY_REWIND': 'KEY_BACK',
    'KEY_CYAN': 'KEY_BLUE',
  };
  static const _sameKeys = {
    'KEY_POWER', 'KEY_UP', 'KEY_DOWN', 'KEY_LEFT', 'KEY_RIGHT', 'KEY_HOME',
    'KEY_MENU', 'KEY_MUTE', 'KEY_PLAY', 'KEY_PAUSE', 'KEY_STOP', 'KEY_EXIT',
    'KEY_RED', 'KEY_GREEN', 'KEY_YELLOW', 'KEY_SUBTITLE',
  };

  String get _clientId {
    final id = _extra['uuid']!;
    if (_extra['auth'] == 'static') return '${id.replaceAll(':', '')}\$normal';
    final race = _md5('$_pattern\$$id').substring(0, 6);
    return '$id\$his\$${race}_vidaacommon_001';
  }

  static String _md5(String s) => hash.md5.convert(utf8.encode(s)).toString().toUpperCase();

  /// Username and password for [auth] at the current time.
  (String, String) _login(String auth) {
    if (auth == 'static') return ('hisenseservice', 'multimqttservice');
    final t = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final modern = auth == 'modern';
    final user = modern ? 'his\$${t ^ _xorMask}' : 'his\$$t';
    final remainder = t.toString().split('').fold(0, (a, d) => a + int.parse(d)) % 10;
    final valueHash =
        _md5('his$remainder${modern ? _suffixModern : _suffixLegacy}').substring(0, 6);
    final token = _extra['access'] ?? '';
    final expires = int.tryParse(_extra['accessExpires'] ?? '') ?? 0;
    final pass = token.isNotEmpty && expires > t ? token : _md5('$t\$$valueHash');
    return (user, pass);
  }

  /// A random, locally administered MAC-style id for this phone.
  static String _newUuid() {
    final r = Random.secure();
    final b = List<int>.generate(6, (_) => r.nextInt(256));
    b[0] = (b[0] | 0x02) & 0xFE;
    return b.map((x) => x.toRadixString(16).padLeft(2, '0')).join(':');
  }

  @override
  Future<void> connectSaved(SavedTv tv) {
    _extra = Map.of(tv.extra);
    return _connect(tv.ip, tv.name, tv.mac);
  }

  @override
  Future<void> connectDevice(TvDevice tv) {
    if (_ip != tv.ip) _extra = {};
    return _connect(tv.ip, tv.name, tv.mac);
  }

  Future<void> _connect(String ip, String name, String mac) async {
    _close();
    final session = ++_session;
    _ip = ip;
    _mac = mac;
    tvName = name;
    powerPressedAt = null;
    needsCertificate = false;
    _extra['uuid'] ??= _newUuid();
    setStatus(RemoteStatus.connecting, 'Connecting to $name…');

    final cert = await Storage.loadVidaaCertificate();
    final saved = _extra['auth'];
    final auths = saved != null ? [saved] : _auths;
    logLine('Connecting to $name at $ip'
        '${cert != null ? ' with the imported certificate' : ' without a certificate'}');

    var tlsRefused = false;
    for (final auth in auths) {
      if (session != _session) return;
      _extra['auth'] = auth;
      final result = await _open(session, auth, cert);
      if (session != _session) return;
      if (result == null) return; // connected or waiting for the code
      logLine('Login "$auth": $result');
      if (result == 'tls') tlsRefused = true;
      if (result == 'tls' && cert == null) break; // every login needs the certificate
    }
    _extra.remove('auth');
    if (tlsRefused && cert == null) {
      needsCertificate = true;
      fail('This VIDAA TV only accepts phones that present a client certificate. '
          'Import one in the connection sheet, then try again.');
    } else if (tlsRefused) {
      fail('The TV refused the imported certificate. Check that you picked the '
          'right certificate and key files.');
    } else {
      fail('The VIDAA TV at $ip did not accept the login. Check it is on and on '
          'the same Wi-Fi.');
    }
  }

  /// One MQTT login. Returns null when connected (or waiting for the code),
  /// 'tls' when the secure connection was refused, or another reason.
  Future<String?> _open(int session, String auth, ({String cert, String key})? cert) async {
    final ctx = SecurityContext(withTrustedRoots: false);
    if (cert != null) {
      try {
        ctx.useCertificateChainBytes(utf8.encode(cert.cert));
        ctx.usePrivateKeyBytes(utf8.encode(cert.key));
      } catch (e) {
        return 'certificate unreadable (${e.runtimeType})';
      }
    }
    final client = MqttServerClient.withPort(_ip, _clientId, _port)
      ..secure = true
      ..securityContext = ctx
      ..onBadCertificate = ((Object _) => true)
      ..keepAlivePeriod = 30
      ..autoReconnect = false
      ..logging(on: false)
      ..setProtocolV311();
    final (user, pass) = _login(auth);
    try {
      await client.connect(user, pass).timeout(const Duration(seconds: 10));
    } on HandshakeException {
      return 'tls';
    } on SocketException catch (e) {
      return e.osError?.errorCode == 54 || e.osError?.errorCode == 104 ? 'tls' : 'unreachable';
    } catch (e) {
      final code = client.connectionStatus?.returnCode;
      client.disconnect();
      if (code != null && code != MqttConnectReturnCode.connectionAccepted) {
        return 'refused ($code)';
      }
      return '${e.runtimeType}';
    }
    if (client.connectionStatus?.state != MqttConnectionState.connected) {
      return 'refused (${client.connectionStatus?.returnCode})';
    }
    if (session != _session) {
      client.disconnect();
      return null;
    }
    _client = client;
    client.onDisconnected = () {
      if (_client == client && session == _session) _onDropped(session);
    };
    for (final t in _topics()) {
      client.subscribe(t, MqttQos.atMostOnce);
    }
    _updates = client.updates?.listen((events) {
      for (final e in events) {
        final payload = (e.payload as MqttPublishMessage).payload.message;
        _onMessage(e.topic, utf8.decode(payload, allowMalformed: true));
      }
    });

    // Ask to connect; the TV answers with tokens, a code prompt, or "OK".
    final step = _pairingStep = Completer<String>();
    _publish('ui_service', 'vidaa_app_connect',
        jsonEncode({'app_version': 2, 'connect_result': 0, 'device_type': 'Mobile App'}));
    final answer = await step.future
        .timeout(const Duration(seconds: 8), onTimeout: () => 'none');
    if (session != _session) return null;
    if (answer == 'code') {
      logLine('TV is showing a 4-digit code');
      setStatus(RemoteStatus.waitingForCode, 'Enter the 4-digit code shown on your TV.');
      return null;
    }
    // 'tokens', 'accepted' or no answer (older TVs just work once logged in).
    await _connected();
    return null;
  }

  List<String> _topics() {
    final c = _clientId;
    return [
      '/remoteapp/mobile/broadcast/ui_service/state',
      for (final n in [
        'state', 'applist', 'authentication', 'authenticationcode',
        'vidaa_app_connect', 'tokenissuance'
      ])
        '/remoteapp/mobile/$c/ui_service/data/$n',
      '/remoteapp/mobile/$c/platform_service/data/tokenissuance',
    ];
  }

  void _publish(String service, String action, String payload) {
    final client = _client;
    if (client == null) return;
    final builder = MqttClientPayloadBuilder()..addString(payload);
    client.publishMessage('/remoteapp/tv/$service/$_clientId/actions/$action',
        MqttQos.atMostOnce, builder.payload!);
  }

  void _onMessage(String topic, String body) {
    final step = _pairingStep;
    Map<String, dynamic>? json;
    try {
      final d = jsonDecode(body);
      if (d is Map) json = d.cast<String, dynamic>();
    } catch (_) {}

    if (topic.endsWith('/data/tokenissuance') && json != null) {
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final days = int.tryParse('${json['accesstoken_duration_day']}') ?? 2;
      _extra['access'] = '${json['accesstoken'] ?? ''}';
      _extra['refresh'] = '${json['refreshtoken'] ?? ''}';
      _extra['accessExpires'] = '${now + days * 86400}';
      logLine('TV issued an access token');
      if (step != null && !step.isCompleted) step.complete('tokens');
      if (status == RemoteStatus.connecting) _connected();
    } else if (topic.endsWith('/ui_service/data/authentication')) {
      if (step != null && !step.isCompleted) step.complete('code');
    } else if (topic.endsWith('/data/vidaa_app_connect')) {
      if (json?['connect_result'] == 1 && step != null && !step.isCompleted) {
        step.complete('accepted');
      }
    } else if (topic.endsWith('/data/authenticationcode')) {
      final ok = json?['result'] == 1 || json?['result'] == '1';
      if (!ok) {
        setStatus(RemoteStatus.waitingForCode, 'The TV rejected that code. Try again.');
      } else {
        logLine('Code accepted');
      }
    } else if (topic.endsWith('/data/applist')) {
      _parseApps(json ?? body);
    }
  }

  @override
  void submitPairingCode(String code) {
    final digits = code.trim();
    if (status != RemoteStatus.waitingForCode) return;
    if (!RegExp(r'^\d{4}$').hasMatch(digits)) {
      setStatus(RemoteStatus.waitingForCode, 'The code is 4 digits. Try again.');
      return;
    }
    setStatus(RemoteStatus.connecting, 'Checking the code…');
    _publish('ui_service', 'authenticationcode', jsonEncode({'authNum': int.parse(digits)}));
    // Success arrives as tokens (handled in _onMessage → _connected).
    final session = _session;
    Future.delayed(const Duration(seconds: 10), () {
      if (session == _session && status == RemoteStatus.connecting) {
        setStatus(RemoteStatus.waitingForCode,
            'The TV didn\'t confirm the code. Check it and try again.');
      }
    });
  }

  Future<void> _connected() async {
    if (isConnected) return;
    await Storage.save(SavedTv(
      ip: _ip,
      brand: TvBrand.vidaa,
      token: '',
      port: _port,
      name: tvName,
      mac: _mac,
      extra: _extra,
    ));
    logLine('Connected');
    setStatus(RemoteStatus.connected, 'Connected to $tvName');
  }

  void _parseApps(Object data) {
    final list = data is List
        ? data
        : data is Map
            ? (data['applist'] ?? data['appList'] ?? data['apps'])
            : null;
    if (list is List && list.isNotEmpty) {
      apps = [
        for (final a in list.whereType<Map>())
          if (a['name'] != null)
            TvApp(
                id: jsonEncode({
                  'name': a['name'],
                  'urlType': a['urlType'] ?? 37,
                  'storeType': a['storeType'] ?? 0,
                  'url': a['url'] ?? '',
                  if ((a['appId'] ?? a['appid'] ?? a['id']) != null)
                    'appId': a['appId'] ?? a['appid'] ?? a['id'],
                }),
                name: a['name'].toString()),
      ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      appsFromTv = true;
      logLine('TV listed ${apps.length} apps');
    }
    loadingApps = false;
    notifyListeners();
  }

  Future<void> _onDropped(int session) async {
    _client = null;
    if (droppedBecausePowerOff()) return;
    logLine('Connection dropped');
    final cert = await Storage.loadVidaaCertificate();
    for (var i = 1; i <= _maxReconnects; i++) {
      if (session != _session) return;
      setStatus(RemoteStatus.reconnecting, 'Reconnecting ($i/$_maxReconnects)…');
      await Future.delayed(Duration(seconds: i < 3 ? i * 2 : 6));
      if (session != _session) return;
      if (await _open(session, _extra['auth'] ?? 'modern', cert) == null) return;
    }
    if (session == _session) {
      fail('Lost the connection to the TV. It may have been switched off.');
    }
  }

  @override
  void sendKey(String key) {
    if (!isConnected) return;
    final mapped = _keys[key] ??
        (_sameKeys.contains(key) || RegExp(r'^KEY_\d$').hasMatch(key) ? key : null);
    if (mapped == null) {
      logLine('$key has no VIDAA equivalent');
      return;
    }
    if (key == TvKey.power) powerPressedAt = DateTime.now();
    _publish('remote_service', 'sendkey', mapped);
    logLine('Sent $mapped');
  }

  @override
  void requestApps() {
    if (!isConnected) return;
    loadingApps = true;
    notifyListeners();
    _publish('ui_service', 'applist', '');
    Future.delayed(const Duration(seconds: 5), () {
      if (loadingApps) {
        loadingApps = false;
        logLine('TV did not list its apps; showing common apps');
        notifyListeners();
      }
    });
  }

  @override
  Future<void> launchApp(TvApp app) async {
    _publish('ui_service', 'launchapp', app.id);
    logLine('Opened ${app.name}');
  }

  /// One character at a time, as the VIDAA app does; only works while the
  /// TV's on-screen keyboard is focused.
  @override
  void sendText(String text) async {
    final session = _session;
    for (final ch in text.split('')) {
      if (session != _session || !isConnected) return;
      _publish('remote_service', 'input', ch == ' ' ? 'Lit_SPACE' : 'Lit_$ch');
      await Future.delayed(const Duration(milliseconds: 200));
    }
    logLine('Sent text (${text.length} chars)');
  }

  @override
  void endText() => _publish('remote_service', 'input', 'Lit_ENTER');

  @override
  Future<bool> isReachable(String ip) async {
    try {
      final s = await Socket.connect(ip, _port, timeout: const Duration(milliseconds: 1500));
      s.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }

  void _close() {
    _updates?.cancel();
    _updates = null;
    final c = _client;
    _client = null;
    c?.disconnect();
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
}
