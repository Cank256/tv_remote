import 'package:flutter/foundation.dart';

import '../models.dart';
import 'android_tv_remote.dart';
import 'brand_remote.dart';
import 'lg_remote.dart';
import 'samsung_remote.dart';
import 'vidaa_remote.dart';

export 'brand_remote.dart' show RemoteStatus;

/// The remote the screens use. Holds one [BrandRemote] at a time, the one
/// for the brand of TV in use, and forwards everything to it.
class TvRemote extends ChangeNotifier {
  BrandRemote _active = SamsungRemote();

  TvRemote() {
    _active.addListener(notifyListeners);
  }

  BrandRemote get active => _active;
  TvBrand get brand => _active.brand;

  /// Switch to the remote for [brand] (no-op if it's already in use).
  BrandRemote _use(TvBrand brand) {
    if (_active.brand == brand) return _active;
    _active
      ..removeListener(notifyListeners)
      ..disconnect()
      ..dispose();
    _active = switch (brand) {
      TvBrand.samsung => SamsungRemote(),
      TvBrand.lg => LgRemote(),
      TvBrand.androidTv => AndroidTvRemote(),
      TvBrand.vidaa => VidaaRemote(),
    };
    _active.addListener(notifyListeners);
    notifyListeners();
    return _active;
  }

  RemoteStatus get status => _active.status;
  String get message => _active.message;
  String get tvName => _active.tvName;
  List<String> get log => _active.log;
  List<TvApp> get apps => _active.apps;
  bool get appsFromTv => _active.appsFromTv;
  bool get loadingApps => _active.loadingApps;
  bool get tvWantsText => _active.tvWantsText;
  bool get isConnected => _active.isConnected;
  String get ip => _active.ip;
  int get port => _active.port;
  bool get supportsYouTubeSearch => _active.supportsYouTubeSearch;

  /// True when a VIDAA TV refused the connection for want of a client
  /// certificate (the connection sheet then offers to import one).
  bool get needsVidaaCertificate {
    final a = _active;
    return a is VidaaRemote && a.needsCertificate;
  }

  Future<void> connectSaved(SavedTv tv) => _use(tv.brand).connectSaved(tv);
  Future<void> connectDevice(TvDevice tv) => _use(tv.brand).connectDevice(tv);
  Future<void> powerOn(SavedTv tv) => _use(tv.brand).powerOn(tv);

  /// Connect to a saved TV, switching it on first if it's asleep.
  Future<void> connectOrWake(SavedTv tv) => _use(tv.brand).connectOrWake(tv);
  void submitPairingCode(String code) => _active.submitPairingCode(code);
  void sendKey(String key) => _active.sendKey(key);
  void requestApps() => _active.requestApps();
  Future<void> launchApp(TvApp app) => _active.launchApp(app);
  void sendText(String text) => _active.sendText(text);
  void endText() => _active.endText();
  Future<bool> searchYouTube(String query) => _active.searchYouTube(query);
  void disconnect() => _active.disconnect();

  @override
  void dispose() {
    _active
      ..removeListener(notifyListeners)
      ..dispose();
    super.dispose();
  }
}
