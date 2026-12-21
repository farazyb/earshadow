import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'pack.dart';

/// Finds packs bundled in the app and packs copied onto the phone under
/// `<app files folder>/packs/<name>/manifest.json`.
class PackRepository {
  Future<List<Pack>> list() async {
    final packs = <Pack>[...await _bundled(), ...await _onDevice()];
    return packs;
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
    final root = await getExternalStorageDirectory();
    if (root == null) return const [];
    final dir = Directory('${root.path}/packs');
    if (!await dir.exists()) return const [];
    final packs = <Pack>[];
    await for (final entry in dir.list()) {
      final manifest = File('${entry.path}/manifest.json');
      if (entry is! Directory || !await manifest.exists()) continue;
      try {
        final json = jsonDecode(await manifest.readAsString());
        packs.add(
          Pack.fromJson(
            json as Map<String, dynamic>,
            PackLocation.directory(entry.path.replaceAll('\\', '/')),
          ),
        );
      } on FormatException {
        // A broken pack is left out of the list rather than blocking setup.
        continue;
      }
    }
    return packs;
  }
}
