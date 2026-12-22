
import 'dart:io';

import 'package:flutter/services.dart';

/// Opens [url] in the system browser (external app, not an in-app web view).
///
/// Linux uses `xdg-open`. Android uses an ACTION_VIEW intent via the existing
/// `fadm/native` MethodChannel (no extra plugin).
Future<void> openExternalUrl(String url) async {
  if (Platform.isLinux) {
    await Process.start('xdg-open', [url], mode: ProcessStartMode.detached);
    return;
  }
  if (Platform.isAndroid) {
    await const MethodChannel('fadm/native').invokeMethod('openUrl', {'url': url});
    return;
  }
}
