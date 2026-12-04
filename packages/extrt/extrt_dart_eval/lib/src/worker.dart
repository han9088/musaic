import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:dart_eval/dart_eval_bridge.dart';
import 'package:dart_eval/stdlib/core.dart';
import 'abi.dart';

void runWorker(List<Object> init) {
  final parent = init[0] as SendPort;
  final bridgeUri = init[2] as String;
  final bytes = init[1] as Uint8List;
  final runtime = Runtime(bytes.buffer);
  final channel = ReceivePort();
  final requests = <int, Completer<String>>{};
  var sequence = 0;
  runtime.registerBridgeFuncRegisters(bridgeUri, 'hostCall', (rt, a, b, c) {
    String unwrap(dynamic v) => (v is $Value ? v.$reified : v) as String;
    final id = ++sequence, done = Completer<String>();
    if (requests.length >= 32)
      throw StateError('Too many outstanding host calls');
    requests[id] = done;
    parent.send(['host', id, unwrap(a), unwrap(b)]);
    return $Future.wrap(
      done.future.then((s) => $String(s)),
      runtime: rt,
      runtimeTypeId: rt.bridgeCallReturnTypeId,
    );
  });
  runtime.initialize();
  Future<void> queue = Future.value();
  channel.listen((dynamic raw) {
    final msg = raw as List, op = msg[0] as String, id = msg[1] as int;
    if (op == 'reply') {
      final pending = requests.remove(id);
      if (msg[2] == true) {
        pending?.complete(msg[3] as String);
      } else {
        pending?.completeError(StateError(msg[3] as String));
      }
      return;
    }
    queue = queue.then((_) async {
      try {
        dynamic result = runtime.executeLib(
          entryLibrary,
          op,
          arguments: op == 'invoke'
              ? {'method': msg[2], 'payload': msg[3]}
              : {},
        );
        if (result is $Value) result = result.$reified;
        result = await result;
        if (result is $Value) result = result.$reified;
        final value = op == 'invoke' ? result as String : 'null';
        if (value.length > 512 * 1024) throw StateError('Result too large');
        parent.send(['result', id, true, value]);
      } catch (e) {
        parent.send(['result', id, false, e.toString()]);
      }
    });
  });
  parent.send(channel.sendPort);
}
