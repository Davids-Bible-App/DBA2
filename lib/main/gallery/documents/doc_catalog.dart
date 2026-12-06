import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// The ONLY thing in the app that points at your server. Change this once;
/// after that you manage the list by editing catalog.json online.
// 'https://raw.githubusercontent.com/YOUR_USER/YOUR_REPO/main/PATH';
const catalogUrl =
    'https://raw.githubusercontent.com/Davids-Bible-App/DBA2/main/documents/catalog.json';

const _cacheKey = 'docs.catalog.cache';

class CatalogDoc {
  const CatalogDoc({
    required this.name,
    required this.description,
    required this.url,
  });
  final String name, description, url;
}

/// Turns catalog.json text into entries. Throws if the JSON is unusable.
List<CatalogDoc> _parse(String body) {
  final base = Uri.parse(catalogUrl);
  final json = jsonDecode(body);
  final list = json is Map ? json['docs'] : json;
  if (list is! List) {
    throw const FormatException('catalog.json needs a "docs" list');
  }
  return [
    for (final e in list)
      if (e is Map && e['name'] is String && e['url'] is String)
        CatalogDoc(
          name: e['name'] as String,
          description: (e['description'] as String?) ?? '',
          // A bare file name like "bible_maps.zip" is looked up beside
          // catalog.json. A full https:// link also works.
          url: base.resolve(e['url'] as String).toString(),
        ),
  ];
}

/// The last list that downloaded successfully, or null if there is none.
Future<List<CatalogDoc>?> cachedCatalog() async {
  final raw = (await SharedPreferences.getInstance()).getString(_cacheKey);
  if (raw == null) return null;
  try {
    return _parse(raw);
  } catch (_) {
    return null;
  }
}

/// Downloads catalog.json and saves it for offline use. Throws if it can't
/// be reached or read. A broken file is never saved, so the last good list
/// survives a typo in your JSON.
Future<List<CatalogDoc>> fetchCatalog() async {
  final resp = await http
      .get(Uri.parse(catalogUrl))
      .timeout(const Duration(seconds: 15));
  if (resp.statusCode != 200) {
    throw HttpException('Server returned ${resp.statusCode}');
  }
  final body = utf8.decode(resp.bodyBytes);
  final items = _parse(body); // throws before saving if it's broken
  await (await SharedPreferences.getInstance()).setString(_cacheKey, body);
  return items;
}
