import 'package:sqflite_common/sqlite_api.dart';

import 'storage_contracts.dart';

class XtreamSeriesBindingV20Migration implements StorageMigration {
  const XtreamSeriesBindingV20Migration();

  @override
  int get version => 20;

  @override
  String get name => 'xtream_series_binding_v20';

  @override
  Future<void> up(DatabaseExecutor db) => db.execute('''
ALTER TABLE xtream_series_sources ADD COLUMN membership_verified INTEGER
NOT NULL DEFAULT 0 CHECK (membership_verified IN (0, 1))
''');
}
