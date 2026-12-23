import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:basic_utils/basic_utils.dart';
import 'package:crypto/crypto.dart' as hash;
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../models.dart';
import 'brand_remote.dart';
import 'storage.dart';

/// Talks to a Google TV / Android TV with the "Android TV Remote Service"
/// (protocol v2, the one Google's own remote app uses).
///
/// Pairing (port 6467, TLS with our own self-signed client certificate): the
/// TV shows a 6-character code; we hash it with both certificates' RSA keys
/// and send the result. The TV then trusts our certificate, and the remote
/// channel (port 6466, same certificate) carries keys, text and app links.
///
/// Messages on both ports are protobuf, each prefixed with its length as a
/// varint. They're encoded by hand below (only a few fields are needed).
class AndroidTvRemote extends BrandRemote {
  AndroidTvRemote() {
    apps = _apps;
  }

  @override
  TvBrand get brand => TvBrand.androidTv;

  static const _remotePort = 6466;
  static const _pairingPort = 6467;
  static const _maxReconnects = 6;

  // Remote features we support: ping, key, IME, power, volume, app links.
  static const _features = 1 | 2 | 4 | 32 | 64 | 512;

  SecureSocket? _socket;
  SecureSocket? _pairing;
  int _session = 0;
  String _ip = '';
  String _mac = '';
  String _certPem = '';
  String _keyPem = '';
  Completer<bool>? _codeAccepted;
  int _imeCounter = 0;
  int _fieldCounter = 0;

  @override
  String get ip => _ip;
  @override
  int get port => _remotePort;

  /// Android TV can't list its apps over this protocol; these open through
  /// market://launch links, which the TV turns into "open this app".
  static const _apps = [
    TvApp(id: 'com.netflix.ninja', name: 'Netflix'),
    TvApp(id: 'com.google.android.youtube.tv', name: 'YouTube'),
    TvApp(id: 'com.amazon.amazonvideo.livingroom', name: 'Prime Video'),
    TvApp(id: 'com.disney.disneyplus', name: 'Disney+'),
    TvApp(id: 'com.spotify.tv.android', name: 'Spotify'),
    TvApp(id: 'com.apple.atve.androidtv.appletv', name: 'Apple TV'),
    TvApp(id: 'com.plexapp.android', name: 'Plex'),
    TvApp(id: 'com.google.android.youtube.tvmusic', name: 'YouTube Music'),
  ];

  /// App key name → Android KeyEvent code.
  static const _keyCodes = {
    'KEY_HOME': 3,
    'KEY_RETURN': 4,
    'KEY_UP': 19,
    'KEY_DOWN': 20,
    'KEY_LEFT': 21,
    'KEY_RIGHT': 22,
    'KEY_ENTER': 23,
    'KEY_VOLUP': 24,
    'KEY_VOLDOWN': 25,
    'KEY_POWER': 26,
    'KEY_MENU': 82,
    'KEY_PLAY': 126,
    'KEY_PAUSE': 127,
    'KEY_STOP': 86,
    'KEY_REWIND': 89,
    'KEY_FF': 90,
    'KEY_MUTE': 164,
    'KEY_INFO': 165,
    'KEY_CHUP': 166,
    'KEY_CHDOWN': 167,
    'KEY_GUIDE': 172,
    'KEY_TOOLS': 176, // settings
    'KEY_SOURCE': 178,
    'KEY_RED': 183,
    'KEY_GREEN': 184,
    'KEY_YELLOW': 185,
    'KEY_CYAN': 186,
  };

  @override
  Future<void> connectSaved(SavedTv tv) {
    _certPem = tv.extra['cert'] ?? '';
    _keyPem = tv.extra['key'] ?? '';
    return _connect(tv.ip, tv.name, tv.mac);
  }

  @override
  Future<void> connectDevice(TvDevice tv) {
    final saved = _certPem.isNotEmpty && _ip == tv.ip;
    if (!saved) {
      _certPem = '';
      _keyPem = '';
    }
    return _connect(tv.ip, tv.name, tv.mac);
  }

  Future<void> _connect(String ip, String name, String mac) async {
    _close();
    final session = ++_session;
    _ip = ip;
    _mac = mac;
    tvName = name;
    powerPressedAt = null;
    setStatus(RemoteStatus.connecting, 'Connecting to $name…');

    if (_certPem.isEmpty) {
      logLine('Creating this phone\'s pairing certificate');
      final pair = await Isolate.run(_makeCertificate);
      _certPem = pair.$1;
      _keyPem = pair.$2;
      if (session != _session) return;
    }

    logLine('Connecting to $name at $ip');
    final result = await _openRemote(session);
    if (session != _session || result == null) return;
    logLine('Remote channel: $result; pairing with a code');
    await _pair(session);
  }

