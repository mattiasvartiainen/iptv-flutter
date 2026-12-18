import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../services/logging/app_logger.dart';
import '../../../services/metadata/movie_metadata.dart';
import '../../../services/metadata/series_metadata.dart';
import '../../../ui/widgets/app_scope.dart';

class HomeArtwork extends StatefulWidget {
  const HomeArtwork({
    super.key,
    required this.id,
    required this.playlistId,
    required this.isSeries,
    required this.revision,
    required this.imageUrl,
    required this.builder,
  });

  final String id;
  final String playlistId;
  final bool isSeries;
  final int revision;
  final String? imageUrl;
  final Widget Function(String? imageUrl) builder;

  @override
  State<HomeArtwork> createState() => _HomeArtworkState();
}

class _HomeArtworkState extends State<HomeArtwork> {
  Object? _requestKey;
  MetadataCancellation? _cancellation;
  StreamSubscription<({ContentMetadata? metadata, MetadataFailure? failure})>?
  _subscription;
  String? _poster;
  bool _failed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve();
  }

  @override
  void didUpdateWidget(covariant HomeArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    _resolve();
  }

  void _resolve() {
    final movieRepository = AppScope.movieMetadataRepositoryOf(context);
    final seriesRepository = AppScope.seriesMetadataRepositoryOf(context);
    final locale = Localizations.localeOf(context).languageCode;
    final key = (
      widget.playlistId,
      widget.id,
      widget.isSeries,
      widget.revision,
      widget.imageUrl,
      movieRepository,
      seriesRepository,
      locale,
    );
    if (key == _requestKey) return;
    _requestKey = key;
    _cancel();
    _poster = null;
    _failed = false;
    if (safeArtworkUrl(widget.imageUrl) != null) return;
    final cancellation = _cancellation = MetadataCancellation();
    Stream<({ContentMetadata? metadata, MetadataFailure? failure})>? updates;
    try {
      if (widget.isSeries && seriesRepository != null) {
        updates = seriesRepository
            .resolve(
              SeriesMetadataSubject(
                playlistId: widget.playlistId,
                seriesId: widget.id,
                locale: locale,
              ),
              cancellation: cancellation,
            )
            .map(
              (result) => (metadata: result.metadata, failure: result.failure),
            );
      } else if (!widget.isSeries && movieRepository != null) {
        updates = movieRepository
            .resolve(
              MovieMetadataSubject(
                playlistId: widget.playlistId,
                itemId: widget.id,
                locale: locale,
              ),
              cancellation: cancellation,
            )
            .map(
              (result) => (metadata: result.metadata, failure: result.failure),
            );
      }
      _subscription = updates?.listen(
        (result) {
          if (!mounted || cancellation.isCancelled) return;
          setState(() {
            _poster =
                safeArtworkUrl(result.metadata?[ContentMetadataField.poster]) ??
                _poster;
            _failed = switch (result.failure) {
              MetadataFailure.denied ||
              MetadataFailure.malformed ||
              MetadataFailure.rateLimited ||
              MetadataFailure.network ||
              MetadataFailure.timeout ||
              MetadataFailure.tooLarge ||
              MetadataFailure.storage => true,
              _ => false,
            };
          });
        },
        onError: (Object error, StackTrace stack) {
          if (!mounted || cancellation.isCancelled) return;
          const DebugAppLogger().error('home_artwork_resolution_failed');
          setState(() => _failed = true);
        },
      );
    } catch (error) {
      const DebugAppLogger().error('home_artwork_resolution_failed');
      _failed = true;
    }
  }

  void _cancel() {
    _cancellation?.cancel();
    unawaited(_subscription?.cancel());
    _subscription = null;
  }

  @override
  void dispose() {
    _cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tile = widget.builder(_poster ?? safeArtworkUrl(widget.imageUrl));
    return _failed && _poster == null
        ? Tooltip(message: 'Could not load additional artwork.', child: tile)
        : tile;
  }
}
