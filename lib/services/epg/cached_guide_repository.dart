import '../catalog/catalog_query.dart';
import '../logging/app_logger.dart';
import '../storage/storage_contracts.dart';
import 'live_epg_repository.dart';

class CachedGuideRepository implements LiveEpgRepository {
  CachedGuideRepository({
    required DatabaseAdapter database,
    required LiveEpgRepository fallback,
    DateTime Function()? now,
    AppLogger logger = const DebugAppLogger(),
  }) : _database = database,
       _fallback = fallback,
       _now = now ?? DateTime.now,
       _logger = logger;

  final DatabaseAdapter _database;
  final LiveEpgRepository _fallback;
  final DateTime Function() _now;
  final AppLogger _logger;

  @override
  Future<LiveEpgGroupResult> loadNowNext(
    List<CatalogItemSummary> channels,
  ) async {
    final playlistId = channels.firstOrNull?.playlistId;
    if (playlistId == null ||
        channels.any((channel) => channel.playlistId != playlistId)) {
      return _fallback.loadNowNext(channels);
    }
    final ids = channels
        .map((channel) => channel.tvgId?.trim().toLowerCase())
        .whereType<String>()
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList();
    final byId = <String, List<LiveEpgProgram>>{};
    final db = await _database.database;
    final now = _now().toUtc();
    for (var offset = 0; offset < ids.length; offset += 400) {
      final chunk = ids.skip(offset).take(400).toList();
      final rows = await db.rawQuery(
        '''
SELECT e.channel_id, e.starts_at, e.ends_at, e.title, e.description
FROM epg_programmes e JOIN playlists p ON p.id = e.playlist_id
WHERE e.playlist_id = ? AND e.source_revision = p.source_revision
  AND p.enabled = 1 AND p.source_api_enabled = 1 AND p.source_verification = 'verified'
  AND e.channel_id IN (${List.filled(chunk.length, '?').join(', ')})
  AND e.ends_at > ? AND e.starts_at < ?
ORDER BY e.starts_at
''',
        [
          playlistId,
          ...chunk,
          now.subtract(const Duration(hours: 12)).millisecondsSinceEpoch,
          now.add(const Duration(hours: 36)).millisecondsSinceEpoch,
        ],
      );
      for (final row in rows) {
        byId
            .putIfAbsent(row['channel_id']! as String, () => [])
            .add(
              LiveEpgProgram(
                title: row['title']! as String,
                startsAt: DateTime.fromMillisecondsSinceEpoch(
                  row['starts_at']! as int,
                  isUtc: true,
                ),
                endsAt: DateTime.fromMillisecondsSinceEpoch(
                  row['ends_at']! as int,
                  isUtc: true,
                ),
                description: row['description'] as String?,
              ),
            );
      }
    }
    final schedules = <String, LiveEpgNowNext>{};
    final missing = <CatalogItemSummary>[];
    for (final channel in channels) {
      final programmes = byId[channel.tvgId?.trim().toLowerCase()];
      if (programmes == null || programmes.isEmpty) {
        missing.add(channel);
        continue;
      }
      final current = programmes
          .where((p) => !p.startsAt.isAfter(now) && p.endsAt.isAfter(now))
          .firstOrNull;
      final next = programmes.where((p) => p.startsAt.isAfter(now)).firstOrNull;
      schedules[channel.id] = LiveEpgNowNext(
        current: current,
        next: next,
        programmes: programmes,
      );
    }
    if (missing.isEmpty) {
      return LiveEpgGroupResult(
        schedules: schedules,
        isAvailable: schedules.isNotEmpty,
      );
    }
    final LiveEpgGroupResult fallback;
    try {
      fallback = await _fallback.loadNowNext(missing);
    } on Exception catch (error) {
      if (schedules.isEmpty) rethrow;
      _logger.warning(
        'tv_guide_fallback_failed',
        context: {'errorType': error.runtimeType.toString()},
      );
      return LiveEpgGroupResult(
        schedules: schedules,
        isAvailable: true,
        hasFailures: true,
        failure: LiveEpgFailure.unavailable,
      );
    }
    return LiveEpgGroupResult(
      schedules: {...schedules, ...fallback.schedules},
      isAvailable: schedules.isNotEmpty || fallback.isAvailable,
      hasFailures: fallback.hasFailures,
      failure: fallback.failure,
    );
  }
}
