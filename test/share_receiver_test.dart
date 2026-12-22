// Intent: review finding on share-to-app: one share must be handled once even
// when MainActivity both pushes the copy and keeps it for takeSharedFile, and
// a share that arrives while the app is already running must reach Dart.
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:screenless_shadowing/service/share_receiver.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('app.shadowing/share');
  late String? pending;

  setUp(() {
    pending = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'takeSharedFile') return null;
      final path = pending;
      pending = null;
      return path;
    });
  });

  Future<void> push(String path) async {
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
            channel.name,
            const StandardMethodCodec()
                .encodeMethodCall(MethodCall('shared', path)),
            (_) {});
  }

  test('a copy that is both pushed and taken is handled once while in flight',
      () async {
    final handled = <String>[];
    final release = Completer<void>();
    pending = '/cache/shared/talk.mp4';

    ShareReceiver().listen((file) async {
      handled.add(file.path);
      await release.future;
    });
    await push('/cache/shared/talk.mp4');
    await Future<void>.delayed(Duration.zero);

    expect(handled, ['/cache/shared/talk.mp4']);
    release.complete();
  });

  test('a share pushed to a running app is delivered, and the same name again later',
      () async {
    final handled = <String>[];
    final receiver = ShareReceiver();
    receiver.listen((File file) => handled.add(file.path));
    await Future<void>.delayed(Duration.zero);

    await push('/cache/shared/talk.mp4');
    await Future<void>.delayed(Duration.zero);
    await push('/cache/shared/talk.mp4');
    await Future<void>.delayed(Duration.zero);

    expect(handled, ['/cache/shared/talk.mp4', '/cache/shared/talk.mp4']);
  });
}