  SecurityContext _context() => SecurityContext(withTrustedRoots: false)
    ..useCertificateChainBytes(utf8.encode(_certPem))
    ..usePrivateKeyBytes(utf8.encode(_keyPem));

  // ---------------------------------------------------------------- pairing

  Future<void> _pair(int session) async {
    final SecureSocket s;
    try {
      s = await SecureSocket.connect(_ip, _pairingPort,
          context: _context(),
          onBadCertificate: (_) => true, // the TV's certificate is self-signed
          timeout: const Duration(seconds: 8));
    } catch (e) {
      fail('Could not reach the Android TV at $_ip (${e.runtimeType}). Check it is '
          'on and on the same Wi-Fi.');
      return;
    }
    if (session != _session) {
      s.destroy();
      return;
    }
    _pairing = s;
    final serverDer = s.peerCertificate?.der;
    final ack = Completer<String?>(); // null = configuration acknowledged
    final secretAck = Completer<bool>();
    _codeAccepted = secretAck;

    _Framer(s, (Uint8List bytes) {
      final m = _Proto.decode(bytes);
      final status = m.int_(2);
      if (status != 200) {
        logLine('Pairing status $status');
        if (!ack.isCompleted) ack.complete('status $status');
        if (!secretAck.isCompleted) secretAck.complete(false);
        return;
      }
      if (m.has(11)) {
        // pairing_request_ack → send options
        _sendPairing(s, _Proto()
          ..msg(20, _Proto()
            ..msg(1, _Proto()..int_(1, 3)..int_(2, 6)) // hexadecimal, 6 symbols
            ..int_(3, 1))); // preferred role: input
      } else if (m.has(20)) {
        // options → send configuration
        _sendPairing(s, _Proto()
          ..msg(30, _Proto()
            ..msg(1, _Proto()..int_(1, 3)..int_(2, 6))
            ..int_(2, 1)));
      } else if (m.has(31)) {
        if (!ack.isCompleted) ack.complete(null);
      } else if (m.has(41)) {
        if (!secretAck.isCompleted) secretAck.complete(true);
      }
    }, onDone: () {
      if (!ack.isCompleted) ack.complete('closed by the TV');
      if (!secretAck.isCompleted) secretAck.complete(false);
    });

    _sendPairing(s, _Proto()
      ..msg(10, _Proto()
        ..str(1, 'atvremote')
        ..str(2, 'TV Remote')));

    final problem = await ack.future
        .timeout(const Duration(seconds: 15), onTimeout: () => 'no answer');
    if (session != _session) return;
    if (problem != null) {
      fail('The Android TV did not start pairing ($problem).');
      return;
    }
    _serverDer = serverDer;
    logLine('TV is showing a pairing code');
    setStatus(RemoteStatus.waitingForCode, 'Enter the code shown on your TV.');
  }

  Uint8List? _serverDer;

  void _sendPairing(SecureSocket s, _Proto body) {
    final outer = _Proto()
      ..int_(1, 2) // protocol version
      ..int_(2, 200) // status OK
      ..merge(body);
    final bytes = outer.bytes();
    s.add([..._Proto.varint(bytes.length), ...bytes]);
  }

