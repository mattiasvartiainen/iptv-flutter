import 'package:sqflite_common/sqlite_api.dart';

import 'storage_contracts.dart';

class EpgGuideV21Migration implements StorageMigration {
  const EpgGuideV21Migration();

  @override
  int get version => 21;

  @override
  String get name => 'epg_guide_v21';

  @override
  Future<void> up(DatabaseExecutor db) async {
    await db.execute('''
CREATE TABLE epg_programmes (
  playlist_id TEXT NOT NULL REFERENCES playlists(id) ON DELETE CASCADE,
  source_revision INTEGER NOT NULL,
  channel_id TEXT NOT NULL,
  starts_at INTEGER NOT NULL,
  ends_at INTEGER NOT NULL,
  title TEXT NOT NULL,
  description TEXT
)
''');
    await db.execute(
      'CREATE INDEX epg_programmes_lookup ON epg_programmes(playlist_id, channel_id, starts_at)',
    );
    await db.execute('''
CREATE TABLE epg_staging (
  playlist_id TEXT NOT NULL REFERENCES playlists(id) ON DELETE CASCADE,
  source_revision INTEGER NOT NULL,
  channel_id TEXT NOT NULL,
  starts_at INTEGER NOT NULL,
  ends_at INTEGER NOT NULL,
  title TEXT NOT NULL,
  description TEXT
)
''');
  }
}
