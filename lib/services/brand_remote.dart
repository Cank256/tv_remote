import 'package:flutter/foundation.dart';

import '../models.dart';
import 'wake_on_lan.dart';

enum RemoteStatus {
  idle,
  connecting,
  waitingForApproval, // the TV shows an "Allow?" popup
  waitingForCode, // the TV shows a code to type into the app
  connected,
  reconnecting,
  waking, // sending Wake-on-LAN and waiting for the TV to come up
  tvOff, // the user switched the TV off with the Power key
  error,
}

/// What every TV brand's remote does. The screens talk to [TvRemote], which
/// forwards to the brand remote for the TV in use.
///
/// Keys are the app's key names ([TvKey], Samsung's codes); each brand
/// translates them.
abstract class BrandRemote extends ChangeNotifier {
  TvBrand get brand;

  RemoteStatus status = RemoteStatus.idle;
  String message = '';
  String tvName = '';
  final List<String> log = [];

  /// Apps on the TV; a built-in list until the TV answers.
  List<TvApp> apps = const [];
  bool appsFromTv = false;
  bool loadingApps = false;

  /// True while a text box on the TV is waiting for input.
  bool tvWantsText = false;

  bool get isConnected => status == RemoteStatus.connected;
  String get ip;
  int get port;

  /// Whether this brand can open YouTube with a search (see [searchYouTube]).
  bool get supportsYouTubeSearch => false;

  /// When the user last pressed Power while connected. A drop shortly after
  /// means the TV switched off, not a network problem.
  DateTime? powerPressedAt;
  static const powerOffWindow = Duration(seconds: 90);

  @protected
  void logLine(String line) {
    final t = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    log.add('${two(t.hour)}:${two(t.minute)}:${two(t.second)}  $line');
    if (log.length > 300) log.removeAt(0);
    debugPrint('[remote] $line');
    notifyListeners();
  }

  @protected
  void setStatus(RemoteStatus s, [String msg = '']) {
    status = s;
    message = msg;
    notifyListeners();
  }

  @protected
  void fail(String error) {
    setStatus(RemoteStatus.error, error);
    logLine('ERROR: $error');
  }

  /// Whether a recent Power press explains a dropped connection.
  @protected
  bool droppedBecausePowerOff() {
    final pressed = powerPressedAt;
    if (pressed != null && DateTime.now().difference(pressed) < powerOffWindow) {
      powerPressedAt = null;
      logLine('TV switched off');
      setStatus(RemoteStatus.tvOff, '$tvName is off.');
      return true;
    }
    return false;
  }

  /// Connect to a TV we paired with before.
  Future<void> connectSaved(SavedTv tv);

  /// Connect to a TV found by a scan (pairs if needed).
  Future<void> connectDevice(TvDevice tv);

  /// The code shown on the TV, for brands that pair with a code
  /// ([RemoteStatus.waitingForCode]).
  void submitPairingCode(String code) {}

  void sendKey(String key);
  void requestApps();
  Future<void> launchApp(TvApp app);
  void sendText(String text);
  void endText() {}

  Future<bool> searchYouTube(String query) async => false;

  /// Stop connecting or disconnect. Nothing is reported as an error.
  void disconnect();

  /// Whether the TV answers on the network yet (used while waking it).
  Future<bool> isReachable(String ip);

  static const wakeTimeout = Duration(seconds: 45);
  int _wakeSession = 0;

  /// Connect to a saved TV, switching it on first if it's asleep: when the
  /// TV doesn't answer and its MAC is known, send Wake-on-LAN, wait for it to
  /// come up, then connect. Without a MAC this is a plain connect.
  Future<void> connectOrWake(SavedTv tv) async {
    if (!WakeOnLan.isValidMac(tv.mac)) return connectSaved(tv);
    final session = ++_wakeSession;
    tvName = tv.name;
    setStatus(RemoteStatus.connecting, 'Connecting to ${tv.name}…');
    final awake = await isReachable(tv.ip);
    // Cancelled (Cancel tapped or another TV picked) while checking?
    if (session != _wakeSession || status != RemoteStatus.connecting) return;
    if (awake) {
      await connectSaved(tv);
    } else {
      logLine('${tv.name} is not answering; switching it on');
      await powerOn(tv);
    }
  }

  /// Switch the TV on with Wake-on-LAN, wait until it answers, then connect.
  /// Keeps re-sending the packet, since a sleeping Wi-Fi radio can miss one.
  Future<void> powerOn(SavedTv tv) async {
    disconnect();
    final session = ++_wakeSession;
    tvName = tv.name;
    if (!WakeOnLan.isValidMac(tv.mac)) {
      fail('The TV\'s network address (MAC) isn\'t known yet. Connect to the TV '
          'once while it\'s on, then Turn on TV will work.');
      return;
    }
    logLine('Waking ${tv.name}: magic packet to ${tv.mac}');
    setStatus(RemoteStatus.waking, 'Turning on ${tv.name}…');
    final deadline = DateTime.now().add(wakeTimeout);
    var lastSent = DateTime.fromMillisecondsSinceEpoch(0);

    while (DateTime.now().isBefore(deadline)) {
      if (session != _wakeSession || status != RemoteStatus.waking) return; // cancelled
      if (DateTime.now().difference(lastSent) >= const Duration(seconds: 3)) {
        try {
          final n = await WakeOnLan.send(tv.mac, tvIp: tv.ip);
          logLine('Sent $n wake packets');
        } catch (e) {
          logLine('Could not send wake packet: $e');
        }
        lastSent = DateTime.now();
      }
      if (await isReachable(tv.ip)) {
        if (session != _wakeSession || status != RemoteStatus.waking) return;
        logLine('TV is up; connecting');
        await connectSaved(tv);
        return;
      }
      await Future.delayed(const Duration(milliseconds: 1500));
    }
    if (session == _wakeSession && status == RemoteStatus.waking) {
      fail(wakeHelp);
    }
  }

  /// Shown when Wake-on-LAN didn't bring the TV up.
  String get wakeHelp => 'The TV did not turn on. Check that the TV allows being '
      'switched on over the network, then try again.';
}
