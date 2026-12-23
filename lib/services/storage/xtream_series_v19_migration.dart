import 'package:sqflite_common/sqlite_api.dart';

import 'storage_contracts.dart';

class XtreamSeriesV19Migration implements StorageMigration {
  const XtreamSeriesV19Migration();

  @override
  int get version => 19;

  @override
  String get name => 'xtream_series_v19';

  @override
  Future<void> up(DatabaseExecutor db) => db.execute('''
CREATE TABLE xtream_series_sources (
  playlist_id TEXT NOT NULL REFERENCES playlists(id) ON DELETE CASCADE,
  provider_series_id TEXT NOT NULL,
  series_key INTEGER NOT NULL UNIQUE REFERENCES series_v8(series_key) ON DELETE CASCADE,
  source_revision INTEGER NOT NULL,
  needs_refresh INTEGER NOT NULL DEFAULT 1 CHECK (needs_refresh IN (0, 1)),
  PRIMARY KEY (playlist_id, provider_series_id)
) WITHOUT ROWID
''');
}
