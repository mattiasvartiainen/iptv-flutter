import 'dart:async';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../services/settings/settings_repository.dart';
import '../../../services/sources/playlist_pairing_server.dart';
import '../../../state/playlists_controller.dart';

class _PlaylistPairingDialog extends StatefulWidget {
  const _PlaylistPairingDialog({
    required this.controller,
    required this.pairingService,
    this.initialSession,
    this.initialError,
  });

  final PlaylistsController controller;
  final PlaylistPairingService pairingService;
  final PlaylistPairingSession? initialSession;
  final String? initialError;

  @override
  State<_PlaylistPairingDialog> createState() => _PlaylistPairingDialogState();
}

class _PlaylistPairingDialogState extends State<_PlaylistPairingDialog> {
  final _confirmFocusNode = FocusNode();
  PlaylistPairingSession? _session;
  PlaylistSourceConfig? _draft;
  Uri? _selectedAddress;
  String? _error;
  bool _saving = false;
  bool _starting = false;

  @override
  void initState() {
    super.initState();
    _session = widget.initialSession;
    _selectedAddress = widget.initialSession?.addresses.first;
    _error = widget.initialError;
    if (_session case final session?) unawaited(_waitForSubmission(session));
  }

  @override
  void dispose() {
    _confirmFocusNode.dispose();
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
      WidgetsBinding.instance.addPostFrameCallback((_) {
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
    if (draft == null || _saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final saved = await widget.controller.savePlaylistConfig(draft);
      if (!mounted) return;
      if (saved) {
        Navigator.of(context).pop(true);
      } else {
        setState(() {
          _error =
              widget.controller.errorMessage ??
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
      child: Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 620,
            maxHeight: MediaQuery.sizeOf(context).height * 0.9,
          ),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Pair with phone',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 12),
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (session != null && selectedAddress != null) ...[
                          Text(
                            _draft == null
                                ? 'Scan this code with your phone. The pairing link expires in 5 minutes and works once.'
                                : 'Playlist received. Confirm it on this TV.',
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 16),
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
                            const SizedBox(height: 12),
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
                            const SizedBox(height: 12),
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
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    TextButton(
                      onPressed: _saving
                          ? null
                          : () => Navigator.of(context).pop(false),
                      child: const Text('Cancel'),
                    ),
                    if (session == null || _error != null)
                      OutlinedButton(
                        onPressed: _starting ? null : _startPairing,
                        child: Text(_starting ? 'Starting...' : 'Try again'),
                      ),
                    if (_draft != null)
                      FilledButton(
                        focusNode: _confirmFocusNode,
                        onPressed: _saving ? null : _save,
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
    );
  }
}

Future<void> showPlaylistPairing(
  BuildContext context, {
  required PlaylistsController controller,
  required PlaylistPairingService pairingService,
}) async {
  PlaylistPairingSession? session;
  String? startError;
  try {
    session = await pairingService.start();
  } catch (_) {
    startError = 'Could not start pairing. Check the TV network connection.';
  }
  if (!context.mounted) {
    await pairingService.close();
    return;
  }
  final saved = await showDialog<bool>(
    context: context,
    builder: (_) => _PlaylistPairingDialog(
      controller: controller,
      pairingService: pairingService,
      initialSession: session,
      initialError: startError,
    ),
  );
  if (saved == true && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Playlist saved. Select it to import the catalog.'),
      ),
    );
  }
}
