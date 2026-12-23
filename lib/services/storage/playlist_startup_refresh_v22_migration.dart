import 'package:sqflite_common/sqlite_api.dart';

import 'storage_contracts.dart';

class PlaylistStartupRefreshV22Migration implements StorageMigration {
  const PlaylistStartupRefreshV22Migration();

  @override
  int get version => 22;

  @override
  String get name => 'playlist_startup_refresh_v22';

  @override
  Future<void> up(DatabaseExecutor db) async {
    await db.execute('''
CREATE TABLE playlist_settings_v22 (
  playlist_id TEXT PRIMARY KEY,
  refresh_enabled INTEGER NOT NULL DEFAULT 1 CHECK (refresh_enabled IN (0, 1)),
  refresh_mode TEXT NOT NULL DEFAULT 'weekly' CHECK (
    refresh_mode IN ('manual', 'on_startup', 'daily', 'every_3_days', 'weekly', 'every_2_weeks')
  ),
  refresh_interval_hours INTEGER NOT NULL DEFAULT 168 CHECK (refresh_interval_hours >= 0),
  last_refresh_at TEXT,
  next_refresh_at TEXT,
  last_refresh_status TEXT CHECK (
    last_refresh_status IS NULL OR last_refresh_status IN ('success', 'failed', 'skipped')
  ),
  updated_at TEXT NOT NULL,
  min_refresh_interval_s INTEGER NOT NULL DEFAULT 3600,
  FOREIGN KEY (playlist_id) REFERENCES playlists(id) ON DELETE CASCADE
)
''');
    await db.execute('''
INSERT INTO playlist_settings_v22
SELECT playlist_id, refresh_enabled, refresh_mode, refresh_interval_hours,
       last_refresh_at, next_refresh_at, last_refresh_status, updated_at, min_refresh_interval_s
FROM playlist_settings
''');
    await db.execute('DROP TABLE playlist_settings');
    await db.execute(
      'ALTER TABLE playlist_settings_v22 RENAME TO playlist_settings',
    );
    await db.execute(
      'CREATE INDEX idx_playlist_settings_next_refresh ON playlist_settings(next_refresh_at)',
    );
  }
}
