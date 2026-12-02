import 'dart:convert';
import 'dart:io';

import 'package:integration_test/integration_test_driver.dart';

Future<void> main() => integrationDriver(
  writeResponseOnFailure: true,
  responseDataCallback: (data) async {
    if (data == null) return;
    final file = File('build/canvas-performance.json');
    await file.parent.create(recursive: true);
    await file.writeAsString(
      const JsonEncoder.withIndent('  ').convert({
        'samples': data['suites']['canvas'],
        'semanticsEnabled': data['semanticsEnabled'],
      }),
    );
    stdout.writeln('Canvas frame timings: ${file.path}');
  },
);
