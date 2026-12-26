import 'package:flutter/services.dart';

/// What only the Android side can tell or do; see MainActivity.
class Device {
  static const _channel = MethodChannel('app.shadowing/device');

  /// Whether sound goes to earbuds or headphones; null when the phone cannot
  /// be asked.
  Future<bool?> earbudsConnected() async {
    try {
      return await _channel.invokeMethod<bool>('earbudsConnected');
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// Puts the app behind the others, as the home button does.
  Future<void> moveToBack() => _channel.invokeMethod<void>('moveToBack');
}
