import 'dart:io';

import 'package:flutter/services.dart';

/// Receives audio and video files shared to the app from other apps.
///
/// MainActivity copies the shared content into the cache folder and hands over
/// the path: pushed with `shared` while the app runs, or kept for
/// `takeSharedFile` when the share started the app.
class ShareReceiver {
  ShareReceiver({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('app.shadowing/share');

  final MethodChannel _channel;
  void Function(File)? _onFile;

  void listen(void Function(File) onFile, {void Function()? onFailed}) {
    _onFile = onFile;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'shared') await _deliver(call.arguments as String?);
      if (call.method == 'shareFailed') onFailed?.call();
    });
    takePending();
  }

  Future<void> takePending() async {
    _deliver(await _channel.invokeMethod<String>('takeSharedFile'));
  }

  Future<void> _deliver(String? path) async {
    if (path == null) return;
    // Clear the copy MainActivity kept, so a push and a later take do not both fire.
    await _channel.invokeMethod<String>('takeSharedFile');
    _onFile?.call(File(path));
  }
}
