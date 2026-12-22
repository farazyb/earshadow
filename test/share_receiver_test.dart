// Intent: review finding on share-to-app: one share must be handled once even
// when MainActivity both pushes the copy and keeps it for takeSharedFile, and
// a second share with the same file name must not be dropped.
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

  test('a push the channel replays after listen, answered again by the take, is handled once',
      () async {
    final handled = <String>[];
    pending = '/cache/shared/a1/talk.mp4';

    // The handler returns at once, like the "set the server first" path.
    ShareReceiver().listen((file) => handled.add(file.path));
    await push('/cache/shared/a1/talk.mp4');
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    expect(handled, ['/cache/shared/a1/talk.mp4']);
  });

  test('two shares with the same file name have their own paths and are both handled',
      () async {
    final handled = <String>[];
    ShareReceiver().listen((File file) => handled.add(file.path));
    await Future<void>.delayed(Duration.zero);

    await push('/cache/shared/a1/talk.mp4');
    await push('/cache/shared/b2/talk.mp4');
    await Future<void>.delayed(Duration.zero);

    expect(handled, ['/cache/shared/a1/talk.mp4', '/cache/shared/b2/talk.mp4']);
  });
}
