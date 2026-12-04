import 'dart:async';

import 'package:audius_example/features/audius/audius_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:musaic_extension_runtime/musaic_extension_runtime.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('a burst executes the active search and the newest queued query', (
    _,
  ) async {
    final sent = <String>[];
    final started = Completer<void>(), release = Completer<void>();
    final model = AudiusController(
      transport: (method, uri, recheck) async {
        final query = uri.queryParameters['query'];
        if (query != null) {
          sent.add(query);
          if (query == 'q0') {
            started.complete();
            await release.future;
          }
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
        return const NetworkReply(200, '{"data":[]}');
      },
    );
    try {
      await model.reload();
      await model.authorize({0});
      final pending = [model.search('q0')];
      await started.future.timeout(const Duration(seconds: 5));
      final watch = Stopwatch()..start();
      for (var i = 1; i < 12; i++) {
        pending.add(model.search('q$i'));
      }
      release.complete();
      await Future.wait(pending);
      print(
        'Audius burst requests=${sent.length} elapsedMs=${watch.elapsedMilliseconds}',
      );
      expect(model.query, 'q11');
      expect(sent, ['q0', 'q11']);
    } finally {
      if (!release.isCompleted) release.complete();
      await model.shutdown();
      model.dispose();
    }
  });
}
