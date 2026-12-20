import 'package:flutter/foundation.dart';

import '../catalog/catalog_query.dart';

enum LiveEpgFailure {
  network,
  timeout,
  denied,
  unavailable,
  serverUnavailable,
  rateLimited,
  malformed,
  sourceMismatch,
  unverified,
}

@immutable
class LiveEpgProgram {
  const LiveEpgProgram({
    required this.title,
    required this.startsAt,
    required this.endsAt,
    this.description,
  });

  final String title;
  final DateTime startsAt;
  final DateTime endsAt;
  final String? description;
}

@immutable
class LiveEpgNowNext {
  const LiveEpgNowNext({this.current, this.next, this.programmes = const []});

  final LiveEpgProgram? current;
  final LiveEpgProgram? next;
  final List<LiveEpgProgram> programmes;
}

@immutable
class LiveEpgGroupResult {
  LiveEpgGroupResult({
    required Map<String, LiveEpgNowNext> schedules,
    required this.isAvailable,
    this.hasFailures = false,
    this.failure,
  }) : schedules = Map.unmodifiable(schedules);

  final Map<String, LiveEpgNowNext> schedules;
  final bool isAvailable;
  final bool hasFailures;
  final LiveEpgFailure? failure;
}

abstract interface class LiveEpgRepository {
  Future<LiveEpgGroupResult> loadNowNext(List<CatalogItemSummary> channels);
}