  @override
  void submitPairingCode(String code) async {
    final c = code.trim().toUpperCase();
    final s = _pairing;
    final serverDer = _serverDer;
    if (status != RemoteStatus.waitingForCode || s == null || serverDer == null) return;
    if (!RegExp(r'^[0-9A-F]{6}$').hasMatch(c)) {
      setStatus(RemoteStatus.waitingForCode,
          'The code is 6 characters (0–9 and A–F). Try again.');
      return;
    }
    final client = _Der.rsaKey(_Der.pemToDer(_certPem));
    final server = _Der.rsaKey(serverDer);
    if (client == null || server == null) {
      fail('Could not read the pairing certificates.');
      return;
    }
    final digest = hash.sha256.convert([
      ...client.$1,
      ...client.$2,
      ...server.$1,
      ...server.$2,
      ..._hex(c.substring(2)),
    ]).bytes;
    if (digest[0] != int.parse(c.substring(0, 2), radix: 16)) {
      setStatus(RemoteStatus.waitingForCode,
          'That code doesn\'t match the TV. Check it and try again.');
      return;
    }
    final session = _session;
    setStatus(RemoteStatus.connecting, 'Pairing…');
    _sendPairing(s, _Proto()..msg(40, _Proto()..bytes_(1, Uint8List.fromList(digest))));
    final ok = await (_codeAccepted?.future ?? Future.value(false))
        .timeout(const Duration(seconds: 10), onTimeout: () => false);
    if (session != _session) return;
    s.destroy();
    _pairing = null;
    if (!ok) {
      fail('The TV did not accept the code. Tap New connection to try again.');
      return;
    }
    logLine('Paired');
    final result = await _openRemote(session);
    if (result != null && session == _session) {
      fail('Paired, but the remote channel did not open ($result).');
    }
  }

  /// The RSA modulus and exponent in a PEM certificate (for tests).
  @visibleForTesting
  static (List<int>, List<int>)? rsaKeyOfPem(String pem) => _Der.rsaKey(_Der.pemToDer(pem));

  @visibleForTesting
  static (String, String) newCertificate() => _makeCertificate();

  static List<int> _hex(String s) =>
      [for (var i = 0; i < s.length; i += 2) int.parse(s.substring(i, i + 2), radix: 16)];

  // ----------------------------------------------------------------- remote

  /// Open the remote channel. Returns null when connected, otherwise why not.
  Future<String?> _openRemote(int session) async {
    final SecureSocket s;
    try {
      s = await SecureSocket.connect(_ip, _remotePort,
          context: _context(),
          onBadCertificate: (_) => true,
          timeout: const Duration(seconds: 8));
    } catch (e) {
      return 'not accepted (${e.runtimeType})';
    }
    if (session != _session) {
      s.destroy();
      return null;
    }
    final ready = Completer<String?>();
    _Framer(s, (bytes) => _onRemoteMessage(s, _Proto.decode(bytes), ready), onDone: () {
      if (!ready.isCompleted) {
        ready.complete('closed by the TV');
      } else if (_socket == s && session == _session) {
        _onDropped(session);
      }
    });
    final result = await ready.future
        .timeout(const Duration(seconds: 6), onTimeout: () => 'no answer');
    if (session != _session) {
      s.destroy();
      return null;
    }
    if (result != null) {
      s.destroy();
      return result;
    }
    _socket = s;
    logLine('Connected');
    await Storage.save(SavedTv(
      ip: _ip,
      brand: TvBrand.androidTv,
      token: '',
      port: _remotePort,
      name: tvName,
      mac: _mac,
      extra: {'cert': _certPem, 'key': _keyPem},
    ));
    setStatus(RemoteStatus.connected, 'Connected to $tvName');
    return null;
  }

  void _onRemoteMessage(SecureSocket s, _Decoded m, Completer<String?> ready) {
    void send(_Proto p) {
      final b = p.bytes();
      s.add([..._Proto.varint(b.length), ...b]);
    }

    if (m.has(1)) {
      // remote_configure → answer with our features and device info
      final serverFeatures = m.sub(1)?.int_(1) ?? _features;
      send(_Proto()
        ..msg(1, _Proto()
          ..int_(1, _features & serverFeatures)
          ..msg(2, _Proto()
            ..str(1, 'TV Remote')
            ..str(2, 'TV Remote')
            ..int_(3, 1)
            ..str(4, '1')
            ..str(5, 'atvremote')
            ..str(6, '1.0.0'))));
    }
    if (m.has(2)) {
      send(_Proto()..msg(2, _Proto()..int_(1, _features)));
      if (!ready.isCompleted) ready.complete(null);
    }
    if (m.has(8)) {
      final val = m.sub(8)?.int_(1) ?? 0;
      send(_Proto()..msg(9, _Proto()..int_(1, val)));
    }
    if (m.has(40) && !ready.isCompleted) ready.complete(null);
    if (m.has(20)) {
      final inject = m.sub(20);
      _imeCounter = inject?.sub(1)?.int_(1) ?? _imeCounter;
      _fieldCounter = inject?.sub(2)?.int_(1) ?? _fieldCounter;
    }
    if (m.has(21)) {
      final edit = m.sub(21);
      if (_imeCounter == 0) _imeCounter = edit?.int_(1) ?? 0;
      if (_fieldCounter == 0) _fieldCounter = edit?.int_(2) ?? 0;
    }
    if (m.has(22)) {
      final field = m.sub(22)?.sub(2);
      if (field != null) _fieldCounter = field.int_(1);
      if (!tvWantsText) {
        tvWantsText = true;
        logLine('TV text box is waiting for input');
        notifyListeners();
      }
    }
  }

