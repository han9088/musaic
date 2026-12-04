import 'dart:io';

import 'package:audius_example/features/audius/audius_controller.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'a failed update preserves the running session and a successful update resets grants',
    (tester) async {
      final base = await getTemporaryDirectory();
      await base.create(recursive: true);
      final dir = await base.createTemp('audius-update-test-');
      final file = File.fromUri(dir.uri.resolve('audius.musaic'));
      final model = AudiusController(documentsDirectory: () async => dir);
      try {
        await model.reload();
        expect(model.origin, '随附示例');
        await model.authorize({1, 2});
        final config = model.config;
        await file.writeAsBytes([0, 1, 2]);
        await model.reload();
        expect(model.error, isNotEmpty);
        expect(model.config, same(config));
        expect(model.mediaGranted, isTrue);
        final data = await rootBundle.load('assets/audius.musaic');
        await file.writeAsBytes(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        );
        await model.retry();
        expect(model.error, isEmpty);
        expect(model.origin, '文档目录');
        expect(model.config!.id, 'audius');
        expect(model.mediaGranted, isFalse);
        await file.delete();
        await model.reload();
        expect(model.origin, '随附示例');
      } finally {
        await model.shutdown();
        model.dispose();
        await dir.delete(recursive: true);
      }
    },
  );
}
