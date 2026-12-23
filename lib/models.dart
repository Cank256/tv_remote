/// The TV makes the app can talk to. Each speaks its own protocol.
enum TvBrand {
  samsung('Samsung', 'Samsung TV'),
  lg('LG', 'LG TV'),
  androidTv('Google TV / Android TV', 'Android TV'),
  vidaa('VIDAA (Hisense)', 'VIDAA TV');

  final String label;
  final String defaultName;
  const TvBrand(this.label, this.defaultName);

  static TvBrand fromName(Object? name) =>
      TvBrand.values.firstWhere((b) => b.name == name, orElse: () => TvBrand.samsung);
}

/// A TV found on the network.
class TvDevice {
  final String ip;
  final String name;
  final String model;
  final TvBrand brand;

  /// Samsung 2018+ TVs report TokenAuthSupport; they pair on the secure
  /// port 8002.
  final bool tokenAuth;

  /// Network card MAC (e.g. "AA:BB:CC:DD:EE:FF"), used to wake the TV.
  final String mac;

  const TvDevice({
    required this.ip,
    required this.name,
    required this.model,
    this.brand = TvBrand.samsung,
    this.tokenAuth = true,
    this.mac = '',
  });
}

/// What we remember about the TV we last paired with.
class SavedTv {
  final String ip;
  final TvBrand brand;

  /// The pairing key the TV issued: Samsung token or LG client key. '' if
  /// none.
  final String token;
  final int port; // the port that worked last time (brand-specific)
  final String name;
  final String mac; // '' if unknown; needed for Wake-on-LAN

  /// Other pairing data, by brand: the Android TV client certificate and key,
  /// the VIDAA client id and access token.
  final Map<String, String> extra;

  const SavedTv({
    required this.ip,
    required this.token,
    required this.port,
    required this.name,
    this.brand = TvBrand.samsung,
    this.mac = '',
    this.extra = const {},
  });

  Map<String, dynamic> toJson() => {
        'ip': ip,
        'brand': brand.name,
        'token': token,
        'port': port,
        'name': name,
        'mac': mac,
        'extra': extra,
      };

  static SavedTv? fromJson(Map<String, dynamic> j) {
    final ip = j['ip'];
    if (ip is! String || ip.isEmpty) return null;
    final brand = TvBrand.fromName(j['brand']); // older saves are Samsung
    final extra = j['extra'];
    return SavedTv(
      ip: ip,
      brand: brand,
      token: (j['token'] ?? '').toString(),
      port: j['port'] is int ? j['port'] as int : 0,
      name: (j['name'] ?? brand.defaultName).toString(),
      mac: (j['mac'] ?? '').toString(),
      extra: extra is Map
          ? extra.map((k, v) => MapEntry(k.toString(), v.toString()))
          : const {},
    );
  }
}

/// The app's key names (Samsung Tizen key codes). Other brands translate
/// them to their own codes.
class TvKey {
  static const power = 'KEY_POWER';
  static const up = 'KEY_UP';
  static const down = 'KEY_DOWN';
  static const left = 'KEY_LEFT';
  static const right = 'KEY_RIGHT';
  static const enter = 'KEY_ENTER';
  static const back = 'KEY_RETURN';
  static const home = 'KEY_HOME';
  static const source = 'KEY_SOURCE';
  static const menu = 'KEY_MENU';
  static const volUp = 'KEY_VOLUP';
  static const volDown = 'KEY_VOLDOWN';
  static const mute = 'KEY_MUTE';
  static const chUp = 'KEY_CHUP';
  static const chDown = 'KEY_CHDOWN';
  static const play = 'KEY_PLAY';
  static const pause = 'KEY_PAUSE';
  static const stop = 'KEY_STOP';
  static const rewind = 'KEY_REWIND';
  static const fastForward = 'KEY_FF';
  static const guide = 'KEY_GUIDE';
  static const info = 'KEY_INFO';
  static const tools = 'KEY_TOOLS';
  static const exit = 'KEY_EXIT';
  static const red = 'KEY_RED';
  static const green = 'KEY_GREEN';
  static const yellow = 'KEY_YELLOW';
  static const blue = 'KEY_CYAN'; // Samsung calls the blue key "cyan"

  /// KEY_0 … KEY_9.
  static String digit(int n) => 'KEY_$n';
}

/// An app on the TV that can be launched.
class TvApp {
  final String id;
  final String name;

  /// From the TV's app list: 2 = web app (launched as DEEP_LINK),
  /// 4 = native app (NATIVE_LAUNCH). Unknown apps default to DEEP_LINK.
  final int type;

  const TvApp({required this.id, required this.name, this.type = 2});

  String get actionType => type == 4 ? 'NATIVE_LAUNCH' : 'DEEP_LINK';

  /// Used when the TV doesn't return its installed-app list. Samsung Tizen
  /// app IDs for the most common streaming apps.
  static const fallback = [
    TvApp(id: '11101200001', name: 'Netflix'),
    TvApp(id: '111299001912', name: 'YouTube'),
    TvApp(id: '3201512006785', name: 'Prime Video'),
    TvApp(id: '3201901017640', name: 'Disney+'),
    TvApp(id: '3201606009684', name: 'Spotify'),
    TvApp(id: '3201807016597', name: 'Apple TV'),
    TvApp(id: 'org.tizen.browser', name: 'Internet', type: 4),
  ];

  /// Known Tizen app IDs to check one by one when the TV won't list its apps
  /// (some models ignore that request). IDs that aren't installed answer 404
  /// and are left out, so a wrong or outdated ID here is harmless.
  static const candidates = [
    '11101200001', '3201907018807', // Netflix (older / newer builds)
    '111299001912', // YouTube
    '3201512006785', '3201910019365', // Prime Video
    '3201901017640', // Disney+
    '3201606009684', // Spotify
    '3201807016597', // Apple TV
    '3201908019041', // Apple Music
    '3201512006963', // Plex
    '3201601007230', // HBO Max
    '3201601007625', // Hulu
    '3201504001965', // Tubi
    '3201808016802', // Pluto TV
    '3201710015037', // Samsung TV Plus / Gallery
    '3202203026841', // Twitch
    '3201711015226', // Deezer
    '3201506003488', // Facebook Watch
    '111477001080', // YouTube Kids
    '3201703012079', // DAZN
    '3202011022131', // Showmax
    '3201807016598', // Netflix Kids / regional
    'org.tizen.browser', '3202010022079', // Internet browser
  ];
}
