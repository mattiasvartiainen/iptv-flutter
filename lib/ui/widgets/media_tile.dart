import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../platform/app_environment.dart';
import '../theme/app_tokens.dart';
import 'media_artwork.dart';

enum MediaTilePresentation { standard, poster, artwork, livePreview }

class MediaTile extends StatefulWidget {
  const MediaTile({
    super.key,
    required this.title,
    this.subtitle,
    this.icon,
    this.imageUrl,
    required this.onActivate,
    this.autofocus = false,
    this.focusNode,
    this.selected = false,
    this.listView = false,
    this.showListArtwork = false,
    this.episodeRow = false,
    this.keepAliveWhileFocused = false,
    this.onFocusChanged,
    this.presentation = MediaTilePresentation.standard,
    this.compactHomePreview = false,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final String? imageUrl;
  final VoidCallback onActivate;
  final bool autofocus;
  final FocusNode? focusNode;
  final bool selected;
  final bool listView;
  final bool showListArtwork;
  final bool episodeRow;
  final bool keepAliveWhileFocused;
  final ValueChanged<bool>? onFocusChanged;
  final MediaTilePresentation presentation;
  final bool compactHomePreview;

  @override
  State<MediaTile> createState() => _MediaTileState();
}

class _MediaTileState extends State<MediaTile>
    with AutomaticKeepAliveClientMixin {
  bool _showFocus = false;
  bool _focused = false;
  @override
  bool get wantKeepAlive => widget.keepAliveWhileFocused && _focused;
  late FocusNode _focusNode;
  late bool _ownsFocusNode;

  @override
  void initState() {
    super.initState();
    _setFocusNode(widget.focusNode);
  }

  void _setFocusNode(FocusNode? focusNode) {
    _ownsFocusNode = focusNode == null;
    _focusNode = focusNode ?? FocusNode();
  }

  @override
  void didUpdateWidget(covariant MediaTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.keepAliveWhileFocused != widget.keepAliveWhileFocused) {
      updateKeepAlive();
    }
    if (oldWidget.focusNode != widget.focusNode) {
      if (_ownsFocusNode) _focusNode.dispose();
      _setFocusNode(widget.focusNode);
    }
    if (!oldWidget.autofocus && widget.autofocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (ModalRoute.of(context)?.isCurrent != true ||
            Navigator.of(context, rootNavigator: true).canPop()) {
          return;
        }
        final focusedTile = FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<MediaTile>();
        if (focusedTile == null) _focusNode.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    if (_ownsFocusNode) _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final remoteScale = AppEnvironment.maybeOf(context)?.remoteUiScale ?? 1.0;
    final subtitle = widget.subtitle;
    final imageUrl = widget.imageUrl?.trim();
    final fallback = Icon(widget.icon ?? Icons.ondemand_video, size: 24);
    return FocusableActionDetector(
      includeFocusSemantics: false,
      mouseCursor: SystemMouseCursors.click,
      autofocus: widget.autofocus,
      focusNode: _focusNode,
      onFocusChange: (focused) {
        setState(() => _focused = focused);
        updateKeepAlive();
        widget.onFocusChanged?.call(focused);
      },
      onShowFocusHighlight: (show) => setState(() => _showFocus = show),
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onActivate();
            return null;
          },
        ),
      },
      child: Semantics(
        button: true,
        selected: widget.selected,
        focusable: true,
        focused: _focused,
        label: widget.title,
        value: subtitle,
        onTap: widget.onActivate,
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: widget.onActivate,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: AppTokens.remoteTargetSize * remoteScale,
              minHeight: AppTokens.remoteTargetSize * remoteScale,
            ),
            child: Padding(
              padding: const EdgeInsets.all(AppTokens.tileFocusInset),
              child: AnimatedScale(
                scale: _showFocus && !disableAnimations
                    ? AppTokens.tileFocusScale
                    : 1,
                duration: disableAnimations
                    ? Duration.zero
                    : AppTokens.focusDuration,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: widget.selected
                        ? theme.colorScheme.secondaryContainer
                        : theme.cardTheme.color ??
                              theme.colorScheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(AppTokens.cardRadius),
                    border: Border.all(
                      color: _showFocus
                          ? AppTokens.focusRing
                          : Colors.transparent,
                      width: AppTokens.focusRingWidth * remoteScale,
                    ),
                  ),
                  child: Padding(
                    padding: EdgeInsets.all(
                      widget.presentation == MediaTilePresentation.artwork &&
                              !widget.listView
                          ? AppTokens.focusRingWidth * remoteScale
                          : widget.presentation ==
                                    MediaTilePresentation.livePreview &&
                                widget.compactHomePreview
                          ? 8
                          : AppTokens.compactCardPadding,
                    ),
                    child:
                        widget.listView &&
                            widget.presentation !=
                                MediaTilePresentation.livePreview
                        ? Row(
                            children: [
                              if (widget.showListArtwork || widget.episodeRow)
                                SizedBox(
                                  width: widget.episodeRow ? 80 : 48,
                                  height: 48,
                                  child: MediaArtwork(
                                    imageUrl: imageUrl,
                                    fallbackIcon:
                                        widget.icon ?? Icons.ondemand_video,
                                    decodeWidth: AppTokens.artworkDecodeWidth,
                                    decodeHeight: AppTokens.artworkDecodeHeight,
                                    resizePolicy: widget.episodeRow
                                        ? ResizeImagePolicy.fit
                                        : ResizeImagePolicy.exact,
                                  ),
                                )
                              else
                                fallback,
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      widget.title,
                                      maxLines: widget.episodeRow ? 2 : 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.titleMedium,
                                    ),
                                    if (subtitle != null && subtitle.isNotEmpty)
                                      Text(
                                        subtitle,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(
                                              color: theme
                                                  .colorScheme
                                                  .onSurfaceVariant,
                                            ),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          )
                        : widget.presentation == MediaTilePresentation.artwork
                        ? _ArtworkPreview(
                            title: widget.title,
                            subtitle: subtitle,
                            imageUrl: imageUrl,
                            icon: widget.icon,
                            compact: widget.compactHomePreview,
                            showInfo:
                                !(AppEnvironment.maybeOf(
                                      context,
                                    )?.supportsHover ??
                                    false) ||
                                _focused ||
                                imageUrl == null ||
                                imageUrl.isEmpty,
                          )
                        : widget.presentation ==
                              MediaTilePresentation.livePreview
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  SizedBox(
                                    width: widget.compactHomePreview ? 24 : 48,
                                    height: widget.compactHomePreview ? 24 : 48,
                                    child: MediaArtwork(
                                      imageUrl: imageUrl,
                                      fallbackIcon:
                                          widget.icon ?? Icons.live_tv,
                                      decodeWidth: 96,
                                      decodeHeight: 96,
                                    ),
                                  ),
                                  SizedBox(
                                    width: widget.compactHomePreview ? 4 : 8,
                                  ),
                                  Expanded(
                                    child: Text(
                                      widget.title,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.titleMedium,
                                    ),
                                  ),
                                ],
                              ),
                              if (subtitle != null && subtitle.isNotEmpty) ...[
                                const SizedBox(height: 12),
                                Expanded(
                                  child: Text(
                                    subtitle,
                                    maxLines: 4,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: theme.colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          )
                        : widget.presentation == MediaTilePresentation.poster
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(
                                    AppTokens.progressRadius,
                                  ),
                                  child: ColoredBox(
                                    color: theme.colorScheme.surfaceContainer,
                                    child: SizedBox.expand(
                                      child: MediaArtwork(
                                        imageUrl: imageUrl,
                                        fallbackIcon:
                                            widget.icon ?? Icons.ondemand_video,
                                        decodeWidth: 320,
                                        decodeHeight: 480,
                                        resizePolicy: ResizeImagePolicy.fit,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 8),
                              SizedBox(
                                height:
                                    MediaQuery.textScalerOf(context).scale(
                                      theme.textTheme.titleMedium?.fontSize ??
                                          16,
                                    ) *
                                    (theme.textTheme.titleMedium?.height ??
                                        1.25) *
                                    2,
                                child: Text(
                                  widget.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    color: widget.selected
                                        ? theme.colorScheme.onSecondaryContainer
                                        : theme.colorScheme.onSurface,
                                  ),
                                ),
                              ),
                              if (subtitle != null && subtitle.isNotEmpty) ...[
                                const SizedBox(height: 4),
                                SizedBox(
                                  height:
                                      MediaQuery.textScalerOf(context).scale(
                                        theme.textTheme.bodySmall?.fontSize ??
                                            12,
                                      ) *
                                      (theme.textTheme.bodySmall?.height ??
                                          1.33) *
                                      2,
                                  child: Text(
                                    subtitle,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: widget.selected
                                          ? theme
                                                .colorScheme
                                                .onSecondaryContainer
                                          : theme.colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Align(
                                  alignment: Alignment.topLeft,
                                  child: imageUrl == null || imageUrl.isEmpty
                                      ? fallback
                                      : ClipRRect(
                                          borderRadius: BorderRadius.circular(
                                            AppTokens.progressRadius,
                                          ),
                                          child: MediaArtwork(
                                            imageUrl: imageUrl,
                                            fallbackIcon:
                                                widget.icon ??
                                                Icons.ondemand_video,
                                            decodeWidth:
                                                AppTokens.artworkDecodeWidth,
                                            decodeHeight:
                                                AppTokens.artworkDecodeHeight,
                                          ),
                                        ),
                                ),
                              ),
                              Flexible(
                                flex: 2,
                                child: Text(
                                  widget.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    color: widget.selected
                                        ? theme.colorScheme.onSecondaryContainer
                                        : theme.colorScheme.onSurface,
                                  ),
                                ),
                              ),
                              if (subtitle != null && subtitle.isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Flexible(
                                  child: Text(
                                    subtitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: widget.selected
                                          ? theme
                                                .colorScheme
                                                .onSecondaryContainer
                                          : theme.colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ],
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

class _ArtworkPreview extends StatefulWidget {
  const _ArtworkPreview({
    required this.title,
    required this.subtitle,
    required this.imageUrl,
    required this.icon,
    required this.showInfo,
    required this.compact,
  });

  final String title;
  final String? subtitle;
  final String? imageUrl;
  final IconData? icon;
  final bool showInfo;
  final bool compact;

  @override
  State<_ArtworkPreview> createState() => _ArtworkPreviewState();
}

class _ArtworkPreviewState extends State<_ArtworkPreview> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => setState(() => _hovered = true),
    onExit: (_) => setState(() => _hovered = false),
    child: ClipRRect(
      borderRadius: BorderRadius.circular(
        AppTokens.cardRadius - AppTokens.focusRingWidth,
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          MediaArtwork(
            imageUrl: widget.imageUrl,
            fit: BoxFit.cover,
            fallbackIcon: widget.icon ?? Icons.movie_outlined,
            decodeWidth: 320,
            decodeHeight: 480,
            resizePolicy: ResizeImagePolicy.fit,
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: AnimatedOpacity(
              opacity: widget.showInfo || _hovered ? 1 : 0,
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : AppTokens.focusDuration,
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(12, 32, 12, 12),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.transparent, Colors.black87],
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _fitText(
                      Text(
                        widget.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(
                          context,
                        ).textTheme.titleMedium?.copyWith(color: Colors.white),
                      ),
                    ),
                    if (widget.subtitle != null &&
                        widget.subtitle!.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      _fitText(
                        Text(
                          widget.subtitle!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(
                            context,
                          ).textTheme.bodySmall?.copyWith(color: Colors.white),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _fitText(Widget text) => widget.compact ? Flexible(child: text) : text;
}
