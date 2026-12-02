import 'dart:convert';
import 'dart:io';

import 'package:integration_test/integration_test_driver.dart';

Future<void> main() => integrationDriver(
  writeResponseOnFailure: true,
  responseDataCallback: (data) async {
    if (data == null) return;
    final file = File('build/performance/${data['suite']}.json');
    await file.parent.create(recursive: true);
    await file.writeAsString(const JsonEncoder.withIndent('  ').convert(data));
    stdout.writeln('Performance report: ${file.path}');

    final rawLimit = Platform.environment['PERF_MAX_OVER_BUDGET_PERCENT'];
    final limit = rawLimit == null ? null : double.parse(rawLimit);
    if (limit != null && (!limit.isFinite || limit < 0 || limit > 100)) {
      throw ArgumentError(
        'PERF_MAX_OVER_BUDGET_PERCENT must be between 0 and 100.',
      );
    }
    final failures = <String>[];
    final suites = data['suites'] as Map<String, dynamic>;
    for (final suite in suites.entries) {
      for (final sample in (suite.value as Map<String, dynamic>).entries) {
        for (final phase in (sample.value as Map<String, dynamic>).entries) {
          final metrics = phase.value;
          if (metrics is! Map<String, dynamic>) continue;
          final n = metrics['frames'] as int;
          final late = metrics['overBudgetFrames'] as int;
          final name = '${suite.key}/${sample.key}/${phase.key}';
          stdout.writeln(
            '$name  UI P95 ${metrics['uiUs']['p95']} µs  '
            'raster P95 ${metrics['rasterUs']['p95']} µs  over budget $late/$n',
          );
          if (limit != null && 100 * late / n > limit) failures.add(name);
        }
      }
    }
    if (failures.isNotEmpty) {
      throw StateError(
        'Exceeded $limit% over-budget frames: ${failures.join(', ')}',
      );
    }
  },
);