  void _send(_Proto p, String description) {
    final s = _socket;
    if (s == null || !isConnected) {
      logLine('Not connected; $description not sent');
      return;
    }
    final b = p.bytes();
    s.add([..._Proto.varint(b.length), ...b]);
    logLine('Sent $description');
  }

  Future<void> _onDropped(int session) async {
    _socket = null;
    if (droppedBecausePowerOff()) return;
    logLine('Connection dropped');
    for (var i = 1; i <= _maxReconnects; i++) {
      if (session != _session) return;
      setStatus(RemoteStatus.reconnecting, 'Reconnecting ($i/$_maxReconnects)…');
      await Future.delayed(Duration(seconds: i < 3 ? i * 2 : 6));
      if (session != _session) return;
      if (await _openRemote(session) == null) return;
    }
    if (session == _session) {
      fail('Lost the connection to the TV. It may have been switched off.');
    }
  }

  @override
  void sendKey(String key) {
    final digit = RegExp(r'^KEY_(\d)$').firstMatch(key)?.group(1);
    final code = digit != null ? 7 + int.parse(digit) : _keyCodes[key];
    if (code == null) {
      logLine('$key has no Android TV equivalent');
      return;
    }
    if (key == TvKey.power) powerPressedAt = DateTime.now();
    _send(_Proto()..msg(10, _Proto()..int_(1, code)..int_(2, 3)), key); // SHORT press
  }

  @override
  void requestApps() {
    // Not available over this protocol; the built-in list is used.
  }

  @override
  Future<void> launchApp(TvApp app) async {
    final link = app.id.contains('://') ? app.id : 'market://launch?id=${app.id}';
    _send(_Proto()..msg(90, _Proto()..str(1, link)), 'open ${app.name}');
  }

  @override
  void sendText(String text) {
    if (text.isEmpty) return;
    _send(
        _Proto()
          ..msg(21, _Proto()
            ..int_(1, _imeCounter)
            ..int_(2, _fieldCounter)
            ..msg(3, _Proto()
              ..int_(1, 1)
              ..msg(2, _Proto()
                ..int_(1, text.length)
                ..int_(2, text.length)
                ..str(3, text)))),
        'text (${text.length} chars)');
  }

  @override
  void endText() {
    sendKey(TvKey.enter);
    tvWantsText = false;
    notifyListeners();
  }

