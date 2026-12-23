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
  // The activity gives every share its own path, and a push and a take can
  // both carry it (the channel buffer replays a push sent before listen), so
  // each path is handled once.
  final _delivered = <String>{};
  FutureOr<void> Function(String)? _onText;

  /// `onText` receives text shared from another app, such as the YouTube
  /// app's link; the receiver does not judge what the text holds.
  void listen(
    FutureOr<void> Function(File) onFile, {
    FutureOr<void> Function(String)? onText,
    void Function()? onFailed,
  }) {
    _onFile = onFile;
    _onText = onText;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'shared') _deliver(call.arguments as String?);
      if (call.method == 'sharedText') _deliverText(call.arguments as Map?);
      if (call.method == 'shareFailed') onFailed?.call();
    });
    takePending();
  }

  Future<void> takePending() async {
    _deliver(await _channel.invokeMethod<String>('takeSharedFile'));
    _deliverText(await _channel.invokeMethod<Map>('takeSharedText'));
  }

  // The same share can arrive by push and by take, so its id is handled once;
  // sharing the same link again is a new share with a new id.
  void _deliverText(Map? share) {
    if (share == null || !_delivered.add('text:${share['id']}')) return;
    _onText?.call(share['text'] as String);
  }

  void _deliver(String? path) {
    if (path == null || !_delivered.add(path)) return;
    _onFile?.call(File(path));
  }
}
