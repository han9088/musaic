import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:extrt/extrt.dart';
import 'package:dart_eval/dart_eval.dart' show Runtime;
import 'src/worker.dart';
import 'src/abi.dart';

class DartEvalRuntime<C extends Enum> implements ExtensionRuntime<C> {
  DartEvalRuntime({
    this.bridgeUri = defaultBridgeUri,
    this.timeout = const Duration(seconds: 5),
  });
  final String bridgeUri;
  final Duration timeout;
  final _instances = <_Instance<C>>{};
  bool _open = false;
  @override
  RuntimeCapabilities get capabilities => const RuntimeCapabilities(
    asyncCalls: true,
    streams: false,
    cancellation: false,
    multipleInstances: true,
    dynamicLoading: true,
  );
  @override
  Future<void> initialize() async {
    _open = true;
  }

  @override
  Future<ExtensionInstance<C>> load(
    ExtensionArtifact<C> artifact,
    ExtensionHost<C> host,
  ) async {
    if (!_open ||
        !identical(host.artifact, artifact) ||
        artifact.descriptor.format != 'xvc' ||
        artifact.descriptor.formatVersion != Runtime.versionCode)
      throw const ExtensionRuntimeException('Incompatible runtime or host');
    host.bind(artifact);
    final instance = _Instance<C>(host, timeout, bridgeUri, _instances.remove);
    _instances.add(instance);
    try {
      await instance.start(artifact.code);
      return instance;
    } catch (e) {
      instance.abort('Load failed');
      throw ExtensionRuntimeException(e.toString());
    }
  }

  @override
  Future<void> unload(ExtensionInstance<C> instance) async {
    if (_instances.contains(instance)) await instance.dispose();
  }

  @override
  Future<void> dispose() async {
    _open = false;
    await Future.wait(_instances.toList().map((i) => i.dispose()));
  }
}

class _Instance<C extends Enum> implements ExtensionInstance<C> {
  _Instance(this.host, this.timeout, this.bridgeUri, this.onClose);
  final ExtensionHost<C> host;
  @override
  ExtensionConfig<C> get config => host.artifact.config;
  final String bridgeUri;
  final Duration timeout;
  final void Function(_Instance<C>) onClose;
  final _events = ReceivePort();
  final _ready = Completer<SendPort>();
  final _pending = <int, Completer<String>>{};
  int _sequence = 0, _hostCalls = 0;
  Isolate? _isolate;
  bool _closed = false, _closing = false, _started = false;
  Future<void>? _disposal;
  late SendPort _commands;
  Future<void> start(Uint8List code) async {
    _events.listen(_receive);
    final handshake = _ready.future.timeout(timeout);
    // 立即挂上错误处理，避免启动过程中取消产生未处理的异步错误。
    handshake.ignore();
    final isolate = await Isolate.spawn(
      runWorker,
      [_events.sendPort, Uint8List.fromList(code), bridgeUri],
      onError: _events.sendPort,
      onExit: _events.sendPort,
    );
    if (_closed) {
      isolate.kill(priority: Isolate.immediate);
      throw const ExtensionRuntimeException('Load cancelled');
    }
    _isolate = isolate;
    _commands = await handshake;
    await _run('start', '', '');
    if (_closing || _closed)
      throw const ExtensionRuntimeException('Load cancelled');
    _started = true;
  }

  void _receive(dynamic event) {
    if (_closed) return;
    if (event is SendPort) {
      _ready.complete(event);
      return;
    }
    if (event is! List || event.length != 4) {
      abort('Worker terminated: $event');
      return;
    }
    final id = event[1] as int;
    if (event[0] == 'host') {
      if (_closing || _hostCalls >= 32) {
        _commands.send(['reply', id, false, 'Host unavailable']);
        return;
      }
      _reply(id, event[2] as String, event[3] as String);
    } else {
      final result = _pending.remove(id);
      if (result == null) return;
      if (event[2] == true) {
        result.complete(event[3] as String);
      } else {
        result.completeError(ExtensionRuntimeException(event[3] as String));
      }
    }
  }

  Future<void> _reply(int id, String op, String payload) async {
    _hostCalls++;
    try {
      final value = await host.call(op, payload);
      if (!_closed) _commands.send(['reply', id, true, value]);
    } catch (e) {
      if (!_closed) _commands.send(['reply', id, false, e.toString()]);
    } finally {
      _hostCalls--;
    }
  }

  Future<String> _run(String op, String method, String payload) async {
    if (_closed || _pending.length >= 32)
      throw const ExtensionRuntimeException('Instance unavailable');
    final id = ++_sequence, done = Completer<String>();
    _pending[id] = done;
    _commands.send([op, id, method, payload]);
    return done.future.timeout(
      timeout,
      onTimeout: () {
        abort('Invocation timed out');
        throw const ExtensionRuntimeException('Invocation timed out');
      },
    );
  }

  @override
  Future<Object?> invoke(String method, [Object? argument]) async {
    if (_closed || _closing)
      throw const ExtensionRuntimeException('Instance unloaded');
    final payload = jsonEncode(argument);
    if (payload.length > 16384)
      throw const ExtensionRuntimeException('Argument too large');
    return jsonDecode(await _run('invoke', method, payload));
  }

  @override
  Future<void> dispose() => _disposal ??= _dispose();
  Future<void> _dispose() async {
    if (_closed) return;
    _closing = true;
    host.close();
    try {
      if (_started && _pending.isEmpty) await _run('stop', '', '');
    } finally {
      abort('Instance unloaded');
    }
  }

  void abort(String reason) {
    if (_closed) return;
    _closed = true;
    host.close();
    final error = ExtensionRuntimeException(reason);
    if (!_ready.isCompleted) _ready.completeError(error);
    for (final c in _pending.values) {
      c.completeError(error);
    }
    _pending.clear();
    _events.close();
    _isolate?.kill(priority: Isolate.immediate);
    onClose(this);
  }
}
