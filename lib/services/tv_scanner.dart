import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models.dart';

/// Finds Smart TVs on the local network, without triggering any pairing
/// popup:
/// - Samsung (Tizen): GET http://IP:8001/api/v2/ returns JSON with the name
///   and model.
/// - LG (webOS): answers an SSDP search for its "second screen" service, and
///   listens on port 3001 (or 3000 on older sets).
/// - Google TV / Android TV: the remote service listens on ports 6466/6467;
///   the Cast service on 8008 gives the name.
/// - Hisense / VIDAA: MQTT on port 36669.
class TvScanner {
  static const _probeTimeout = Duration(milliseconds: 1500);
  static const _portTimeout = Duration(milliseconds: 900);
  static const _batchSize = 32;
  static const _fallbackPrefixes = ['192.168.1', '192.168.0', '10.0.0', '192.168.2'];

  /// Host numbers routers commonly hand out; tried first in a quick scan.
  static const commonHosts = [
    100, 101, 102, 103, 104, 105, 106, 107, 108, 109, 110, 111, 112, 113, 114, 115,
    120, 125, 130, 150, 200, 201, 250,
    2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 20, 21, 22, 23, 24, 25, 30, 40, 50,
    51, 52, 53, 54, 55, 60, 61, 62, 63, 64, 65, 66, 67, 68, 69, 70, 75, 80, 85, 90, 95,
  ];

  bool _cancelled = false;

  void cancel() => _cancelled = true;

