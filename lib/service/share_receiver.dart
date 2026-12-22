import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

/// Receives audio and video files shared to the app from other apps.
///
/// MainActivity copies the shared content into the cache folder and hands over
/// the path: pushed with `shared`, and kept for `takeSharedFile` until a push is
/// acknowledged, so a share that started the app is not lost.
class ShareReceiver {
  ShareReceiver({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('app.shadowing/share');

  final MethodChannel _channel;
  FutureOr<void> Function(File)? _onFile;
  // A push and a take can name the same copy; it is handled once while in flight.
  final _inFlight = <String>{};

  void listen(FutureOr<void> Function(File) onFile, {void Function()? onFailed}) {
    _onFile = onFile;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'shared') _deliver(call.arguments as String?);
      if (call.method == 'shareFailed') onFailed?.call();
    });
    takePending();
  }

  Future<void> takePending() async {
    _deliver(await _channel.invokeMethod<String>('takeSharedFile'));
  }

  void _deliver(String? path) {
    if (path == null || !_inFlight.add(path)) return;
    Future<void>.sync(() => _onFile?.call(File(path)))
        .whenComplete(() => _inFlight.remove(path));
  }
}
