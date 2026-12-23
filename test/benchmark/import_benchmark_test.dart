import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../tool/benchmark_import.dart';

void main() {
  test('event-loop delay does not accumulate after a missed timer tick', () {
    final tracker = EventLoopDelayTracker();
    tracker.record(const Duration(milliseconds: 16));
    tracker.record(const Duration(milliseconds: 216));
    tracker.record(const Duration(milliseconds: 232));
    tracker.record(const Duration(milliseconds: 248));

    expect(tracker.maxDelay, const Duration(milliseconds: 184));
    expect(tracker.delayedTicks, 1);
  });

  test('benchmark reports separate catalog and search readiness', () async {
    final directory = await Directory.systemTemp.createTemp(
      'import_benchmark_',
    );
    addTearDown(() => directory.delete(recursive: true));
    final output = File(p.join(directory.path, 'report.json'));

    await runBenchmark([
      '--count=20',
      '--scenario=identical',
      '--out=${output.path}',
    ]);

    final report =
        jsonDecode(await output.readAsString()) as Map<String, dynamic>;
    final scenarios = report['scenarios'] as List<dynamic>;
    final scenario = scenarios.single as Map<String, dynamic>;
    final cold = scenario['cold'] as Map<String, dynamic>;
    final warm = scenario['refresh'] as Map<String, dynamic>;

    expect(cold['items'], 20);
    expect(cold['indexedRows'], 20);
    expect(cold['searchReadyMs'], greaterThanOrEqualTo(cold['wallMs'] as int));
    expect(cold['stageUs'], contains('db.import.bulk_load'));
    expect(cold['worker'], contains('parsingCpuUs'));
    expect(warm['indexedRows'], 0);
    expect(warm['stageUs'], contains('db.import.snapshot'));
    expect(warm['stageUs'], isNot(contains('db.import.bulk_load')));
  });

  test(
    'conditional benchmark verifies a body-free unchanged refresh',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'import_conditional_',
      );
      addTearDown(() => directory.delete(recursive: true));
      final output = File(p.join(directory.path, 'report.json'));
      await runBenchmark([
        '--count=20',
        '--scenario=conditional',
        '--out=${output.path}',
      ]);
      final report =
          jsonDecode(await output.readAsString()) as Map<String, dynamic>;
      final scenario =
          (report['scenarios'] as List<dynamic>).single as Map<String, dynamic>;
      final warm = scenario['refresh'] as Map<String, dynamic>;
      expect(warm['state'], 'unchanged');
      expect(warm['receivedBytes'], 0);
      expect(warm['parsedItems'], 0);
      expect(warm['indexedRows'], 0);
      expect(warm['stageUs'], isNot(contains('db.import.snapshot')));
    },
  );
}
