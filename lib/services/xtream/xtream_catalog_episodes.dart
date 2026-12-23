import 'dart:isolate';

import 'bounded_xtream_json.dart';
import 'xtream_authentication.dart';
import 'xtream_series_metadata.dart';
import 'xtream_vod_metadata.dart';

class XtreamCatalogEpisode {
  const XtreamCatalogEpisode({
    required this.id,
    required this.title,
    required this.seasonNumber,
    required this.episodeNumber,
    required this.containerExtension,
  });

  final String id;
  final String title;
  final int seasonNumber;
  final int episodeNumber;
  final String containerExtension;
}

class XtreamCatalogEpisodesResult {
  const XtreamCatalogEpisodesResult({this.episodes = const [], this.failure});

  final List<XtreamCatalogEpisode> episodes;
  final XtreamAuthFailure? failure;
}

List<XtreamCatalogEpisode> decodeXtreamCatalogEpisodes(
  (TransferableTypedData, String, String) request,
) {
  final (bytes, expectedId, expectedTitle) = request;
  final payload = decodeBoundedXtreamJson(bytes.materialize().asUint8List());
  if (payload is Map<String, dynamic>) {
    final user = payload['user_info'];
    if (user is Map && (user['auth'] == 0 || user['auth'] == '0')) {
      throw XtreamAuthFailure.denied;
    }
  }
  if (payload is! Map<String, dynamic> ||
      payload['info'] is! Map<String, dynamic> ||
      payload['episodes'] is! Map<String, dynamic>) {
    throw const FormatException('Invalid Xtream episode response.');
  }
  final info = payload['info'] as Map<String, dynamic>;
  final infoId = info['series_id'];
  final responseId = payload['series_id'];
  final name = info['name'];
  if ((infoId != null && positiveProviderId(infoId) != expectedId) ||
      (responseId != null && positiveProviderId(responseId) != expectedId) ||
      name is! String ||
      normalizeSeriesName(name) != normalizeSeriesName(expectedTitle)) {
    throw const FormatException('Xtream series identity does not match.');
  }
  final result = <XtreamCatalogEpisode>[];
  final ids = <String>{};
  final seasons = <int>{};
  for (final season in (payload['episodes'] as Map<String, dynamic>).entries) {
    final number = int.tryParse(season.key);
    if (number == null ||
        number < 0 ||
        !seasons.add(number) ||
        season.value is! List) {
      throw const FormatException('Invalid Xtream season.');
    }
    for (final episode in season.value as List) {
      if (episode is! Map<String, dynamic>) {
        throw const FormatException('Invalid Xtream episode.');
      }
      final id = positiveProviderId(episode['id']);
      final episodeNumber = int.tryParse('${episode['episode_num']}');
      final declaredSeason = episode['season'] == null
          ? number
          : int.tryParse('${episode['season']}');
      final title = episode['title'];
      final extension = episode['container_extension'];
      if (id == null ||
          !ids.add(id) ||
          episodeNumber == null ||
          episodeNumber < 0 ||
          declaredSeason != number ||
          title is! String ||
          title.trim().isEmpty ||
          extension is! String ||
          !RegExp(r'^[a-zA-Z0-9]{1,8}$').hasMatch(extension)) {
        throw const FormatException('Invalid Xtream episode.');
      }
      result.add(
        XtreamCatalogEpisode(
          id: id,
          title: title.trim(),
          seasonNumber: number,
          episodeNumber: episodeNumber,
          containerExtension: extension,
        ),
      );
    }
  }
  if (result.isEmpty) {
    throw const FormatException('Xtream episode response is empty.');
  }
  return result;
}