  /// The phone's own /24 prefix (e.g. "192.168.1"), read from its network
  /// interfaces. Prefers Wi-Fi interfaces; ignores mobile data and loopback.
  static Future<String?> localPrefix() async {
    try {
      final interfaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
      String? fallback;
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          final ip = addr.address;
          if (!_isPrivate(ip)) continue;
          final prefix = ip.substring(0, ip.lastIndexOf('.'));
          final n = iface.name.toLowerCase();
          if (n.startsWith('wlan') || n.startsWith('en') || n.startsWith('wl')) {
            return prefix;
          }
          fallback ??= prefix;
        }
      }
      return fallback;
    } catch (_) {
      return null;
    }
  }

  static bool _isPrivate(String ip) {
    if (ip.startsWith('192.168.') || ip.startsWith('10.')) return true;
    final m = RegExp(r'^172\.(\d+)\.').firstMatch(ip);
    if (m != null) {
      final second = int.parse(m.group(1)!);
      return second >= 16 && second <= 31;
    }
    return false;
  }

  /// Ask one address whether it is a TV of any supported brand.
  static Future<TvDevice?> probeAny(String ip) async {
    final checks = await Future.wait([
      probe(ip),
      _open(ip, 3001),
      _open(ip, 3000),
      _open(ip, 6466),
      _open(ip, 6467),
      _open(ip, 36669),
    ]);
    if (checks[0] is TvDevice) return checks[0] as TvDevice;
    bool on(int i) => checks[i] == true;
    if (on(5)) return _vidaa(ip);
    if (on(3) && on(4)) return _androidTv(ip);
    if (on(1) || (on(2) && await _looksLikeLg(ip))) {
      return TvDevice(ip: ip, name: 'LG TV', model: 'webOS', brand: TvBrand.lg);
    }
    return null;
  }

  static Future<bool> _open(String ip, int port) async {
    try {
      final s = await Socket.connect(ip, port, timeout: _portTimeout);
      s.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// webOS answers a plain HTTP request on its SSAP port with "Hello world";
  /// other software on port 3000 (dev servers) answers differently.
  static Future<bool> _looksLikeLg(String ip) async {
    final body = await _get('http://$ip:3000/');
    return body != null && body.toLowerCase().contains('hello world');
  }

  static Future<String?> _get(String url) async {
    final client = HttpClient()..connectionTimeout = _probeTimeout;
    try {
      final req = await client.getUrl(Uri.parse(url)).timeout(_probeTimeout);
      final res = await req.close().timeout(_probeTimeout);
      final body = await res.transform(utf8.decoder).join().timeout(_probeTimeout);
      return res.statusCode == 200 ? body : null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  static Future<TvDevice> _androidTv(String ip) async {
    String name = 'Android TV';
    final info = await _get('http://$ip:8008/setup/eureka_info');
    if (info != null) {
      try {
        final n = (jsonDecode(info) as Map)['name'];
        if (n is String && n.isNotEmpty) name = n;
      } catch (_) {}
    }
    return TvDevice(ip: ip, name: name, model: 'Google TV / Android TV', brand: TvBrand.androidTv);
  }

  static Future<TvDevice> _vidaa(String ip) async {
    var name = 'Hisense TV';
    final xml = await _get('http://$ip:38400/MediaServer/rendererdevicedesc.xml');
    final friendly = xml == null
        ? null
        : RegExp(r'<friendlyName>([^<]+)</friendlyName>').firstMatch(xml)?.group(1)?.trim();
    if (friendly != null && friendly.isNotEmpty && friendly != 'Smart TV') {
      name = _unescape(friendly);
    }
    return TvDevice(ip: ip, name: name, model: 'VIDAA', brand: TvBrand.vidaa);
  }

  /// LG TVs answer this SSDP search; the reply's description has the name.
  static Future<List<TvDevice>> _ssdpLg({Duration wait = const Duration(seconds: 3)}) async {
    final found = <String, TvDevice>{};
    RawDatagramSocket? socket;
    try {
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      const search = 'M-SEARCH * HTTP/1.1\r\n'
          'HOST: 239.255.255.250:1900\r\n'
          'MAN: "ssdp:discover"\r\n'
          'MX: 2\r\n'
          'ST: urn:lge-com:service:webos-second-screen:1\r\n\r\n';
      final locations = <String, String>{};
      socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        final dg = socket?.receive();
        if (dg == null) return;
        final text = utf8.decode(dg.data, allowMalformed: true);
        if (!text.toLowerCase().contains('webos-second-screen')) return;
        final loc = RegExp(r'^location:\s*(\S+)', caseSensitive: false, multiLine: true)
            .firstMatch(text)
            ?.group(1);
        locations[dg.address.address] = loc ?? '';
      });
      for (var i = 0; i < 2; i++) {
        socket.send(utf8.encode(search), InternetAddress('239.255.255.250'), 1900);
        await Future.delayed(wait ~/ 2);
      }
      for (final e in locations.entries) {
        var name = 'LG TV';
        if (e.value.isNotEmpty) {
          final xml = await _get(e.value);
          final n = xml == null
              ? null
              : RegExp(r'<friendlyName>([^<]+)</friendlyName>').firstMatch(xml)?.group(1);
          if (n != null && n.trim().isNotEmpty) name = _unescape(n.trim());
        }
        found[e.key] = TvDevice(ip: e.key, name: name, model: 'webOS', brand: TvBrand.lg);
      }
    } catch (_) {
      // Multicast not available; the address sweep still finds LG TVs.
    } finally {
      socket?.close();
    }
    return found.values.toList();
  }

  /// Ask one address whether it is a Samsung TV.
  static Future<TvDevice?> probe(String ip) async {
    final client = HttpClient()..connectionTimeout = _probeTimeout;
    try {
      final req = await client
          .getUrl(Uri.parse('http://$ip:8001/api/v2/'))
          .timeout(_probeTimeout);
      final res = await req.close().timeout(_probeTimeout);
      if (res.statusCode != 200) return null;
      final body = await res.transform(utf8.decoder).join().timeout(_probeTimeout);
      final info = jsonDecode(body) as Map<String, dynamic>;
      final device = (info['device'] as Map?)?.cast<String, dynamic>() ?? {};
      final isSamsung = device['OS'] == 'Tizen' ||
          device['modelName'] != null ||
          RegExp('samsung', caseSensitive: false)
              .hasMatch('${info['type'] ?? ''} ${info['name'] ?? ''}');
      if (!isSamsung) return null;
      return TvDevice(
        ip: ip,
        name: _unescape((device['name'] ?? info['name'] ?? 'Samsung TV').toString()),
        model: (device['modelName'] ?? 'Smart TV').toString(),
        brand: TvBrand.samsung,
        tokenAuth: device['TokenAuthSupport'] == 'true',
        mac: (device['wifiMac'] ?? device['mac'] ?? '').toString(),
      );
    } catch (_) {
      return null; // refused, timed out or not a TV
    } finally {
      client.close(force: true);
    }
  }

  /// Scan [hosts] on the phone's subnet (or common subnets if unknown).
  /// Reports each TV as soon as it is found, and progress from 0 to 1.
  Future<List<TvDevice>> scan({
    List<int>? hosts,
    void Function(TvDevice tv)? onFound,
    void Function(double progress)? onProgress,
    void Function(String message)? log,
  }) async {
    _cancelled = false;
    final hostList = hosts ?? List<int>.generate(254, (i) => i + 1);
    final prefix = await localPrefix();
    final prefixes = prefix != null ? [prefix] : _fallbackPrefixes;
    log?.call(prefix != null
        ? 'Phone is on $prefix.x'
        : 'Could not read phone IP; trying common ranges');

    final found = <TvDevice>[];
    void add(TvDevice tv) {
      final i = found.indexWhere((t) => t.ip == tv.ip);
      if (i >= 0) {
        // SSDP gives LG's real name; keep it over the sweep's generic one.
        if (tv.brand == TvBrand.lg && tv.name != 'LG TV') found[i] = tv;
        if (found[i] != tv) return;
      } else {
        found.add(tv);
      }
      log?.call('Found ${tv.brand.label}: ${tv.name} at ${tv.ip}');
      onFound?.call(tv);
    }

    final ssdp = _ssdpLg().then((tvs) {
      if (!_cancelled) tvs.forEach(add);
    });
    final total = prefixes.length * hostList.length;
    var done = 0;

    for (final p in prefixes) {
      log?.call('Scanning $p.x (${hostList.length} addresses)');
      for (var i = 0; i < hostList.length; i += _batchSize) {
        if (_cancelled) return found;
        final batch = hostList.skip(i).take(_batchSize);
        final results = await Future.wait(batch.map((h) => probeAny('$p.$h')));
        results.whereType<TvDevice>().forEach(add);
        done += batch.length;
        onProgress?.call(done / total);
      }
      if (found.isNotEmpty) break; // don't try the fallback guesses
    }
    await ssdp;
    return found;
  }

  /// Samsung returns names HTML-escaped, e.g. "[TV] Living &amp; Room".
  static String _unescape(String s) => s
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&amp;', '&');
}
