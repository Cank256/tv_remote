import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models.dart';

/// Finds Samsung Smart TVs on the local network.
///
/// Every Tizen TV answers an unauthenticated GET on http://IP:8001/api/v2/
/// with JSON describing itself. Probing that endpoint finds TVs without
/// triggering a pairing popup, and gives us the real name and model.
class TvScanner {
  static const _probeTimeout = Duration(milliseconds: 1500);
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
    final total = prefixes.length * hostList.length;
    var done = 0;

    for (final p in prefixes) {
      log?.call('Scanning $p.x (${hostList.length} addresses)');
      for (var i = 0; i < hostList.length; i += _batchSize) {
        if (_cancelled) return found;
        final batch = hostList.skip(i).take(_batchSize);
        final results = await Future.wait(batch.map((h) => probe('$p.$h')));
        for (final tv in results.whereType<TvDevice>()) {
          found.add(tv);
          log?.call('Found ${tv.name} (${tv.model}) at ${tv.ip}');
          onFound?.call(tv);
        }
        done += batch.length;
        onProgress?.call(done / total);
      }
      if (found.isNotEmpty) break; // don't try the fallback guesses
    }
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
