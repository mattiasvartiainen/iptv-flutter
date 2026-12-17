import 'dart:async';

import '../metadata/movie_metadata.dart';
import 'xtream_api_client.dart';
import 'xtream_authentication.dart';
import 'xtream_stream_identity.dart';
import 'xtream_vod_metadata.dart';

class XtreamMovieMetadataProvider implements MovieMetadataProvider {
  const XtreamMovieMetadataProvider(this.client);
  final XtreamApiClient client;
  @override
  String get id => 'xtream';
  @override
  bool supports(MovieMetadataSubject subject) =>
      positiveProviderId(subject.providerMovieId) != null;

  @override
  Future<MovieMetadataResult> fetch(
    MovieMetadataSubject subject,
    MetadataCancellation cancellation,
  ) async {
    final operation = XtreamCancellation();
    unawaited(cancellation.whenCancelled.then((_) => operation.cancel()));
    if (cancellation.isCancelled) operation.cancel();
    return client.getVodInfo(
      playlistId: subject.playlistId,
      connectionRevision: subject.connectionRevision,
      movieId: subject.providerMovieId!,
      cancellation: operation,
    );
  }
}

String? xtreamMovieId(String streamUrl, XtreamCredentials credentials) {
  return xtreamStreamId(streamUrl, credentials, kind: 'movie');
}
