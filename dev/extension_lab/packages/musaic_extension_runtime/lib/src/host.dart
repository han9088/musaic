import 'dart:convert';
import 'dart:io';
import 'artifact.dart';
import 'network.dart';

class ExtensionHost {
  ExtensionHost(
    this.artifact, {
    required this.logger,
    NetworkTransport? transport,
  }) : network = ExtensionNetwork(
         artifact.config.permissions,
         transport: transport,
       );
  final ExtensionArtifact artifact;
  final void Function(String id, String message) logger;
  final ExtensionNetwork network;
  bool _closed = false, _bound = false;
  void bind(ExtensionArtifact verified) {
    if (_closed || _bound || !identical(artifact, verified))
      throw StateError('Host already used or mismatched');
    _bound = true;
  }

  Future<String> call(String operation, String payload) async {
    if (_closed) throw StateError('Host closed');
    if (payload.length > 16384) throw StateError('Host payload too large');
    switch (operation) {
      case 'platform':
        return Platform.operatingSystem;
      case 'log':
        logger(artifact.config.id, payload);
        return '';
      case 'network':
        final args = jsonDecode(payload) as List;
        if (args.length != 2)
          throw const FormatException('Expected method and URL');
        final result = await network.request(
          args[0] as String,
          args[1] as String,
        );
        return jsonEncode({'status': result.status, 'body': result.body});
      default:
        throw UnsupportedError('Unknown host operation');
    }
  }

  void close() {
    _closed = true;
    network.close();
  }
}
