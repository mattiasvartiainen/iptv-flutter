part of 'catalog_importer.dart';

class XtreamSectionImportResult {
  const XtreamSectionImportResult({
    required this.playlistId,
    required this.importSessionId,
    required this.itemCount,
    required this.groupCount,
    required this.newCount,
    required this.changedCount,
    required this.movedCount,
    required this.removedCount,
  });

  final String playlistId;
  final int importSessionId;
  final int itemCount;
  final int groupCount;
  final int newCount;
  final int changedCount;
  final int movedCount;
  final int removedCount;
}

class XtreamCatalogImportException implements Exception {
  const XtreamCatalogImportException(
    this.failure, {
    this.failedAction,
    this.statusCode,
  });

  final XtreamAuthFailure failure;
  final String? failedAction;
  final int? statusCode;

  @override
  String toString() => 'Xtream section import failed: ${failure.name}.';
}

extension _CatalogImporterXtream on CatalogImporter {
  Future<XtreamSectionImportResult> _importXtreamSection({
    required String playlistId,
    required int connectionRevision,
    required XtreamCatalogSection section,
    required XtreamApiClient client,
    required String? liveOutputFormat,
    required CatalogImportReporter reporter,
  }) async {
    final db = await _databaseAdapter.database;
    await _checkXtreamSource(db, playlistId, connectionRevision);
    final sessionId = await db.insert('import_sessions', {
      'playlist_id': playlistId,
      'started_at': DateTime.now().toUtc().millisecondsSinceEpoch,
      'state': 'running',
      'tier': 'row_diff',
    });
    reporter.attachSession(sessionId);
    final stopwatch = Stopwatch()..start();
    final cancellation = XtreamCancellation();
    reporter.onCancel(cancellation.cancel);
    final progressSection = section == XtreamCatalogSection.live
        ? CatalogImportSection.live
        : CatalogImportSection.movies;
    var parsed = 0;
    var newCount = 0;
    var changedCount = 0;
    var movedCount = 0;
    var bytesReceived = 0;
    try {
      reporter.emit(
        CatalogImportProgress(
          phase: CatalogImportPhase.downloading,
          startedAt: reporter.startedAt,
          section: progressSection,
        ),
      );
      final credentials = await Future.any<XtreamCredentials?>([
        client.resolveCredentials(playlistId, connectionRevision),
        cancellation.whenCancelled.then(
          (_) => throw const CatalogImportCancelledException(),
        ),
      ]);
      if (credentials == null || !credentials.confirmed) {
        throw const XtreamCatalogImportException(
          XtreamAuthFailure.missingCredentials,
        );
      }
      final response = await client.getCatalogSection(
        playlistId: playlistId,
        connectionRevision: connectionRevision,
        section: section,
        cancellation: cancellation,
      );
      bytesReceived = response.bytesReceived;
      if (reporter.isCancelled ||
          response.failure == XtreamAuthFailure.cancelled) {
        throw const CatalogImportCancelledException();
      }
      if (response.failure != null) {
        throw XtreamCatalogImportException(
          response.failure!,
          failedAction: response.failedAction,
          statusCode: response.statusCode,
        );
      }
      final currentCredentials = await Future.any<XtreamCredentials?>([
        client.resolveCredentials(playlistId, connectionRevision),
        cancellation.whenCancelled.then(
          (_) => throw const CatalogImportCancelledException(),
        ),
      ]);
      if (currentCredentials == null ||
          !currentCredentials.confirmed ||
          currentCredentials.endpoint != credentials.endpoint ||
          currentCredentials.username != credentials.username ||
          currentCredentials.password != credentials.password) {
        throw const FormatException('Playlist source changed during import.');
      }

      final kind = section == XtreamCatalogSection.live ? 1 : 2;
      final existing = await db.rawQuery(
        'SELECT item_key, content_hash, ord, kind, stream_url FROM items '
        'WHERE playlist_id = ?',
        [playlistId],
      );
      final allKeys = <int>{};
      final oldItems = <int, (int, int)>{};
      final byProviderId = <String, (int, String)>{};
      final protectedKeys = <int>[];
      for (final item in existing) {
        final key = item['item_key']! as int;
        allKeys.add(key);
        if (item['kind'] != kind) continue;
        oldItems[key] = (item['content_hash']! as int, item['ord']! as int);
        final id = xtreamStreamId(
          item['stream_url']! as String,
          credentials,
          kind: kind == 1 ? 'live' : 'movie',
        );
        if (id == null) {
          protectedKeys.add(key);
        } else if (byProviderId.containsKey(id)) {
          throw const FormatException(
            'Ambiguous existing Xtream stream identity.',
          );
        } else {
          byProviderId[id] = (key, item['stream_url']! as String);
        }
      }
      final groups = {
        for (final category in response.categories) category.id: category.name,
      };
      final rows = <CatalogImportRow>[];
      final changedRows = <CatalogImportRow>[];
      final seenKeys = <int>{};
      final seenIds = <String>{};
      for (final entry in response.entries) {
        if (reporter.isCancelled) throw const CatalogImportCancelledException();
        if (positiveProviderId(entry.id) == null || !seenIds.add(entry.id)) {
          throw const FormatException('Invalid Xtream stream identity.');
        }
        final group =
            groups[entry.categoryId] ??
            (entry.categoryId == null || entry.categoryId == '0'
                ? 'Uncategorized'
                : null);
        if (group == null ||
            group.trim().isEmpty ||
            entry.name.trim().isEmpty) {
          throw const FormatException('Invalid Xtream section category.');
        }
        final safeGroup = CatalogNormalizer.canonicalGroup(
          redactSensitiveText(group),
        );
        final safeTitle = redactSensitiveText(entry.name);
        final extension = kind == 1
            ? liveOutputFormat
            : entry.containerExtension;
        if (extension == null ||
            !RegExp(r'^[a-zA-Z0-9]{1,8}$').hasMatch(extension)) {
          throw const FormatException('Invalid Xtream stream format.');
        }
        final endpoint = credentials.endpoint;
        final generatedUrl = endpoint
            .replace(
              pathSegments: [
                ...endpoint.pathSegments.take(endpoint.pathSegments.length - 1),
                kind == 1 ? 'live' : 'movie',
                credentials.username,
                credentials.password,
                '${entry.id}.$extension',
              ],
            )
            .toString();
        final previousIdentity = byProviderId[entry.id];
        final url = kind == 1 && previousIdentity != null
            ? previousIdentity.$2
            : generatedUrl;
        final key = previousIdentity?.$1 ?? itemKey(url);
        if (!seenKeys.add(key) ||
            (byProviderId[entry.id] == null && allKeys.contains(key))) {
          throw const FormatException('Conflicting Xtream stream identity.');
        }
        final itemKind = kind == 1
            ? CatalogItemKind.live
            : CatalogItemKind.movie;
        final groupKind = kind == 1
            ? CatalogGroupKind.live
            : CatalogGroupKind.movie;
        final metadata = <String, String>{
          if (entry.epgChannelId != null && entry.epgChannelId!.isNotEmpty)
            'tvg-id': entry.epgChannelId!,
          'xui-id': entry.id,
        };
        final item = ContentItem(
          id: '',
          title: safeTitle,
          type: itemKind.contentType,
          streamUrl: url,
          group: safeGroup,
          logoUrl: entry.artworkUrl,
          metadata: metadata,
        );
        final row = CatalogImportRow(
          itemKey: key,
          contentHash: contentItemHash(
            item,
            CatalogClassification(
              itemKind: itemKind,
              groupKind: groupKind,
              reason: 'xtream_api',
            ),
          ),
          ordinal: rows.length,
          itemKind: itemKind,
          groupKind: groupKind,
          groupTitle: safeGroup,
          title: safeTitle,
          streamUrl: url,
          logoUrl: entry.artworkUrl,
          metadata: metadata,
        );
        rows.add(row);
        final previous = oldItems[key];
        if (previous == null) {
          newCount++;
          changedRows.add(row);
        } else if (previous.$1 != row.contentHash) {
          changedCount++;
          changedRows.add(row);
        } else if (previous.$2 != row.ordinal) {
          movedCount++;
        }
        parsed++;
        if (parsed % 1500 == 0 || parsed == response.entries.length) {
          reporter.emit(
            CatalogImportProgress(
              phase: CatalogImportPhase.importing,
              startedAt: reporter.startedAt,
              section: progressSection,
              current: parsed,
              total: response.entries.length,
              parsedItems: parsed,
              currentOperation: 'diffing_rows',
            ),
          );
          await Future<void>.delayed(Duration.zero);
        }
      }
      if (rows.isEmpty) throw const FormatException('Xtream section is empty.');
      final workerResult = CatalogImportWorkerResult(
        bytesReceived: bytesReceived,
        itemsParsed: parsed,
        itemsRejected: 0,
        duplicateUrls: 0,
        bodyHash: 0,
        headers: const CatalogImportHeaders(
          statusCode: 200,
          contentLength: null,
        ),
      );
      final reconciliation = await _databaseAdapter.transaction((txn) async {
        await _checkXtreamSource(txn, playlistId, connectionRevision);
        await _stageWarmImport(
          txn,
          importId: sessionId,
          rows: rows,
          changedRows: changedRows,
          existingItems: oldItems,
          isCancelled: () => reporter.isCancelled,
          onProgress: (staged) {
            if (staged % 1500 != 0 && staged != rows.length) return;
            reporter.emit(
              CatalogImportProgress(
                phase: CatalogImportPhase.importing,
                startedAt: reporter.startedAt,
                section: progressSection,
                current: staged,
                total: rows.length,
                parsedItems: parsed,
                currentOperation: 'staging_rows',
              ),
            );
          },
        );
        for (final chunk in _warmChunks(protectedKeys, 300)) {
          if (reporter.isCancelled) {
            throw const CatalogImportCancelledException();
          }
          await txn.rawInsert(
            'INSERT INTO import_seen(import_id, item_key) VALUES '
            '${List.filled(chunk.length, '(?, ?)').join(', ')}',
            [
              for (final key in chunk) ...[sessionId, key],
            ],
          );
        }
        if (reporter.isCancelled) throw const CatalogImportCancelledException();
        final result = await _finalizeWarmImport(
          txn,
          playlistId: playlistId,
          playlistUrl: '',
          sessionId: sessionId,
          result: workerResult,
          newCount: newCount,
          changedCount: changedCount,
          movedCount: movedCount,
          totalStopwatch: stopwatch,
          sectionKind: kind,
        );
        if (reporter.isCancelled) throw const CatalogImportCancelledException();
        return result;
      });
      reporter.emit(
        CatalogImportProgress(
          phase: CatalogImportPhase.indexing,
          startedAt: reporter.startedAt,
          section: progressSection,
          currentOperation: 'queued',
        ),
      );
      return XtreamSectionImportResult(
        playlistId: playlistId,
        importSessionId: sessionId,
        itemCount: reconciliation.itemCount,
        groupCount: reconciliation.groupCount,
        newCount: newCount,
        changedCount: changedCount,
        movedCount: movedCount,
        removedCount: reconciliation.removedCount,
      );
    } catch (error) {
      await _cleanupWarmImport(
        db,
        sessionId: sessionId,
        error: error,
        bytesReceived: bytesReceived,
        bytesTotal: null,
        parsedItems: parsed,
        rejectedItems: 0,
        newCount: newCount,
        changedCount: changedCount,
        movedCount: movedCount,
      );
      rethrow;
    }
  }

  Future<void> _checkXtreamSource(
    DatabaseExecutor db,
    String playlistId,
    int connectionRevision,
  ) async {
    final rows = await db.query(
      'playlists',
      columns: ['id'],
      where:
          'id = ? AND source_revision = ? AND enabled = 1 '
          "AND source_api_enabled = 1 AND source_verification = 'verified'",
      whereArgs: [playlistId, connectionRevision],
      limit: 1,
    );
    if (rows.isEmpty) {
      throw const FormatException('Playlist source changed during import.');
    }
  }
}
