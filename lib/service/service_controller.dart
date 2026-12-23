import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../engine/ports.dart';
import 'service_client.dart';

/// What the phone does with the processing service: turn a shared file or a
/// library item into a pack, speaking each step, and read the library aloud.
///
/// Everything is spoken because the screen may be off; [status] mirrors the
/// last spoken line for the one screen that shows it.
class ServiceController {
  ServiceController({
    required this.client,
    required this.speaker,
    required this.packsRoot,
    this.pollEvery = const Duration(seconds: 3),
    this.onPackInstalled,
    ValueNotifier<String>? status,
  }) : status = status ?? ValueNotifier('');

  final ServiceClient client;
  final CueSpeaker speaker;
  final Future<Directory> Function() packsRoot;
  final Duration pollEvery;
  final VoidCallback? onPackInstalled;
  final ValueNotifier<String> status;

  Future<void> _say(String text) async {
    status.value = text;
    await speaker.speak(text);
  }

  /// Library items as spoken: number, title and length.
  static String describeLibrary(List<LibraryItem> items) {
    if (items.isEmpty) return 'The library is empty.';
    final b = StringBuffer(
      'The library has ${items.length} '
      '${items.length == 1 ? 'recording' : 'recordings'}. ',
    );
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      b.write('${i + 1}: ${item.title}');
      if (item.minutes != null) b.write(', about ${item.minutes} minutes');
      if (item.packId != null) b.write(', already on the server');
      b.write('. ');
    }
    return b.toString().trim();
  }

  Future<List<LibraryItem>> loadLibrary() => client.library();

  Future<void> readLibraryAloud() async {
    try {
      await _say(describeLibrary(await client.library()));
    } on ServiceException catch (e) {
      await _say('${e.message}. Check the server address in settings.');
    }
  }

  /// A recording the service already turned into a pack is downloaded as is;
  /// otherwise it is processed first.
  Future<void> processLibraryItem(LibraryItem item) async {
    final packId = item.packId;
    if (packId == null) {
      return _run(item.title, () => client.processLibraryItem(item.id));
    }
    try {
      await _say('Downloading ${item.title}.');
      await _install(packId);
      await _say('${item.title} is ready. Start a session to practise it.');
    } on ServiceException catch (e) {
      await _say('${e.message}.');
    }
  }

  /// Uploads a shared file. The phone's copy is deleted afterwards, whatever
  /// the outcome, because the service keeps the recording only as long as it
  /// needs it and the cache would otherwise fill with videos.
  Future<void> processSharedFile(File file) async {
    try {
      await _run(_titleOf(file), () => client.upload(file, _titleOf(file)));
    } finally {
      try {
        await file.delete();
        final folder = file.parent;
        if (folder.parent.path.endsWith('shared')) await folder.delete();
      } on FileSystemException {
        // The cache is cleared by Android anyway.
      }
    }
  }

  static final _link = RegExp(r'https?://[^\s]+');
  static const _youtubeHosts = {
    'youtube.com', 'www.youtube.com', 'm.youtube.com', 'music.youtube.com',
    'youtu.be', 'www.youtu.be',
  };

  /// The first YouTube link in shared text, or null. The YouTube app shares
  /// "Title https://youtu.be/..." as one string.
  static String? youtubeLinkIn(String text) {
    for (final m in _link.allMatches(text)) {
      final uri = Uri.tryParse(m.group(0)!);
      if (uri != null && _youtubeHosts.contains(uri.host.toLowerCase())) {
        return m.group(0);
      }
    }
    return null;
  }

  /// Turns shared text into a pack when it holds a YouTube link. The service
  /// fetches the audio; a failed fetch comes back in its own plain words.
  Future<void> processSharedText(String text) async {
    final link = youtubeLinkIn(text);
    if (link == null) {
      await _say('That share holds no YouTube link.');
      return;
    }
    await _run('YouTube video', () => client.processYoutube(link),
        serviceTitle: true);
  }

  static String _titleOf(File f) {
    final name = f.uri.pathSegments.last;
    final dot = name.lastIndexOf('.');
    return (dot > 0 ? name.substring(0, dot) : name).replaceAll(RegExp(r'[_-]+'), ' ');
  }

  Future<void> _run(String title, Future<ServiceJob> Function() submit,
      {bool serviceTitle = false}) async {
    try {
      var job = await submit();
      await _say('Processing $title has started. This can take several minutes.');
      while (!job.finished) {
        await Future<void>.delayed(pollEvery);
        job = await client.job(job.id);
        status.value = '$title: ${job.message}';
      }
      if (job.state == 'failed') {
        await _say('Processing $title failed: ${job.message}.');
        return;
      }
      await _install(job.packId!);
      // A video's own title is known only after the service has fetched it.
      if (serviceTitle && job.title.isNotEmpty) title = job.title;
      await _say('$title is ready. Start a session to practise it.');
    } on ServiceException catch (e) {
      await _say('${e.message}.');
    }
  }

  Future<void> _install(String packId) async {
    await client.downloadPack(packId, await packsRoot());
    onPackInstalled?.call();
  }

  /// Downloads every pack the service holds that the phone lacks, for work
  /// that finished while the app was closed.
  Future<void> syncPacks() async {
    try {
      final root = await packsRoot();
      var added = 0;
      for (final id in await client.packIds()) {
        if (await File('${root.path}/$id/manifest.json').exists()) continue;
        await client.downloadPack(id, root);
        added++;
      }
      if (added > 0) onPackInstalled?.call();
      await _say(added == 0
          ? 'Your phone already has every pack.'
          : 'Downloaded $added new ${added == 1 ? 'pack' : 'packs'}.');
    } on ServiceException catch (e) {
      await _say('${e.message}.');
    }
  }
}
