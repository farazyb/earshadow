import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// One recording in the service's curated library.
class LibraryItem {
  const LibraryItem({
    required this.id,
    required this.title,
    required this.minutes,
    required this.packId,
  });

  factory LibraryItem.fromJson(Map<String, dynamic> j) => LibraryItem(
        id: j['id'] as String,
        title: j['title'] as String,
        minutes: (j['minutes'] as num?)?.toInt(),
        packId: j['packId'] as String?,
      );

  final String id;
  final String title;
  final int? minutes;

  /// The finished pack's id, or null if the service has not processed it yet.
  final String? packId;
}

/// A processing job on the service.
class ServiceJob {
  const ServiceJob({
    required this.id,
    required this.state,
    required this.message,
    required this.title,
    required this.packId,
  });

  factory ServiceJob.fromJson(Map<String, dynamic> j) => ServiceJob(
        id: j['id'] as String,
        state: j['state'] as String,
        message: j['message'] as String? ?? '',
        title: j['title'] as String? ?? '',
        packId: j['packId'] as String?,
      );

  final String id;
  final String state; // queued, running, done, failed
  final String message;
  final String title;
  final String? packId;

  bool get finished => state == 'done' || state == 'failed';
}

class ServiceException implements Exception {
  ServiceException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Talks to the processing service (`service/` in this repository).
class ServiceClient {
  ServiceClient(this.address, this.token, {HttpClient? http})
      : _http = http ?? HttpClient();

  /// The address as typed; checked on each request so a typo is spoken, not thrown.
  final String address;
  final String token;
  final HttpClient _http;

  Uri _resolve(String path) {
    final base = Uri.tryParse(address.trim());
    if (base == null ||
        !(base.scheme == 'http' || base.scheme == 'https') ||
        base.host.isEmpty) {
      throw ServiceException(
          'The server address must start with http:// and name the computer');
    }
    return base.resolve(path);
  }

  /// Runs one request-and-read step and turns every way it can fail into a
  /// [ServiceException], because each message is spoken to a learner who may
  /// not be looking at the screen.
  Future<T> _guard<T>(Future<T> Function() step) async {
    try {
      return await step();
    } on ServiceException {
      rethrow;
    } on SocketException {
      throw ServiceException('Could not reach the server');
    } on TimeoutException {
      throw ServiceException('The server did not answer in time');
    } on TlsException {
      throw ServiceException('The secure connection to the server failed');
    } on HttpException {
      throw ServiceException('The connection to the server broke');
    } on FileSystemException {
      throw ServiceException('The phone could not read or save the file');
    } on FormatException {
      throw ServiceException('The server sent an answer the app could not read');
    } on TypeError {
      throw ServiceException('The server sent an answer the app could not read');
    } on ArgumentError {
      throw ServiceException('The server address is not valid');
    }
  }

  Future<HttpClientResponse> _send(
    String method,
    String path, {
    Future<void> Function(HttpClientRequest)? body,
  }) async {
    final url = _resolve(path);
    final req = await _http.openUrl(method, url).timeout(const Duration(seconds: 15));
    req.headers.set('Authorization', 'Bearer $token');
    if (body != null) await body(req);
    final res = await req.close().timeout(const Duration(minutes: 30));
    if (res.statusCode == 401) {
      await res.drain<void>();
      throw ServiceException('The server did not accept the access token');
    }
    if (res.statusCode == 403) {
      await res.drain<void>();
      throw ServiceException('The server only answers on a private network');
    }
    if (res.statusCode >= 400) {
      await res.drain<void>();
      throw ServiceException('The server answered ${res.statusCode}');
    }
    return res;
  }

  Future<dynamic> _json(String method, String path,
      {Future<void> Function(HttpClientRequest)? body}) {
    return _guard(() async {
      final res = await _send(method, path, body: body);
      return jsonDecode(await res.transform(utf8.decoder).join());
    });
  }

  Future<List<LibraryItem>> library() async {
    final list = await _json('GET', '/library') as List;
    return [for (final j in list) LibraryItem.fromJson(j as Map<String, dynamic>)];
  }

  Future<ServiceJob> processLibraryItem(String id) async => ServiceJob.fromJson(
      await _json('POST', '/library/$id/process') as Map<String, dynamic>);

  /// Asks the service to fetch a YouTube video's audio and make a pack of it.
  Future<ServiceJob> processYoutube(String url) async => ServiceJob.fromJson(
      await _json('POST', '/youtube', body: (req) async {
        req.headers.contentType = ContentType.json;
        req.add(utf8.encode(jsonEncode({'url': url})));
      }) as Map<String, dynamic>);

  Future<ServiceJob> job(String id) async => ServiceJob.fromJson(
      await _json('GET', '/jobs/$id') as Map<String, dynamic>);

  /// Ids of the packs the service has finished.
  Future<List<String>> packIds() async {
    final list = await _json('GET', '/packs') as List;
    return [for (final j in list) (j as Map<String, dynamic>)['id'] as String];
  }

  /// Sends a recording or video; the service strips the picture.
  Future<ServiceJob> upload(File file, String title) => _guard(() async {
    final boundary = 'shadowing-${DateTime.now().microsecondsSinceEpoch}';
    final name = file.uri.pathSegments.last.replaceAll('"', '_');
    final head = utf8.encode(
      '--$boundary\r\nContent-Disposition: form-data; name="title"\r\n\r\n'
      '$title\r\n'
      '--$boundary\r\nContent-Disposition: form-data; name="file"; '
      'filename="$name"\r\nContent-Type: application/octet-stream\r\n\r\n',
    );
    final tail = utf8.encode('\r\n--$boundary--\r\n');
    final length = head.length + await file.length() + tail.length;
    return ServiceJob.fromJson(await _json('POST', '/jobs', body: (req) async {
      req.headers.contentType =
          ContentType('multipart', 'form-data', parameters: {'boundary': boundary});
      req.contentLength = length;
      req.add(head);
      await req.addStream(file.openRead());
      req.add(tail);
    }) as Map<String, dynamic>);
  });

  /// Downloads a pack into `<root>/<packId>`. The pack is fetched into a
  /// scratch folder first and renamed into place, so a dropped connection
  /// never leaves a pack that is listed but cannot play.
  Future<void> downloadPack(String packId, Directory root) => _guard(() async {
    final manifestText = await (await _send('GET', '/packs/$packId/manifest.json'))
        .transform(utf8.decoder)
        .join();
    final manifest = jsonDecode(manifestText) as Map<String, dynamic>;
    final scratch = Directory('${root.path}/.incoming-$packId');
    if (await scratch.exists()) await scratch.delete(recursive: true);
    await Directory('${scratch.path}/clips').create(recursive: true);
    try {
      for (final s in manifest['sentences'] as List) {
        final audio = (s as Map<String, dynamic>)['audio'] as String;
        final res = await _send('GET', '/packs/$packId/$audio');
        await res.pipe(File('${scratch.path}/$audio').openWrite());
      }
      await File('${scratch.path}/manifest.json').writeAsString(manifestText);
      final target = Directory('${root.path}/$packId');
      if (await target.exists()) await target.delete(recursive: true);
      await scratch.rename(target.path);
    } on Object {
      if (await scratch.exists()) await scratch.delete(recursive: true);
      rethrow;
    }
  });

  void close() => _http.close(force: true);
}
