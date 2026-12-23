// Intent: the captain's ask for the phone side of the processing service, "share-to-app
// for files and a library list read aloud", with packs "that the phone downloads for
// offline practice". Also the access limit: the phone says aloud when the server
// refuses it.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:screenless_shadowing/pack/pack.dart';
import 'package:screenless_shadowing/service/service_client.dart';
import 'package:screenless_shadowing/service/service_controller.dart';

import 'support/fake_service.dart';

void main() {
  late FakeService service;
  late Directory root;
  late Directory inbox;
  late InstantSpeaker speaker;
  var installed = 0;

  ServiceController controller({String token = testToken, String? address}) =>
      ServiceController(
        client: ServiceClient(address ?? service.url.toString(), token),
        speaker: speaker,
        packsRoot: () async => root,
        pollEvery: const Duration(milliseconds: 10),
        onPackInstalled: () => installed++,
      );

  /// A phone-side copy of a real clip, as MainActivity leaves in the cache.
  Future<File> sharedCopy([String name = '003.mp3']) =>
      File('assets/packs/gettysburg/clips/003.mp3').copy('${inbox.path}/$name');

  setUp(() async {
    service = await FakeService.start();
    root = await Directory.systemTemp.createTemp('packs');
    inbox = await Directory.systemTemp.createTemp('inbox');
    speaker = InstantSpeaker();
    installed = 0;
  });

  tearDown(() async {
    await service.stop();
    await root.delete(recursive: true);
    await inbox.delete(recursive: true);
  });

  test('reads the library aloud in order with minutes and what is done', () async {
    await controller().readLibraryAloud();

    expect(
      speaker.spoken.single,
      'The library has 2 recordings. '
      '1: Declaration of Independence, about 10 minutes. '
      '2: Gettysburg Address, about 2 minutes, already on the server.',
    );
  });

  test('a shared file is uploaded, processed, downloaded and announced', () async {
    final shared = await sharedCopy();
    final size = await shared.length();

    await controller().processSharedFile(shared);

    expect(service.uploads.single.filename, '003.mp3');
    expect(service.uploads.single.title, '003');
    expect(service.uploads.single.bytes, greaterThan(size));
    expect(speaker.spoken.first, startsWith('Processing 003 has started'));
    expect(speaker.spoken.last, '003 is ready. Start a session to practise it.');
    expect(installed, 1);

    // The downloaded folder is a pack the app's own parser accepts.
    final dir = Directory('${root.path}/gettysburg-sample');
    final json = jsonDecode(await File('${dir.path}/manifest.json').readAsString());
    final pack = Pack.fromJson(
      json as Map<String, dynamic>,
      PackLocation.directory(dir.path.replaceAll('\\', '/')),
    );
    expect(pack.sentences, hasLength(9));
    for (final s in pack.sentences) {
      expect(await File('${dir.path}/${s.audio}').exists(), isTrue, reason: s.id);
    }
  });

  test('a link shared from the YouTube app is sent to the service and the pack is announced by the video title',
      () async {
    service.jobSteps = [
      {'state': 'running', 'message': 'Fetching the audio from YouTube'},
      {'state': 'done', 'message': 'Done', 'packId': 'gettysburg-sample', 'title': 'Why we practise'},
    ];

    await controller().processSharedText(
        'Why we practise - Jane Doe https://youtu.be/jNQXAC9IVRw?si=abc');

    expect(service.youtubeLinks, ['https://youtu.be/jNQXAC9IVRw?si=abc']);
    expect(speaker.spoken.last, 'Why we practise is ready. Start a session to practise it.');
    expect(await File('${root.path}/gettysburg-sample/manifest.json').exists(), isTrue);
  });

  test('a failed YouTube fetch is spoken in the service words and installs nothing', () async {
    service.jobSteps = [
      {'state': 'failed', 'message': 'That video is private'},
    ];

    await controller().processSharedText('https://www.youtube.com/watch?v=jNQXAC9IVRw');

    expect(speaker.spoken.last, 'Processing YouTube video failed: That video is private.');
    expect(root.listSync(), isEmpty);
  });

  test('shared text without a YouTube link is not sent anywhere and is spoken', () async {
    await controller().processSharedText('Dinner at 8 https://example.com/menu');

    expect(service.youtubeLinks, isEmpty);
    expect(speaker.spoken.single, 'That share holds no YouTube link.');
  });

  test('a library item is processed and downloaded', () async {
    const item = LibraryItem(
        id: 'declaration', title: 'Declaration of Independence', minutes: 10, packId: null);

    await controller().processLibraryItem(item);

    expect(speaker.spoken.last,
        'Declaration of Independence is ready. Start a session to practise it.');
    expect(await File('${root.path}/gettysburg-sample/manifest.json').exists(), isTrue);
  });

  test('a failed job is spoken with the service reason and installs nothing', () async {
    service.jobSteps = [
      {'state': 'failed', 'message': 'the file has no audio track'},
    ];

    await controller().processSharedFile(await sharedCopy());

    expect(speaker.spoken.last, 'Processing 003 failed: the file has no audio track.');
    expect(installed, 0);
    expect(root.listSync(), isEmpty);
  });

  test('a download that breaks halfway leaves no pack folder behind', () async {
    service.missingClips.add('005.mp3');

    await controller().processSharedFile(await sharedCopy());

    expect(speaker.spoken.last, 'The server answered 404.');
    expect(root.listSync(), isEmpty);
  });

  test('says so aloud when the server rejects the token', () async {
    await controller(token: 'wrong').readLibraryAloud();

    expect(speaker.spoken.single,
        'The server did not accept the access token. Check the server address in settings.');
  });

  test('says so aloud when the server cannot be reached', () async {
    final dead = await FakeService.start();
    final address = dead.url.toString();
    await dead.stop();

    await controller(address: address).processSharedFile(await sharedCopy());

    expect(speaker.spoken.single, 'Could not reach the server.');
  });

  test('syncing downloads packs the phone lacks and skips ones it has', () async {
    await controller().syncPacks();
    expect(speaker.spoken.last, 'Downloaded 1 new pack.');

    await controller().syncPacks();
    expect(speaker.spoken.last, 'Your phone already has every pack.');
    expect(installed, 1);
  });

  // Review finding: failures a learner could not see must still be spoken.
  group('failures are spoken, never thrown', () {
    const hint = ' Check the server address in settings.';

    test('an address typed without http://', () async {
      await controller(address: '192.168.1.20:8765').readLibraryAloud();

      expect(speaker.spoken.single,
          'The server address must start with http:// and name the computer.$hint');
    });

    test('a connection that dies while the answer is being read', () async {
      service.dropLibraryBody = true;

      await controller().readLibraryAloud();

      expect(speaker.spoken.single, 'The connection to the server broke.$hint');
    });

    test('an answer that is not JSON', () async {
      service.libraryBody = '<html>Bad gateway</html>';

      await controller().readLibraryAloud();

      expect(speaker.spoken.single,
          'The server sent an answer the app could not read.$hint');
    });
  });

  test('a library item the server already made is downloaded, not processed again',
      () async {
    service.jobSteps = [
      {'state': 'failed', 'message': 'processing must not run'},
    ];
    const item = LibraryItem(
        id: 'gettysburg', title: 'Gettysburg Address', minutes: 2, packId: 'gettysburg-sample');

    await controller().processLibraryItem(item);

    expect(speaker.spoken, [
      'Downloading Gettysburg Address.',
      'Gettysburg Address is ready. Start a session to practise it.',
    ]);
    expect(await File('${root.path}/gettysburg-sample/manifest.json').exists(), isTrue);
  });

  test('the phone copy of a shared file is deleted once the job ends', () async {
    // MainActivity puts each share in a folder of its own under cache/shared.
    final folder = await Directory('${inbox.path}/shared/9f2c').create(recursive: true);
    final copy = await File('assets/packs/gettysburg/clips/003.mp3')
        .copy('${folder.path}/shared.mp3');
    final other = await Directory.systemTemp.createTemp('packs-other');
    addTearDown(() => other.delete(recursive: true));
    final c = ServiceController(
      client: ServiceClient(service.url.toString(), testToken),
      speaker: speaker,
      packsRoot: () async => other,
      pollEvery: const Duration(milliseconds: 10),
    );

    await c.processSharedFile(copy);

    expect(await copy.exists(), isFalse);
    expect(await folder.exists(), isFalse);
    expect(service.uploads.single.filename, 'shared.mp3');
  });
}
