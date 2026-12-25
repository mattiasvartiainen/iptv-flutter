import 'dart:isolate';

import 'bounded_xtream_json.dart';
import 'xtream_authentication.dart';
import 'xtream_vod_metadata.dart';

enum XtreamCatalogSection {
  live('get_live_categories', 'get_live_streams', 'stream_id', 'stream_icon'),
  movies('get_vod_categories', 'get_vod_streams', 'stream_id', 'stream_icon'),
  series('get_series_categories', 'get_series', 'series_id', 'cover');

  const XtreamCatalogSection(
    this.categoriesAction,
    this.entriesAction,
    this.idField,
    this.artworkField,
  );

  final String categoriesAction;
  final String entriesAction;
  final String idField;
  final String artworkField;
}

class XtreamCatalogCategory {
  const XtreamCatalogCategory({required this.id, required this.name});

  final String id;
  final String name;
}

class XtreamCatalogEntry {
  const XtreamCatalogEntry({
    required this.id,
    required this.name,
    required this.categoryId,
    this.artworkUrl,
    this.epgChannelId,
    this.containerExtension,
  });

  final String id;
  final String name;
  final String? categoryId;
  final String? artworkUrl;
  final String? epgChannelId;
  final String? containerExtension;
}

class XtreamCatalogSectionResult {
  const XtreamCatalogSectionResult({
    this.categories = const [],
    this.entries = const [],
    this.failure,
    this.failedAction,
    this.statusCode,
    this.retryAfter,
    this.bytesReceived = 0,
  });

  final List<XtreamCatalogCategory> categories;
  final List<XtreamCatalogEntry> entries;
  final XtreamAuthFailure? failure;
  final String? failedAction;
  final int? statusCode;
  final Duration? retryAfter;
  final int bytesReceived;
}

List<XtreamCatalogCategory> decodeXtreamCatalogCategories(
  TransferableTypedData bytes,
) {
  final payload = _decodeCatalogList(bytes);
  final categories = <XtreamCatalogCategory>[];
  final ids = <String>{};
  for (final entry in payload) {
    if (entry is! Map<String, dynamic>) throw _invalidCatalog();
    final id = _categoryId(entry['category_id']);
    final name = _requiredText(entry['category_name']);
    if (id == null || name == null || !ids.add(id)) throw _invalidCatalog();
    categories.add(XtreamCatalogCategory(id: id, name: name));
  }
  return categories;
}

List<XtreamCatalogEntry> decodeXtreamCatalogEntries(
  (TransferableTypedData, XtreamCatalogSection) request,
) {
  final (bytes, section) = request;
  final payload = _decodeCatalogList(bytes);
  final entries = <XtreamCatalogEntry>[];
  final ids = <String>{};
  for (final entry in payload) {
    if (entry is! Map<String, dynamic>) throw _invalidCatalog();
    final id = positiveProviderId(entry[section.idField]);
    final name = _requiredText(entry['name']);
    final rawCategoryId = entry['category_id'];
    final categoryId = rawCategoryId == null || rawCategoryId == ''
        ? null
        : _categoryId(rawCategoryId);
    if (id == null ||
        name == null ||
        !ids.add(id) ||
        (rawCategoryId != null && rawCategoryId != '' && categoryId == null)) {
      throw _invalidCatalog();
    }
    entries.add(
      XtreamCatalogEntry(
        id: id,
        name: name,
        categoryId: categoryId,
        artworkUrl: _optionalText(entry[section.artworkField]),
        epgChannelId: _optionalText(entry['epg_channel_id']),
        containerExtension: _optionalText(entry['container_extension']),
      ),
    );
  }
  if (entries.isEmpty) throw _invalidCatalog();
  return entries;
}

List<dynamic> _decodeCatalogList(TransferableTypedData bytes) {
  final payload = decodeBoundedXtreamJson(
    bytes.materialize().asUint8List(),
    maxNodes: 20000000,
  );
  if (payload is Map<String, dynamic>) {
    final user = payload['user_info'];
    if (user is Map && (user['auth'] == 0 || user['auth'] == '0')) {
      throw XtreamAuthFailure.denied;
    }
  }
  if (payload is! List) throw _invalidCatalog();
  return payload;
}

String? _categoryId(Object? value) {
  final text = value is int
      ? '$value'
      : value is String
      ? value
      : null;
  return text != null && RegExp(r'^(0|[1-9][0-9]{0,18})$').hasMatch(text)
      ? text
      : null;
}

String? _requiredText(Object? value) {
  if (value is! String || value.trim().isEmpty) return null;
  return value.trim();
}

String? _optionalText(Object? value) {
  if (value == null || value == '') return null;
  if (value is! String) throw _invalidCatalog();
  return value;
}

FormatException _invalidCatalog() =>
    const FormatException('Invalid Xtream catalog response.');
