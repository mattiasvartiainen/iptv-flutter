import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../services/catalog/catalog_import_progress.dart';
import '../../../services/settings/settings_repository.dart';
import '../../../services/sources/playlist_pairing_server.dart';
import '../../../state/playlists_controller.dart';
import 'import_progress_indicator.dart';

class PlaylistPairingScreen extends StatefulWidget {
  const PlaylistPairingScreen({
    super.key,
    required this.controller,
    required this.pairingService,
    required this.onBack,
  });

  final PlaylistsController controller;
  final PlaylistPairingService pairingService;
  final VoidCallback onBack;

  @override
  State<PlaylistPairingScreen> createState() => _PlaylistPairingScreenState();
}

class _PlaylistPairingScreenState extends State<PlaylistPairingScreen> {
  final _confirmFocusNode = FocusNode();
  final _pageFocusScope = FocusScopeNode(
    debugLabel: 'Playlist phone pairing page',
    traversalEdgeBehavior: TraversalEdgeBehavior.parentScope,
    directionalTraversalEdgeBehavior: TraversalEdgeBehavior.parentScope,
  );
  final _scrollController = ScrollController();
  PlaylistPairingSession? _session;
  PlaylistSourceConfig? _draft;
  Uri? _selectedAddress;
  String? _error;
  bool _saving = false;
  CatalogImportProgress? _importProgress;
  bool _savedButUpdateFailed = false;
  bool _starting = false;

  @override
  void initState() {
    super.initState();
    unawaited(_startPairing());
  }

  @override
  void dispose() {
    _confirmFocusNode.dispose();
    _pageFocusScope.dispose();
    _scrollController.dispose();
    unawaited(widget.pairingService.close());
    super.dispose();
  }

