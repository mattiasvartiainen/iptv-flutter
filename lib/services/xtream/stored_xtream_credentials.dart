import '../settings/settings_repository.dart';
import '../sources/source_contracts.dart';
import '../sources/source_verification_candidate.dart';
import '../sources/xtream_source_detection.dart';
import 'xtream_authentication.dart';

class StoredXtreamCredentials {
  const StoredXtreamCredentials(this.settings);
  final SettingsRepository settings;

  Future<int?> importRevision(String playlistId, String playlistUrl) async {
    final playlist = await settings.getPlaylist(playlistId);
    final config = playlist?.sourceConfig;
    final record = playlist?.verificationRecord;
    if (config != null && config.resolvedUrl != playlistUrl) {
      throw const FormatException('Playlist source changed during import.');
    }
    if (playlist == null ||
        config == null ||
        (config.kind == PlaylistSourceKind.url &&
            standardXtreamPlaylistOutput(playlistUrl) == null) ||
        !playlist.enabled ||
        record == null ||
        record.connectionRevision != playlist.connectionRevision ||
        !record.apiEnabled ||
        record.verification != SourceVerificationState.verified) {
      return null;
    }
    return playlist.connectionRevision;
  }

  Future<XtreamCredentials?> resolve(String playlistId, int revision) async {
    final playlist = await settings.getPlaylist(playlistId);
    final record = playlist?.verificationRecord;
    if (playlist == null ||
        !playlist.enabled ||
        playlist.connectionRevision != revision ||
        record == null ||
        record.connectionRevision != revision ||
        !record.apiEnabled ||
        record.verification != SourceVerificationState.verified ||
        playlist.sourceConfig == null) {
      return null;
    }
    final candidate = sourceVerificationCandidate(playlist.sourceConfig!);
    if (candidate == null) return null;
    return XtreamCredentials(
      endpoint: candidate.endpoint,
      username: candidate.username,
      password: candidate.password,
      confirmed: true,
    );
  }
}
