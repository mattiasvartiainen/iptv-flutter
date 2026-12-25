import 'package:material_ui/material_ui.dart';

import '../theme/app_tokens.dart';

class ArtworkEntrance extends StatefulWidget {
  const ArtworkEntrance({super.key, required this.child});

  final Widget child;

  static Widget item(BuildContext context, int index, Widget child) {
    final entrance = context.findAncestorStateOfType<_ArtworkEntranceState>();
    if (entrance == null) return child;
    return _ArtworkSlot(progress: entrance._progress, index: index, child: child);
  }

  @override
  State<ArtworkEntrance> createState() => _ArtworkEntranceState();
}

class _ArtworkEntranceState extends State<ArtworkEntrance>
    with SingleTickerProviderStateMixin {
  static const slots = 16;
  late final _progress = AnimationController(
    vsync: this,
    duration: AppTokens.artworkEntranceDuration,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.maybeDisableAnimationsOf(context) == true) {
      _progress.value = 1;
    } else if (_progress.isDismissed && !_progress.isAnimating) {
      _progress.forward();
    }
  }

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _ArtworkSlot extends InheritedWidget {
  const _ArtworkSlot({
    required this.progress,
    required this.index,
    required super.child,
  });

  final Animation<double> progress;
  final int index;

  bool get ready => progress.value >=
      (index + 1).clamp(1, _ArtworkEntranceState.slots) /
          _ArtworkEntranceState.slots;

  @override
  bool updateShouldNotify(_ArtworkSlot oldWidget) =>
      index != oldWidget.index || progress != oldWidget.progress;
}

class MediaArtwork extends StatelessWidget {
  const MediaArtwork({
    super.key,
    this.imageUrl,
    this.fit = BoxFit.contain,
    this.decodeWidth = 320,
    this.decodeHeight = 480,
    this.resizePolicy = ResizeImagePolicy.exact,
    this.fallbackIcon = Icons.ondemand_video,
  });

  final String? imageUrl;
  final BoxFit fit;
  final int decodeWidth;
  final int decodeHeight;
  final ResizeImagePolicy resizePolicy;
  final IconData fallbackIcon;

  @override
  Widget build(BuildContext context) {
    final fallback = Icon(fallbackIcon, size: 24);
    final url = imageUrl?.trim();
    if (url == null || url.isEmpty) return fallback;
    final slot = MediaQuery.maybeDisableAnimationsOf(context) == true
        ? null
        : context.dependOnInheritedWidgetOfExactType<_ArtworkSlot>();
    final image = Image(
      image: ResizeImage(
        NetworkImage(url),
        width: decodeWidth,
        height: decodeHeight,
        policy: resizePolicy,
      ),
      width: double.infinity,
      fit: fit,
      excludeFromSemantics: true,
      errorBuilder: (context, error, stackTrace) => fallback,
      loadingBuilder: slot == null
          ? (context, child, progress) => progress == null ? child : fallback
          : null,
      frameBuilder: slot == null
          ? null
          : (context, child, frame, _) {
              if (frame == null) return fallback;
              return TweenAnimationBuilder<double>(
                key: ValueKey(url),
                tween: Tween(begin: 0, end: 1),
                duration: AppTokens.artworkFadeDuration,
                curve: Curves.easeOut,
                child: child,
                builder: (context, opacity, child) => Stack(
                  alignment: Alignment.center,
                  children: [
                    if (opacity < 1) Opacity(opacity: 1 - opacity, child: fallback),
                    Opacity(opacity: opacity, child: child),
                  ],
                ),
              );
            },
    );
    if (slot == null) return image;
    return ListenableBuilder(
      listenable: slot.progress,
      child: image,
      builder: (context, child) => slot.ready ? child! : fallback,
    );
  }
}
