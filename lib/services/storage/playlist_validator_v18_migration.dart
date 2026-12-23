import 'package:sqflite_common/sqlite_api.dart';

import 'storage_contracts.dart';

class PlaylistValidatorV18Migration implements StorageMigration {
  const PlaylistValidatorV18Migration();

  @override
  int get version => 18;

  @override
  String get name => 'playlist_validator_v18';

  @override
  Future<void> up(DatabaseExecutor db) async {
    final columns = (await db.rawQuery(
      'PRAGMA table_info(playlists)',
    )).map((row) => row['name']).toSet();
    for (final (name, type) in const [
      ('validator_source_id', 'TEXT'),
      ('validator_version', 'INTEGER'),
      ('validator_item_count', 'INTEGER'),
      ('validator_source_revision', 'INTEGER'),
    ]) {
      if (!columns.contains(name)) {
        await db.execute('ALTER TABLE playlists ADD COLUMN $name $type');
      }
    }
  }
}
