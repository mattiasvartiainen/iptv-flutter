import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../features/playlists/playlist_form_validation.dart';
import '../../../services/catalog/catalog_import_progress.dart';
import '../../../services/catalog/catalog_query.dart';
import '../../../services/errors/exception_diagnostics.dart';
import '../../../services/settings/settings_repository.dart';
import '../../../state/playlists_controller.dart';
import '../../../ui/widgets/app_shell_scaffold.dart';
import '../../playlists/playlist_editor_controller.dart';
import 'import_progress_indicator.dart';
import 'playlist_error_details.dart';

class PlaylistEditorScreen extends StatefulWidget {
  const PlaylistEditorScreen({
    super.key,
    required this.controller,
    required this.onBack,
    this.playlist,
  });

  final PlaylistsController controller;
  final VoidCallback onBack;
  final ManagedPlaylist? playlist;

  @override
  State<PlaylistEditorScreen> createState() => _PlaylistEditorScreenState();
}

class _PlaylistEditorScreenState extends State<PlaylistEditorScreen> {
  final _formKey = GlobalKey<FormState>();
  final _refreshModeKey = GlobalKey<FormFieldState<RefreshMode>>();
  final _nameFocusNode = FocusNode();
  final _urlFocusNode = FocusNode();
  final _serverFocusNode = FocusNode();
  final _usernameFocusNode = FocusNode();
  final _passwordFocusNode = FocusNode();
  final _saveFocusNode = FocusNode();
  late final TextEditingController _nameController;
  late final TextEditingController _urlController;
  late final TextEditingController _serverController;
  late final TextEditingController _usernameController;
  late final TextEditingController _passwordController;
  late final PlaylistEditorController _editor;
  bool _saving = false;
  CatalogImportProgress? _importProgress;
  bool _savedButRefreshFailed = false;
  late RefreshMode _refreshMode;
  bool _savingRefreshMode = false;
  bool _restoringRefreshMode = false;
  String? _refreshModeError;
  CatalogGroupKind _groupKind = CatalogGroupKind.live;
  final Map<CatalogGroupKind, Map<String, bool>> _groups = {};
  final Set<(CatalogGroupKind, String)> _pendingGroups = {};
  String? _groupSaveError;
  bool _loadingGroups = false;
  bool _groupLoadFailed = false;
  int _groupLoadGeneration = 0;
  String? _saveError;
  String? _saveDiagnostics;

