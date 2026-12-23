import 'dart:io';
import 'dart:typed_data';

/// Sends Wake-on-LAN "magic packets" to switch a TV on.
///
/// A magic packet is 6 bytes of 0xFF followed by the target MAC address
/// repeated 16 times, broadcast over UDP. Samsung TVs on Wi-Fi only listen for
/// it while off if "Power On with Mobile" is enabled on the TV
/// (Settings → General → Network → Expert Settings).
class WakeOnLan {
  static final _macPattern = RegExp(r'^([0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}$');

  static bool isValidMac(String mac) => _macPattern.hasMatch(mac.trim());

  static Uint8List magicPacket(String mac) {
    final bytes = mac
        .trim()
        .split(RegExp('[:-]'))
        .map((h) => int.parse(h, radix: 16))
        .toList();
    final packet = Uint8List(6 + 16 * 6);
    for (var i = 0; i < 6; i++) {
      packet[i] = 0xFF;
    }
    for (var r = 0; r < 16; r++) {
      packet.setRange(6 + r * 6, 12 + r * 6, bytes);
    }
    return packet;
  }

  /// Broadcast the packet to the whole network and to the TV's subnet, on
  /// the usual WoL ports 9 and 7. Returns how many datagrams were sent.
  static Future<int> send(String mac, {required String tvIp}) async {
    if (!isValidMac(mac)) return 0;
    final packet = magicPacket(mac);
    final subnetBroadcast = '${tvIp.substring(0, tvIp.lastIndexOf('.'))}.255';
    final targets = {'255.255.255.255', subnetBroadcast, tvIp};

    final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    socket.broadcastEnabled = true;
    var sent = 0;
    try {
      for (final target in targets) {
        for (final port in const [9, 7]) {
          try {
            if (socket.send(packet, InternetAddress(target), port) > 0) sent++;
          } on SocketException {
            // e.g. a network that refuses the global broadcast: try the rest
          }
        }
      }
    } finally {
      socket.close();
    }
    return sent;
  }
}
