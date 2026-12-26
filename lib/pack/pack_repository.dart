import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'pack.dart';

/// The bundled reading with long sentences in old English. It keeps the id it
/// was first bundled under, so saved progress stays.
const _hardPackId = 'gettysburg-sample';

/// Finds packs bundled in the app and packs copied onto the phone under
/// `<app files folder>/packs/<name>/manifest.json`. The first pack listed is
/// the one offered before any was practised, so the hard reading comes last.
class PackRepository {
  PackRepository({this._externalFiles = getExternalStorageDirectory});

  final Future<Directory?> Function() _externalFiles;

  Future<List<Pack>> list() async {
    final bundled = await _bundled();
    return [
      ...bundled.where((p) => p.id != _hardPackId),
      ...await _onDevice(),
      ...bundled.where((p) => p.id == _hardPackId),
    ];
  }

  Future<List<Pack>> _bundled() async {
    final assets = await AssetManifest.loadFromAssetBundle(rootBundle);
    final packs = <Pack>[];
    for (final key in assets.listAssets()) {
      if (!key.startsWith('assets/packs/') || !key.endsWith('/manifest.json')) {
        continue;
      }
      final base = key.substring(0, key.length - '/manifest.json'.length);
      final json = jsonDecode(await rootBundle.loadString(key));
      packs.add(Pack.fromJson(json as Map<String, dynamic>, PackLocation.asset(base)));
    }
    return packs;
  }

  Future<List<Pack>> _onDevice() async {
    final root = await _externalFiles();
    if (root == null) return const [];
    final dir = Directory('${root.path}/packs');
    if (!await dir.exists()) return const [];
    final packs = <Pack>[];
    await for (final entry in dir.list()) {
      if (entry is! Directory) continue;
      try {
        final manifest = File('${entry.path}/manifest.json');
        if (!await manifest.exists()) continue;
        final json = jsonDecode(await manifest.readAsString());
        packs.add(
          Pack.fromJson(
            json as Map<String, dynamic>,
            PackLocation.directory(entry.path.replaceAll('\\', '/')),
          ),
        );
      } on Object {
        // Any unreadable or malformed pack is left out of the list so it
        // cannot hide the others.
        continue;
      }
    }
    return packs;
  }
}
