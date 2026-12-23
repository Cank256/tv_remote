import 'dart:io';

import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

/// Shares this app with someone else.
///
/// On Android it sends the installed APK itself through the share sheet
/// (Nearby Share, Bluetooth, WhatsApp, email...), so the other person can
/// install it without a store. iOS apps can't share their own install file,
/// so there (and if the APK can't be read) it shares the project link.
class AppShare {
  static const version = '0.1.0';
  static const repoUrl = 'https://github.com/Cank256/tv_remote';
  static const _channel = MethodChannel('dev.tvremote/app');

  static const _installHelp = 'To install: open the file, and if your phone asks, allow '
      'installing apps from this source. Then open TV Remote with your phone on '
      'the same Wi-Fi as your TV.';

  /// Opens the share sheet. [origin] positions the sheet on iPad.
  /// Returns a message for the user when sharing couldn't be done as asked.
  static Future<String?> share({Rect? origin}) async {
    if (Platform.isAndroid) {
      try {
        final info = await _channel.invokeMapMethod<String, dynamic>('apkInfo');
        final path = info?['path'] as String?;
        final split = info?['split'] == true;
        if (path != null && !split && File(path).existsSync()) {
          await SharePlus.instance.share(ShareParams(
            files: [XFile(path, mimeType: 'application/vnd.android.package-archive')],
            fileNameOverrides: ['TV-Remote-$version.apk'],
            subject: 'TV Remote app',
            text: 'TV Remote: control your Smart TV from your phone '
                '(Samsung, LG, Google TV / Android TV, VIDAA). $_installHelp',
            sharePositionOrigin: origin,
          ));
          return null;
        }
      } on PlatformException catch (_) {
        // Fall through to the link.
      } on MissingPluginException catch (_) {}
      await _shareLink(origin);
      return 'This copy of the app can\'t be shared as a file, so a link was shared instead.';
    }
    await _shareLink(origin);
    return null;
  }

  static Future<void> _shareLink(Rect? origin) => SharePlus.instance.share(ShareParams(
        subject: 'TV Remote app',
        text: 'TV Remote: a free, open-source remote for Smart TVs (Samsung, LG, '
            'Google TV / Android TV, VIDAA). Get it here: $repoUrl',
        sharePositionOrigin: origin,
      ));
}