  @override
  void initState() {
    super.initState();
    _editor = PlaylistEditorController(
      verifier: widget.controller.sourceVerifier,
      initial: widget.playlist,
      connectionRevision: widget.playlist?.connectionRevision ?? 0,
    );
    _nameController = TextEditingController(text: _editor.name);
    _urlController = TextEditingController(text: _editor.url);
    _serverController = TextEditingController(text: _editor.server);
    _usernameController = TextEditingController(text: _editor.username);
    _passwordController = TextEditingController(text: _editor.password);
    final refresh = widget.playlist?.refreshSettings;
    _refreshMode = refresh == null
        ? RefreshMode.every3Days
        : refresh.refreshEnabled
        ? refresh.refreshMode
        : RefreshMode.manual;
    if (widget.playlist != null) _loadGroups();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _nameFocusNode.requestFocus();
    });
  }

  Future<void> _setRefreshMode(RefreshMode mode) async {
    final previous = _refreshMode;
    setState(() {
      _refreshMode = mode;
      _refreshModeError = null;
      _savingRefreshMode = widget.playlist != null;
    });
    final playlist = widget.playlist;
    if (playlist == null) return;
    final result = await widget.controller.setRefreshMode(
      playlistId: playlist.playlistId,
      mode: mode,
    );
    if (!mounted) return;
    setState(() {
      _savingRefreshMode = false;
      if (result == RefreshModeSaveResult.saveFailed) {
        _refreshMode = previous;
        _restoringRefreshMode = true;
        _refreshModeKey.currentState?.didChange(previous);
        _restoringRefreshMode = false;
        _refreshModeError = 'Could not save update interval. Try again.';
      } else if (result == RefreshModeSaveResult.refreshFailed) {
        _refreshModeError =
            'Update interval saved, but playlist settings could not be reloaded.';
      }
    });
  }

  Future<void> _loadGroups() async {
    final playlist = widget.playlist;
    if (playlist == null) return;
    final kind = _groupKind;
    final generation = ++_groupLoadGeneration;
    setState(() {
      _loadingGroups = true;
      _groupLoadFailed = false;
    });
    try {
      final groups = await widget.controller.groupVisibility(
        playlist.playlistId,
        kind,
      );
      if (!mounted || generation != _groupLoadGeneration) return;
      setState(() {
        _groups[kind] = groups;
        _loadingGroups = false;
      });
    } on Exception {
      if (!mounted || generation != _groupLoadGeneration) return;
      setState(() {
        _groupLoadFailed = true;
        _loadingGroups = false;
      });
    }
  }

  Future<void> _setGroupVisibility(
    CatalogGroupKind kind,
    String title,
    bool visible,
  ) async {
    final key = (kind, title);
    final groups = _groups[kind]!;
    final previous = groups[title]!;
    setState(() {
      groups[title] = visible;
      _pendingGroups.add(key);
      _groupSaveError = null;
    });
    try {
      final result = await widget.controller.setGroupVisibility(
        playlistId: widget.playlist!.playlistId,
        kind: kind,
        groupTitle: title,
        visible: visible,
      );
      if (!mounted) return;
      setState(() {
        if (result == GroupVisibilitySaveResult.saveFailed) {
          groups[title] = previous;
          _groupSaveError = 'Could not save group visibility. Try again.';
        } else if (result == GroupVisibilitySaveResult.refreshFailed) {
          _groupSaveError =
              'Group visibility was saved, but the catalog could not be refreshed.';
        }
      });
    } finally {
      if (mounted) setState(() => _pendingGroups.remove(key));
    }
  }

  @override
  void dispose() {
    _editor.dispose();
    _nameController.dispose();
    _nameFocusNode.dispose();
    _urlFocusNode.dispose();
    _serverFocusNode.dispose();
    _usernameFocusNode.dispose();
    _passwordFocusNode.dispose();
    _saveFocusNode.dispose();
    _urlController.dispose();
    _serverController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _saving = true;
      _importProgress = null;
      _saveError = null;
      _saveDiagnostics = null;
    });
    try {
      final config = _editor.buildConfig(widget.playlist?.playlistId);
      final success = await widget.controller.savePlaylistConfig(
        config,
        expectedRevision: widget.playlist?.connectionRevision,
        refreshMode: widget.playlist == null ? _refreshMode : null,
        onImportProgress: (progress) {
          if (mounted) setState(() => _importProgress = progress);
        },
      );
      if (!mounted) return;
      if (success) {
        widget.onBack();
      } else {
        setState(() {
          _savedButRefreshFailed = widget.controller.playlistSaveCommitted;
          _saveError = _savedButRefreshFailed
              ? 'The playlist was saved, but could not be updated. ${widget.controller.errorMessage ?? 'Try again from Settings.'}'
              : widget.controller.errorMessage ??
                    'Could not save the playlist. Try again.';
          _saveDiagnostics = widget.controller.errorDiagnostics;
        });
      }
    } catch (error, stackTrace) {
      if (mounted) {
        setState(() {
          _saveError =
              'Could not save the playlist. Check the connection fields and try again.';
          _saveDiagnostics = formatExceptionDiagnostics(error, stackTrace);
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dialogTitle = widget.playlist == null
        ? 'Add playlist'
        : 'Edit playlist';
    return ListenableBuilder(
      listenable: _editor,
      builder: (context, _) => PopScope<bool>(
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) _editor.cancelVerification();
        },
        child: AppShellScaffold(
          showBack: true,
          title: dialogTitle,
          child: FocusTraversalGroup(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: Form(
                    key: _formKey,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TextFormField(
                          controller: _nameController,
                          focusNode: _nameFocusNode,
                          autofocus: true,
                          textInputAction: TextInputAction.next,
                          onEditingComplete: () {},
                          onFieldSubmitted: (_) =>
                              (_editor.sourceKind == PlaylistSourceKind.url
                                      ? _urlFocusNode
                                      : _serverFocusNode)
                                  .requestFocus(),
                          enabled: !_saving,
                          onChanged: _editor.updateName,
                          decoration: const InputDecoration(labelText: 'Name'),
                          validator: validatePlaylistName,
                        ),
                        const SizedBox(height: 12),
                        DropdownButtonFormField<PlaylistSourceKind>(
                          initialValue: _editor.sourceKind,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Source type',
                          ),
                          items: const [
                            DropdownMenuItem(
                              value: PlaylistSourceKind.url,
                              child: Text('Name / URL'),
                            ),
                            DropdownMenuItem(
                              value: PlaylistSourceKind.xtream,
                              child: Text('Xtream Codes'),
                            ),
                          ],
                          onChanged: _saving
                              ? null
                              : (value) {
                                  if (value == null) return;
                                  _editor.updateSourceKind(value);
                                },
                        ),
                        const SizedBox(height: 12),
                        DropdownButtonFormField<RefreshMode>(
                          key: _refreshModeKey,
                          initialValue: _refreshMode,
                          isExpanded: true,
                          decoration: InputDecoration(
                            labelText: 'Update interval',
                            helperText: widget.playlist == null
                                ? 'Saved when the playlist is added'
                                : _savingRefreshMode
                                ? 'Saving…'
                                : 'Saved automatically',
                            errorText: _refreshModeError,
                          ),
                          items: const [
                            DropdownMenuItem(
                              value: RefreshMode.manual,
                              child: Text('Manual'),
                            ),
                            DropdownMenuItem(
                              value: RefreshMode.onStartup,
                              child: Text('Every startup'),
                            ),
                            DropdownMenuItem(
                              value: RefreshMode.daily,
                              child: Text('Every day'),
                            ),
                            DropdownMenuItem(
                              value: RefreshMode.every3Days,
                              child: Text('Every 3 days'),
                            ),
                            DropdownMenuItem(
                              value: RefreshMode.weekly,
                              child: Text('Every week'),
                            ),
                            DropdownMenuItem(
                              value: RefreshMode.every2Weeks,
                              child: Text('Every 2 weeks'),
                            ),
                          ],
                          onChanged: _saving || _savingRefreshMode
                              ? null
                              : (value) {
                                  if (value != null && !_restoringRefreshMode) {
                                    unawaited(_setRefreshMode(value));
                                  }
                                },
                        ),
                        const SizedBox(height: 12),
                        if (_editor.sourceKind == PlaylistSourceKind.url) ...[
                          TextFormField(
                            controller: _urlController,
                            focusNode: _urlFocusNode,
                            textInputAction: TextInputAction.done,
                            onEditingComplete: () {},
                            onFieldSubmitted: (_) =>
                                _saveFocusNode.requestFocus(),
                            enabled: !_saving,
                            onChanged: _editor.updateUrl,
                            decoration: const InputDecoration(
                              labelText: 'Playlist URL',
                            ),
                            validator: validatePlaylistUrl,
                          ),
                        ] else ...[
                          TextFormField(
                            controller: _serverController,
                            focusNode: _serverFocusNode,
                            textInputAction: TextInputAction.next,
                            onEditingComplete: () {},
                            onFieldSubmitted: (_) =>
                                _usernameFocusNode.requestFocus(),
                            enabled: !_saving,
                            onChanged: _editor.updateServer,
                            decoration: const InputDecoration(
                              labelText: 'Server',
                            ),
                            validator: validateXtreamServer,
                          ),
                          const SizedBox(height: 12),
                          TextFormField(
                            controller: _usernameController,
                            focusNode: _usernameFocusNode,
                            textInputAction: TextInputAction.next,
                            onEditingComplete: () {},
                            onFieldSubmitted: (_) =>
                                _passwordFocusNode.requestFocus(),
                            enabled: !_saving,
                            onChanged: _editor.updateUsername,
                            decoration: const InputDecoration(
                              labelText: 'Username',
                            ),
                            validator: validateXtreamUsername,
                          ),
                          const SizedBox(height: 12),
                          TextFormField(
                            controller: _passwordController,
                            focusNode: _passwordFocusNode,
                            textInputAction: TextInputAction.done,
                            onEditingComplete: () {},
                            onFieldSubmitted: (_) =>
                                _saveFocusNode.requestFocus(),
                            enabled: !_saving,
                            onChanged: _editor.updatePassword,
                            obscureText: true,
                            decoration: const InputDecoration(
                              labelText: 'Password',
                            ),
                            validator: validateXtreamPassword,
                          ),
                        ],
                        if (_editor.candidatePreview != null) ...[
                          const SizedBox(height: 12),
                          Text('API host: ${_editor.candidatePreview}'),
                          if (_editor.sourceKind == PlaylistSourceKind.url)
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('Use Xtream API'),
                              value: _editor.apiEnabled,
                              onChanged: _saving
                                  ? null
                                  : _editor.updateApiEnabled,
                            ),
                          if (_editor.apiEnabled) ...[
                            if (_editor.insecure)
                              const Text(
                                'HTTP is not encrypted. Credentials may be exposed.',
                              ),
                            if (_editor.requiresConfirmation)
                              CheckboxListTile(
                                contentPadding: EdgeInsets.zero,
                                controlAffinity:
                                    ListTileControlAffinity.leading,
                                title: const Text(
                                  'Confirm this server connection',
                                ),
                                value: _editor.connectionConfirmed,
                                onChanged: _saving || _editor.checking
                                    ? null
                                    : (value) =>
                                          _editor.updateConnectionConfirmed(
                                            value ?? false,
                                          ),
                              ),
                            const SizedBox(height: 8),
                            Text(_editor.verificationText),
                            Text('Account: ${_editor.accountText}'),
                            const SizedBox(height: 8),
                            if (_editor.checking)
                              OutlinedButton.icon(
                                onPressed: _editor.cancelVerification,
                                icon: const Icon(Icons.close),
                                label: const Text('Cancel verification'),
                              )
                            else
                              OutlinedButton.icon(
                                onPressed: _saving || !_editor.canVerify
                                    ? null
                                    : _editor.verify,
                                icon: const Icon(Icons.verified_user_outlined),
                                label: Text(
                                  _editor.errorMessage == null
                                      ? 'Verify connection'
                                      : 'Retry verification',
                                ),
                              ),
                          ],
                        ],
                        if (widget.playlist != null) ...[
                          const SizedBox(height: 20),
                          Text(
                            'Group visibility',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const Text('Changes are saved immediately.'),
                          DropdownButtonFormField<CatalogGroupKind>(
                            initialValue: _groupKind,
                            decoration: const InputDecoration(
                              labelText: 'Content type',
                            ),
                            items: const [
                              DropdownMenuItem(
                                value: CatalogGroupKind.live,
                                child: Text('Live TV'),
                              ),
                              DropdownMenuItem(
                                value: CatalogGroupKind.movie,
                                child: Text('Movies'),
                              ),
                              DropdownMenuItem(
                                value: CatalogGroupKind.series,
                                child: Text('Series'),
                              ),
                            ],
                            onChanged: _saving
                                ? null
                                : (kind) {
                                    if (kind == null || kind == _groupKind) {
                                      return;
                                    }
                                    setState(() {
                                      _groupKind = kind;
                                      _groupLoadGeneration++;
                                      _loadingGroups = false;
                                      _groupLoadFailed = false;
                                    });
                                    if (!_groups.containsKey(kind)) {
                                      _loadGroups();
                                    }
                                  },
                          ),
                          if (_groupSaveError != null)
                            Text(
                              _groupSaveError!,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                          if (_loadingGroups)
                            const LinearProgressIndicator()
                          else if (_groupLoadFailed)
                            Row(
                              children: [
                                const Expanded(
                                  child: Text('Could not load groups.'),
                                ),
                                TextButton(
                                  onPressed: _loadGroups,
                                  child: const Text('Retry'),
                                ),
                              ],
                            )
                          else if (_groups[_groupKind]?.isEmpty ?? true)
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 12),
                              child: Text(
                                'No groups available. Import the playlist first.',
                              ),
                            )
                          else
                            SizedBox(
                              height: 240,
                              child: Builder(
                                builder: (context) {
                                  final groups = _groups[_groupKind]!;
                                  final titles = groups.keys.toList();
                                  return ListView.builder(
                                    itemCount: titles.length,
                                    itemBuilder: (context, index) {
                                      final title = titles[index];
                                      final key = (_groupKind, title);
                                      final visible = groups[title]!;
                                      return SwitchListTile(
                                        title: Text(title),
                                        subtitle: Text(
                                          visible ? 'Visible' : 'Hidden',
                                        ),
                                        secondary: Icon(
                                          visible
                                              ? Icons.visibility_outlined
                                              : Icons.visibility_off_outlined,
                                        ),
                                        value: visible,
                                        onChanged:
                                            _saving ||
                                                _pendingGroups.contains(key)
                                            ? null
                                            : (visible) => _setGroupVisibility(
                                                _groupKind,
                                                title,
                                                visible,
                                              ),
                                      );
                                    },
                                  );
                                },
                              ),
                            ),
                        ],
                        if (_saving && _importProgress != null) ...[
                          const SizedBox(height: 12),
                          ImportProgressIndicator(progress: _importProgress!),
                        ],
                        if (_saveError != null) ...[
                          const SizedBox(height: 12),
                          Text(
                            _saveError!,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                          if (widget.controller.verboseErrorsEnabled &&
                              _saveDiagnostics != null) ...[
                            const SizedBox(height: 12),
                            PlaylistErrorDetails(
                              diagnostics: _saveDiagnostics!,
                            ),
                          ],
                        ],
                        const SizedBox(height: 20),
                        Wrap(
                          alignment: WrapAlignment.end,
                          spacing: 12,
                          runSpacing: 8,
                          children: [
                            OutlinedButton(
                              onPressed: _saving
                                  ? null
                                  : () {
                                      _editor.cancelVerification();
                                      widget.onBack();
                                    },
                              child: const Text('Cancel'),
                            ),
                            FilledButton(
                              focusNode: _saveFocusNode,
                              onPressed:
                                  _saving ||
                                      _savingRefreshMode ||
                                      _editor.checking ||
                                      _savedButRefreshFailed
                                  ? null
                                  : _save,
                              child: _saving
                                  ? const SizedBox(
                                      height: 18,
                                      width: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Text('Save'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> showPlaylistEditor(
  BuildContext context, {
  required PlaylistsController controller,
  ManagedPlaylist? playlist,
}) async {
  await Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (routeContext) => PlaylistEditorScreen(
        controller: controller,
        playlist: playlist,
        onBack: () => Navigator.of(routeContext).pop(),
      ),
    ),
  );
}
