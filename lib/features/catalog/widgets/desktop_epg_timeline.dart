import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../../services/catalog/catalog_query.dart';
import '../../../services/epg/live_epg_repository.dart';
import '../../../services/playback/playback_labels.dart';
import '../../../state/catalog_view_state.dart';
import '../../../ui/widgets/paged_grid_view.dart';

class DesktopEpgTimeline extends StatefulWidget {
  const DesktopEpgTimeline({
    super.key,
    required this.collection,
    required this.channels,
    required this.schedules,
    required this.channelBuilder,
    required this.onProgrammeSelected,
    required this.channelWidth,
    required this.rowHeight,
  });

  final PagedCollection<CatalogItemSummary> collection;
  final List<CatalogItemSummary> channels;
  final Map<String, LiveEpgNowNext> schedules;
  final Widget Function(BuildContext, CatalogItemSummary) channelBuilder;
  final ValueChanged<CatalogItemSummary> onProgrammeSelected;
  final double channelWidth;
  final double rowHeight;

  @override
  State<DesktopEpgTimeline> createState() => _DesktopEpgTimelineState();
}

class _DesktopEpgTimelineState extends State<DesktopEpgTimeline> {
  static const _hourWidth = 180.0;
  static const _hours = 48;
  late final DateTime _start;
  late final ScrollController _horizontal;
  late double _offset;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _start = DateTime(
      now.year,
      now.month,
      now.day,
      now.hour,
    ).subtract(const Duration(hours: 12));
    _offset = (_position(now) - 200).clamp(0, _hours * _hourWidth);
    _horizontal = ScrollController(initialScrollOffset: _offset)
      ..addListener(_scrollChanged);
  }

  @override
  void dispose() {
    _horizontal
      ..removeListener(_scrollChanged)
      ..dispose();
    super.dispose();
  }

  double _position(DateTime time) =>
      time.difference(_start).inMilliseconds /
      Duration.millisecondsPerHour *
      _hourWidth;

  void _scrollChanged() {
    if (mounted) setState(() => _offset = _horizontal.offset);
  }

  void _scrollTo(double offset) {
    if (!_horizontal.hasClients) return;
    _horizontal.jumpTo(offset.clamp(0, _horizontal.position.maxScrollExtent));
  }

  String _time(BuildContext context, DateTime value) =>
      MaterialLocalizations.of(
        context,
      ).formatTimeOfDay(TimeOfDay.fromDateTime(value.toLocal()));

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Container(
              width: widget.channelWidth,
              height: 48,
              decoration: BoxDecoration(color: scheme.surfaceContainerHigh),
              foregroundDecoration: BoxDecoration(
                border: Border(
                  right: BorderSide(color: scheme.outlineVariant),
                  bottom: BorderSide(color: scheme.outlineVariant),
                ),
              ),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Channels',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (widget.channelWidth >= 160)
                    IconButton(
                      tooltip: 'Earlier programmes',
                      onPressed: () => _scrollTo(_offset - 2 * _hourWidth),
                      icon: const Icon(Icons.chevron_left),
                    ),
                  if (widget.channelWidth >= 48)
                    IconButton(
                      tooltip: 'Jump to now',
                      onPressed: () =>
                          _scrollTo(_position(DateTime.now()) - 200),
                      icon: const Icon(Icons.schedule),
                    ),
                  if (widget.channelWidth >= 160)
                    IconButton(
                      tooltip: 'Later programmes',
                      onPressed: () => _scrollTo(_offset + 2 * _hourWidth),
                      icon: const Icon(Icons.chevron_right),
                    ),
                ],
              ),
            ),
            Expanded(
              child: Container(
                height: 48,
                color: scheme.surfaceContainerLow,
                child: Scrollbar(
                  controller: _horizontal,
                  thumbVisibility: true,
                  child: SingleChildScrollView(
                    key: const ValueKey('epg-timeline-scroll'),
                    controller: _horizontal,
                    scrollDirection: Axis.horizontal,
                    child: SizedBox(
                      width: _hours * _hourWidth,
                      child: Stack(
                        children: [
                          for (var hour = 0; hour < _hours; hour++)
                            Positioned(
                              left: hour * _hourWidth,
                              top: 4,
                              width: _hourWidth,
                              child: Text(
                                _hourLabel(context, hour),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.labelSmall,
                              ),
                            ),
                          Positioned(
                            left: _position(DateTime.now()),
                            top: 0,
                            bottom: 8,
                            child: Container(width: 2, color: scheme.error),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        Expanded(
          child: PagedGridView<CatalogItemSummary>(
            revealArtwork: true,
            collection: widget.collection,
            displayItems: widget.channels,
            resetScrollOnLoad: true,
            emptyMessage: 'No channels in this group.',
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 1,
              mainAxisExtent: widget.rowHeight,
            ),
            itemBuilder: (context, channel, _) => Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  width: widget.channelWidth,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        scheme.surfaceContainerHigh,
                        scheme.surfaceContainer,
                      ],
                    ),
                  ),
                  foregroundDecoration: BoxDecoration(
                    border: Border(
                      right: BorderSide(color: scheme.outlineVariant),
                      bottom: BorderSide(
                        color: scheme.outlineVariant.withValues(alpha: 0.5),
                      ),
                    ),
                  ),
                  child: Material(
                    type: MaterialType.transparency,
                    child: widget.channelBuilder(context, channel),
                  ),
                ),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final programmes =
                          widget.schedules[channel.id]?.programmes ?? const [];
                      return GestureDetector(
                        dragStartBehavior: DragStartBehavior.down,
                        onHorizontalDragUpdate: (details) =>
                            _scrollTo(_offset - details.delta.dx),
                        child: ClipRect(
                          child: Container(
                            key: ValueKey('epg-row-${channel.id}'),
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  scheme.surface,
                                  scheme.surfaceContainerLowest,
                                ],
                              ),
                              border: Border(
                                bottom: BorderSide(
                                  color: scheme.outlineVariant,
                                ),
                              ),
                            ),
                            child: Stack(
                              clipBehavior: Clip.hardEdge,
                              children: [
                                if (programmes.isEmpty)
                                  const Align(
                                    alignment: Alignment.centerLeft,
                                    child: Padding(
                                      padding: EdgeInsets.all(8),
                                      child: Text('No programme data'),
                                    ),
                                  ),
                                for (final programme in programmes)
                                  if (_position(programme.endsAt) > _offset &&
                                      _position(programme.startsAt) <
                                          _offset + constraints.maxWidth)
                                    Positioned(
                                      left: math.max(
                                        0,
                                        _position(programme.startsAt) - _offset,
                                      ),
                                      width:
                                          math.min(
                                            constraints.maxWidth,
                                            _position(programme.endsAt) -
                                                _offset,
                                          ) -
                                          math.max(
                                            0,
                                            _position(programme.startsAt) -
                                                _offset,
                                          ),
                                      top: 3,
                                      bottom: 3,
                                      child: _programme(
                                        context,
                                        channel,
                                        programme,
                                      ),
                                    ),
                                Positioned(
                                  left: _position(DateTime.now()) - _offset,
                                  top: 0,
                                  bottom: 0,
                                  child: IgnorePointer(
                                    child: Container(
                                      width: 2,
                                      color: scheme.error,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  String _hourLabel(BuildContext context, int hour) {
    final time = _start.add(Duration(hours: hour));
    if (hour == 0 || time.hour == 0) {
      final date = MaterialLocalizations.of(context).formatShortDate(time);
      return '$date  ${_time(context, time)}';
    }
    return _time(context, time);
  }

  Widget _programme(
    BuildContext context,
    CatalogItemSummary channel,
    LiveEpgProgram programme,
  ) {
    final now = DateTime.now();
    final current =
        !programme.startsAt.isAfter(now) && programme.endsAt.isAfter(now);
    final scheme = Theme.of(context).colorScheme;
    Widget cell = Container(
      key: ValueKey('epg-programme-${programme.title}-${programme.startsAt}'),
      margin: const EdgeInsets.only(right: 2),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: current ? scheme.primaryContainer : scheme.surfaceContainerHigh,
        border: Border.all(
          color: current ? scheme.primary : scheme.outlineVariant,
        ),
        borderRadius: BorderRadius.circular(4),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 30) return const SizedBox.shrink();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                safePlaybackLabel(programme.title),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              Text(
                '${_time(context, programme.startsAt)} - ${_time(context, programme.endsAt)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ],
          );
        },
      ),
    );
    cell = InkWell(
      onTap: () {
        final now = DateTime.now();
        if (!programme.startsAt.isAfter(now) && programme.endsAt.isAfter(now)) {
          widget.onProgrammeSelected(channel);
        }
      },
      child: cell,
    );
    final description = programme.description?.trim();
    if (description != null && description.isNotEmpty) {
      cell = Tooltip(
        message: safePlaybackLabel(description, maxLength: 512),
        constraints: const BoxConstraints(minHeight: 24, maxWidth: 360),
        textAlign: TextAlign.start,
        waitDuration: const Duration(seconds: 2),
        exitDuration: Duration.zero,
        child: cell,
      );
    }
    return cell;
  }
}
