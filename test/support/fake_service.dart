import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:screenless_shadowing/engine/ports.dart';

/// Speaks instantly and records what was said.
class InstantSpeaker implements CueSpeaker {
  final spoken = <String>[];

  @override
  Future<void> speak(String text, {String? language}) async =>
      spoken.add(text);

  @override
  Future<void> stop() async {}
}

const testToken = 'a-long-secret-token-1234';

/// A stand-in for the processing service's HTTP API, serving the bundled
/// Gettysburg sample pack (a real recording) as the finished pack.
///
/// The real service is exercised by `service/tests` and the emulator run; this
/// fake only fixes the wire shapes the app depends on.
class FakeService {
  FakeService._(this._server);

  final HttpServer _server;
  final youtubeLinks = <String>[];
  final uploads = <({String filename, int bytes, String title})>[];

  /// Job states returned one per poll; the last repeats.
  List<Map<String, dynamic>> jobSteps = [
    {'state': 'running', 'message': 'Transcribing'},
    {'state': 'done', 'message': 'Done', 'packId': 'gettysburg-sample'},
  ];

  /// Clip file names the server answers 404 for, to cut a download short.
  final missingClips = <String>{};
  var _polls = 0;

  /// What /library answers instead of the list: a body that is not JSON, or a
  /// connection that dies halfway through the body.
  String? libraryBody;
  var dropLibraryBody = false;

  Uri get url => Uri.parse('http://127.0.0.1:${_server.port}/');

  static Future<FakeService> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final s = FakeService._(server);
    server.listen(s._handle);
    return s;
  }

  Future<void> stop() => _server.close(force: true);

  static const _library = [
    {'id': 'declaration', 'title': 'Declaration of Independence', 'minutes': 10, 'packId': null},
    {'id': 'gettysburg', 'title': 'Gettysburg Address', 'minutes': 2, 'packId': 'gettysburg-sample'},
  ];

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    if (req.headers.value('authorization') != 'Bearer $testToken') {
      res.statusCode = 401;
      await res.close();
      return;
    }
    final path = req.uri.path;
    void json(Object body, [int status = 200]) {
      res.statusCode = status;
      res.headers.contentType = ContentType.json;
      res.write(jsonEncode(body));
    }

    if (path == '/library' && dropLibraryBody) {
      final socket = await res.detachSocket(writeHeaders: false);
      socket.write('HTTP/1.1 200 OK\r\ncontent-type: application/json\r\n'
          'content-length: 1000\r\n\r\n[{"id":');
      await socket.flush();
      socket.destroy();
      return;
    } else if (path == '/library' && libraryBody != null) {
      res.write(libraryBody);
    } else if (path == '/library') {
      json(_library);
    } else if (path.startsWith('/library/') && path.endsWith('/process')) {
      _polls = 0;
      json({'id': 'job1', 'state': 'queued', 'message': 'Waiting', 'packId': null, 'title': 'x'}, 202);
    } else if (path == '/jobs' && req.method == 'POST') {
      final body = await req.fold<List<int>>([], (a, b) => a..addAll(b));
      final text = latin1.decode(body);
      final filename = RegExp(r'filename="([^"]*)"').firstMatch(text)!.group(1)!;
      final title = RegExp(r'name="title"\r\n\r\n([^\r]*)').firstMatch(text)!.group(1)!;
      uploads.add((filename: filename, bytes: body.length, title: title));
      _polls = 0;
      json({'id': 'job1', 'state': 'queued', 'message': 'Waiting', 'packId': null, 'title': title}, 202);
    } else if (path == '/youtube' && req.method == 'POST') {
      final body = jsonDecode(await utf8.decoder.bind(req).join()) as Map<String, dynamic>;
      youtubeLinks.add(body['url'] as String);
      _polls = 0;
      json({'id': 'job1', 'state': 'queued', 'message': 'Waiting', 'packId': null, 'title': 'YouTube video'}, 202);
    } else if (path == '/jobs/job1') {
      final step = jobSteps[_polls < jobSteps.length ? _polls : jobSteps.length - 1];
      _polls++;
      json({'id': 'job1', 'title': 'x', 'packId': null, ...step});
    } else if (path == '/packs') {
      json([{'id': 'gettysburg-sample', 'title': 'Gettysburg', 'language': 'en', 'sentences': 9}]);
    } else if (path.startsWith('/packs/gettysburg-sample/')) {
      final rel = path.substring('/packs/gettysburg-sample/'.length);
      final file = File('assets/packs/gettysburg/$rel');
      if (missingClips.contains(rel.split('/').last) || !await file.exists()) {
        res.statusCode = 404;
      } else {
        await res.addStream(file.openRead());
      }
    } else {
      res.statusCode = 404;
    }
    await res.close();
  }
}