  Future<void> _startPairing() async {
    if (_starting) return;
    setState(() {
      _starting = true;
      _error = null;
    });
    try {
      final session = await widget.pairingService.start();
      if (!mounted) {
        await widget.pairingService.close();
        return;
      }
      setState(() {
        _session = session;
        _selectedAddress = session.addresses.first;
      });
      unawaited(_waitForSubmission(session));
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'Could not start pairing. Check the TV network connection.';
        });
      }
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  Future<void> _waitForSubmission(PlaylistPairingSession session) async {
    try {
      final draft = await session.submission;
      if (!mounted || draft == null) return;
      setState(() => _draft = draft);
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted || !_scrollController.hasClients) return;
        await _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        );
        if (mounted) _confirmFocusNode.requestFocus();
      });
    } on TimeoutException {
      if (mounted) {
        setState(() {
          _error = 'Pairing expired. Close this window and try again.';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'Could not receive playlist details. Try pairing again.';
        });
      }
    }
  }

  Future<void> _save() async {
    final draft = _draft;
    if (draft == null || _saving || _savedButUpdateFailed) return;
    setState(() {
      _saving = true;
      _importProgress = null;
      _error = null;
    });
    try {
      final saved = await widget.controller.savePlaylistConfig(
        draft,
        onImportProgress: (progress) {
          if (mounted) setState(() => _importProgress = progress);
        },
      );
      if (!mounted) return;
      if (saved) {
        widget.onBack();
      } else {
        setState(() {
          _savedButUpdateFailed = widget.controller.playlistSaveCommitted;
          _error = _savedButUpdateFailed
              ? 'The playlist was saved, but could not be updated. ${widget.controller.errorMessage ?? 'Try again from Settings.'}'
              : widget.controller.errorMessage ??
                    'Could not save this playlist. Try again.';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'Could not save this playlist. Try again.';
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    final selectedAddress = _selectedAddress;
    return PopScope<bool>(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) unawaited(widget.pairingService.close());
      },
      child: FocusScope(
        node: _pageFocusScope,
        child: FocusTraversalGroup(
          child: Scaffold(
            appBar: AppBar(
              leading: IconButton(
                tooltip: 'Back',
                onPressed: widget.onBack,
                icon: const Icon(Icons.arrow_back),
              ),
              title: const Text('Pair with phone'),
            ),
            body: SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 620),
                  child: ListView(
                    controller: _scrollController,
                    key: const ValueKey('playlist-pairing-scroll'),
                    padding: const EdgeInsets.all(20),
                    children: [
                      const Text(
                        'Scan this code to enter playlist details from your phone.',
                        textAlign: TextAlign.center,
                      ),
                      if (session != null && selectedAddress != null) ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(12),
                          color: Colors.white,
                          child: Semantics(
                            label: 'One-time playlist pairing QR code',
                            child: ExcludeSemantics(
                              child: QrImageView(
                                key: const ValueKey('playlist-pairing-qr'),
                                data: selectedAddress.toString(),
                                size: 220,
                                backgroundColor: Colors.white,
                                errorCorrectionLevel: QrErrorCorrectLevel.M,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        if (session.addresses.length > 1)
                          DropdownButton<Uri>(
                            value: selectedAddress,
                            isExpanded: true,
                            items: session.addresses
                                .map(
                                  (address) => DropdownMenuItem(
                                    value: address,
                                    child: Text(address.host),
                                  ),
                                )
                                .toList(growable: false),
                            onChanged: (address) {
                              if (address != null) {
                                setState(() => _selectedAddress = address);
                              }
                            },
                          )
                        else
                          SelectableText(selectedAddress.toString()),
                        const SizedBox(height: 12),
                        if (_draft case final draft?) ...[
                          const Icon(Icons.verified_outlined, size: 40),
                          const SizedBox(height: 8),
                          Text(
                            'Add "${draft.name}"?',
                            style: Theme.of(context).textTheme.titleLarge,
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            draft.kind == PlaylistSourceKind.url
                                ? 'M3U playlist'
                                : 'Xtream Codes account',
                          ),
                          const SizedBox(height: 8),
                          Text('Source: ${draft.summary}'),
                          const SizedBox(height: 8),
                          const Text(
                            'Credentials stay on this TV and are saved only after you confirm.',
                            textAlign: TextAlign.center,
                          ),
                        ] else ...[
                          const Text(
                            'Phone and TV must be on the same Wi-Fi. Details are sent over unencrypted local HTTP, so use a trusted network.',
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ] else if (_error == null) ...[
                        const CircularProgressIndicator(),
                        const SizedBox(height: 12),
                        const Text('Starting one-time pairing...'),
                      ],
                      if (_saving && _importProgress != null) ...[
                        const SizedBox(height: 12),
                        ImportProgressIndicator(progress: _importProgress!),
                      ],
                      if (_error case final error?) ...[
                        const SizedBox(height: 12),
                        Text(
                          error,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ],
                      const SizedBox(height: 20),
                      Wrap(
                        alignment: WrapAlignment.end,
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton(
                            onPressed: _saving ? null : widget.onBack,
                            child: const Text('Cancel'),
                          ),
                          if (session == null ||
                              (_error != null && !_savedButUpdateFailed))
                            OutlinedButton(
                              onPressed: _starting ? null : _startPairing,
                              child: Text(
                                _starting ? 'Starting...' : 'Try again',
                              ),
                            ),
                          if (_draft != null)
                            FilledButton(
                              focusNode: _confirmFocusNode,
                              onPressed: _saving || _savedButUpdateFailed
                                  ? null
                                  : _save,
                              child: _saving
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Text('Add playlist'),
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
    );
  }
}

Future<void> showPlaylistPairing(
  BuildContext context, {
  required PlaylistsController controller,
  required PlaylistPairingService pairingService,
}) async {
  await Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (routeContext) => PlaylistPairingScreen(
        controller: controller,
        pairingService: pairingService,
        onBack: () => Navigator.of(routeContext).pop(),
      ),
    ),
  );
}