  @override
  Future<bool> isReachable(String ip) async {
    try {
      final s = await Socket.connect(ip, _remotePort, timeout: const Duration(milliseconds: 1500));
      s.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }

  void _close() {
    _socket?.destroy();
    _socket = null;
    _pairing?.destroy();
    _pairing = null;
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
}

/// RSA-2048 key and a self-signed certificate (PEM), made once per TV.
(String, String) _makeCertificate() {
  final pair = CryptoUtils.generateRSAKeyPair(keySize: 2048);
  final priv = pair.privateKey as RSAPrivateKey;
  final pub = pair.publicKey as RSAPublicKey;
  final csr = X509Utils.generateRsaCsrPem({'CN': 'atvremote', 'O': 'TV Remote'}, priv, pub);
  final cert = X509Utils.generateSelfSignedCertificate(priv, csr, 3650);
  return (cert, CryptoUtils.encodeRSAPrivateKeyToPem(priv));
}

/// Splits a stream into varint-length-prefixed messages.
class _Framer {
  final List<int> _buf = [];

  _Framer(Stream<Uint8List> stream, void Function(Uint8List) onMessage,
      {required void Function() onDone}) {
    stream.listen((chunk) {
      _buf.addAll(chunk);
      while (true) {
        var len = 0, shift = 0, i = 0;
        var complete = false;
        while (i < _buf.length) {
          final b = _buf[i++];
          len |= (b & 0x7f) << shift;
          if (b & 0x80 == 0) {
            complete = true;
            break;
          }
          shift += 7;
        }
        if (!complete || _buf.length < i + len) return;
        final msg = Uint8List.fromList(_buf.sublist(i, i + len));
        _buf.removeRange(0, i + len);
        onMessage(msg);
      }
    }, onDone: onDone, onError: (_) => onDone(), cancelOnError: true);
  }
}

/// Minimal protobuf writer: varint and length-delimited fields.
class _Proto {
  final List<int> _out = [];

  static List<int> varint(int v) {
    final out = <int>[];
    var x = v;
    while (x >= 0x80) {
      out.add((x & 0x7f) | 0x80);
      x >>= 7;
    }
    out.add(x);
    return out;
  }

  void int_(int field, int value) => _out
    ..addAll(varint(field << 3))
    ..addAll(varint(value));

  void bytes_(int field, List<int> value) => _out
    ..addAll(varint((field << 3) | 2))
    ..addAll(varint(value.length))
    ..addAll(value);

  void str(int field, String value) => bytes_(field, utf8.encode(value));
  void msg(int field, _Proto value) => bytes_(field, value._out);
  void merge(_Proto other) => _out.addAll(other._out);
  Uint8List bytes() => Uint8List.fromList(_out);

  static _Decoded decode(Uint8List b) => _Decoded(b);
}

/// Minimal protobuf reader: field number → values (int or bytes).
class _Decoded {
  final Map<int, Object> _fields = {};

  _Decoded(Uint8List b) {
    var i = 0;
    int readVarint() {
      var v = 0, shift = 0;
      while (i < b.length) {
        final x = b[i++];
        v |= (x & 0x7f) << shift;
        if (x & 0x80 == 0) break;
        shift += 7;
      }
      return v;
    }

    try {
      while (i < b.length) {
        final key = readVarint();
        final field = key >> 3;
        switch (key & 7) {
          case 0:
            _fields[field] = readVarint();
          case 2:
            final len = readVarint();
            _fields[field] = Uint8List.sublistView(b, i, i + len);
            i += len;
          case 1:
            i += 8;
          case 5:
            i += 4;
          default:
            return;
        }
      }
    } catch (_) {
      // Truncated message: keep what was read.
    }
  }

  bool has(int field) => _fields.containsKey(field);
  int int_(int field) => _fields[field] is int ? _fields[field] as int : 0;
  _Decoded? sub(int field) =>
      _fields[field] is Uint8List ? _Decoded(_fields[field] as Uint8List) : null;
}

/// Just enough DER parsing to read an RSA public key from a certificate.
class _Der {
  static Uint8List pemToDer(String pem) => base64.decode(pem
      .split(RegExp(r'\r?\n'))
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty && !l.startsWith('-----'))
      .join());

  /// One TLV element at [at]: (tag, valueStart, valueLength).
  static (int, int, int) _tlv(Uint8List b, int at) {
    final tag = b[at];
    var i = at + 1;
    var len = b[i++];
    if (len & 0x80 != 0) {
      final n = len & 0x7f;
      len = 0;
      for (var k = 0; k < n; k++) {
        len = (len << 8) | b[i++];
      }
    }
    return (tag, i, len);
  }

  /// The elements inside a constructed element's value.
  static List<(int, int, int)> _inside(Uint8List b, (int, int, int) el) {
    final out = <(int, int, int)>[];
    var i = el.$2;
    final end = el.$2 + el.$3;
    while (i < end) {
      final child = _tlv(b, i);
      out.add(child);
      i = child.$2 + child.$3;
    }
    return out;
  }

  /// (modulus, exponent) as unsigned big-endian bytes without leading zeros.
  static (List<int>, List<int>)? rsaKey(Uint8List cert) {
    try {
      final certificate = _tlv(cert, 0);
      final tbs = _inside(cert, certificate).first;
      var parts = _inside(cert, tbs);
      if (parts.first.$1 == 0xA0) parts = parts.sublist(1); // optional version
      // serial, signature, issuer, validity, subject, subjectPublicKeyInfo
      final spki = parts[5];
      final bitString = _inside(cert, spki)[1];
      // The bit string's first byte counts unused bits; the RSA key follows.
      final rsa = _tlv(cert, bitString.$2 + 1);
      final nums = _inside(cert, rsa);
      List<int> value((int, int, int) t) {
        var v = cert.sublist(t.$2, t.$2 + t.$3).toList();
        while (v.length > 1 && v.first == 0) {
          v = v.sublist(1);
        }
        return v;
      }

      return (value(nums[0]), value(nums[1]));
    } catch (_) {
      return null;
    }
  }
}
